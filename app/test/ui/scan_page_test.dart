import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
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

    testWidgets('invalid payload keeps scanning and shows an error', (tester) async {
        final controller = StreamController<String>();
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
}
