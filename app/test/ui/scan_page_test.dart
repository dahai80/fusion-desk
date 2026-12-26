import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:fusion_desk/src/platform/system_scan_client.dart';
import 'package:fusion_desk/src/session/import_payload.dart';
import 'package:fusion_desk/src/ui/localization.dart';
import 'package:fusion_desk/src/ui/scan_page.dart';
import 'package:fusion_desk/src/ui/theme.dart';

void main() {
    Future<void> pump(
        WidgetTester tester,
        ScanPage page,
    ) async {
        await tester.pumpWidget(
            MaterialApp(theme: fusionTheme(Brightness.light), home: page),
        );
        await tester.pump();
        await tester.pump();
    }

    testWidgets('permission denied shows the manual fallback', (tester) async {
        await pump(
            tester,
            ScanPage(
                strings: UiStrings(UiLocale.en),
                onPayload: (_) {},
                permissionGranted: () async => false,
                barcodeStream: const Stream<String>.empty(),
            ),
        );
        expect(find.textContaining('Camera access is off'), findsOneWidget);
        expect(find.byKey(const Key('scan.manual')), findsOneWidget);
    });

    testWidgets('scanner permission error shows the manual fallback', (tester) async {
        await pump(
            tester,
            ScanPage(
                strings: UiStrings(UiLocale.en),
                onPayload: (_) {},
                permissionGranted: () async => true,
                barcodeStream: const Stream<String>.empty(),
                initialScannerError: MobileScannerErrorCode.permissionDenied,
            ),
        );
        expect(find.textContaining('Camera access is off'), findsOneWidget);
        expect(find.byKey(const Key('scan.manual')), findsOneWidget);
    });

    testWidgets('unsupported camera platform shows the manual fallback without a camera call', (tester) async {
        await pump(
            tester,
            ScanPage(
                strings: UiStrings(UiLocale.en),
                onPayload: (_) {},
                permissionGranted: () async => true,
                barcodeStream: const Stream<String>.empty(),
                cameraSupported: false,
            ),
        );
        expect(find.textContaining('not supported'), findsOneWidget);
        expect(find.byKey(const Key('scan.manual')), findsOneWidget);
    });

    testWidgets('unsupported camera platform launches the system scanner automatically and delivers its payload', (tester) async {
        final link =
            'fusiondesk://connect?v=1&endpoint=https%3A%2F%2Fdesk.example'
            '&code=123456&cert=${'a' * 64}';
        ImportPayload? received;
        await pump(
            tester,
            ScanPage(
                strings: UiStrings(UiLocale.en),
                onPayload: (payload) => received = payload,
                cameraSupported: false,
                systemScanner: () async => link,
            ),
        );
        // No tap: entering the page on a system-scanner platform must open
        // the scanner by itself.
        expect(received?.code, '123456');
    });

    testWidgets('system scan in flight shows a clean waiting state', (tester) async {
        final gate = Completer<String?>();
        addTearDown(gate.complete);
        await pump(
            tester,
            ScanPage(
                strings: UiStrings(UiLocale.en),
                onPayload: (_) {},
                cameraSupported: false,
                systemScanner: () => gate.future,
            ),
        );
        // While the system scanner opens, no button or banner flashes.
        expect(find.byKey(const Key('scan.system')), findsNothing);
        expect(find.textContaining('not supported'), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('system scanner cancel returns to the previous page', (tester) async {
        final gate = Completer<String?>();
        addTearDown(() {
            if (!gate.isCompleted) {
                gate.complete(null);
            }
        });
        await tester.pumpWidget(
            MaterialApp(
                theme: fusionTheme(Brightness.light),
                home: const Text('previous page'),
            ),
        );
        unawaited(tester.state<NavigatorState>(find.byType(Navigator)).push(
            MaterialPageRoute<void>(
                builder: (_) => ScanPage(
                    strings: UiStrings(UiLocale.en),
                    onPayload: (_) {},
                    cameraSupported: false,
                    systemScanner: () => gate.future,
                ),
            ),
        ));
        // Newer Flutter versions keep the previous route visible for an
        // extra frame. Wait for the route, not the infinite scan spinner.
        await tester.pump();
        for (var i = 0; i < 20 && find.text('previous page').evaluate().isNotEmpty; i++) {
            await tester.pump(const Duration(milliseconds: 50));
        }
        expect(find.byType(ScanPage), findsOneWidget);
        expect(find.text('previous page'), findsNothing);
        // Cancel pops the scan page instead of stranding the user on it.
        gate.complete(null);
        await tester.pumpAndSettle();
        expect(find.byType(ScanPage), findsNothing);
        expect(find.text('previous page'), findsOneWidget);
    });

    testWidgets('system scanner failure shows the manual fallback', (tester) async {
        await pump(
            tester,
            ScanPage(
                strings: UiStrings(UiLocale.en),
                onPayload: (_) {},
                cameraSupported: false,
                systemScanner: () async => throw StateError('no scan kit'),
            ),
        );
        await tester.pump();
        expect(find.byKey(const Key('scan.manual')), findsOneWidget);
        expect(find.byKey(const Key('scan.system')), findsNothing);
    });

    testWidgets('valid payload is delivered once and debounced', (tester) async {
        final controller = StreamController<String>();
        addTearDown(controller.close);
        final received = <ImportPayload>[];
        final cert = 'a' * 64;
        await pump(
            tester,
            ScanPage(
                strings: UiStrings(UiLocale.en),
                onPayload: received.add,
                permissionGranted: () async => true,
                barcodeStream: controller.stream,
            ),
        );
        const link =
            'fusiondesk://connect?v=1&endpoint=https%3A%2F%2Fdesk.example'
            '&code=123456&cert=';
        controller.add('$link$cert');
        await tester.pump();
        controller.add('$link$cert');
        await tester.pump();
        expect(received.length, 1);
        expect(received.single.code, '123456');
        expect(received.single.certSha256, cert);
    });

    testWidgets('invalid payload keeps scanning and shows an error', (tester) async {        final controller = StreamController<String>();
        addTearDown(controller.close);
        final received = <ImportPayload>[];
        await pump(
            tester,
            ScanPage(
                strings: UiStrings(UiLocale.en),
                onPayload: received.add,
                permissionGranted: () async => true,
                barcodeStream: controller.stream,
            ),
        );
        controller.add('https://not-fusiondesk');
        await tester.pump();
        await tester.pump();
        expect(received, isEmpty);
        expect(find.byKey(const Key('scan.error')), findsOneWidget);
    });

    testWidgets('system scan client returns the scanned string over the channel', (tester) async {
        const channel = MethodChannel('fusion.desk/scan');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            (call) async => call.method == 'scanOnce' ? 'fusiondesk://connect' : null,
        );
        addTearDown(() => tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null));
        final raw = await SystemScanClient().scanOnce();
        expect(raw, 'fusiondesk://connect');
    });
}
