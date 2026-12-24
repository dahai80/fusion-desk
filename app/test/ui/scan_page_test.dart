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

    testWidgets('unsupported camera platform offers the system scanner and delivers its payload', (tester) async {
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
        await tester.pump();
        expect(find.byKey(const Key('scan.system')), findsOneWidget);
        expect(find.byKey(const Key('scan.manual')), findsNothing);
        await tester.tap(find.byKey(const Key('scan.system')));
        await tester.pump();
        expect(received?.code, '123456');
    });

    testWidgets('system scanner cancel keeps the page usable', (tester) async {
        await pump(
            tester,
            ScanPage(
                strings: UiStrings(UiLocale.en),
                onPayload: (_) {},
                cameraSupported: false,
                systemScanner: () async => null,
            ),
        );
        await tester.tap(find.byKey(const Key('scan.system')));
        await tester.pump();
        expect(find.byKey(const Key('scan.system')), findsOneWidget);
        expect(find.byKey(const Key('scan.error')), findsNothing);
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
        await tester.tap(find.byKey(const Key('scan.system')));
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
