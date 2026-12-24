import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/session/connection_settings.dart';
import 'package:fusion_desk/src/ui/localization.dart';
import 'package:fusion_desk/src/ui/settings_page.dart';
import 'package:fusion_desk/src/ui/theme.dart';

import '../support/session_fakes.dart';

Widget wrap(Widget child) {
    return MaterialApp(
        theme: fusionTheme(Brightness.light),
        home: child,
    );
}

void main() {
    testWidgets('fields prefill from the store', (tester) async {
        final backing = FakeStore();
        backing.values[ConnectionSettingsStore.endpointKey] = 'https://100.64.0.2:8443';
        backing.values[ConnectionSettingsStore.certKey] = 'a' * 64;
        backing.values[ConnectionSettingsStore.codeKey] = '342666';
        backing.values[ConnectionSettingsStore.pairingKey] = '591973';
        await tester.pumpWidget(wrap(SettingsPage(
            store: ConnectionSettingsStore(backing),
            strings: UiStrings(UiLocale.en),
            onVerifyFingerprint: (endpoint) async => null,
        )));
        await tester.pumpAndSettle();
        expect(find.text('https://100.64.0.2:8443'), findsOneWidget);
        expect(find.text('a' * 64), findsOneWidget);
        expect(find.text('342666'), findsOneWidget);
        expect(find.text('591973'), findsOneWidget);
    });

    testWidgets('save persists validated values', (tester) async {
        final backing = FakeStore();
        final store = ConnectionSettingsStore(backing);
        await tester.pumpWidget(wrap(SettingsPage(
            store: store,
            strings: UiStrings(UiLocale.en),
            onVerifyFingerprint: (endpoint) async => null,
        )));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const Key('settings.endpoint')), 'https://mac.local:8443');
        await tester.enterText(
            find.byKey(const Key('settings.cert')), 'b' * 64);
        await tester.enterText(
            find.byKey(const Key('settings.code')), '123456');
        await tester.tap(find.byKey(const Key('settings.save')));
        await tester.pumpAndSettle();
        final saved = await store.load();
        expect(saved.endpoint, Uri.parse('https://mac.local:8443'));
        expect(saved.certSha256, 'b' * 64);
        expect(saved.defaultCode, '123456');
    });

    testWidgets('invalid endpoint shows error and does not save', (tester) async {
        final backing = FakeStore();
        final store = ConnectionSettingsStore(backing);
        await tester.pumpWidget(wrap(SettingsPage(
            store: store,
            strings: UiStrings(UiLocale.en),
            onVerifyFingerprint: (endpoint) async => null,
        )));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const Key('settings.endpoint')), 'http://100.64.0.2:8443');
        await tester.tap(find.byKey(const Key('settings.save')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('settings.error')), findsOneWidget);
        expect(backing.values.containsKey(ConnectionSettingsStore.endpointKey), isFalse);
    });

    testWidgets('verify fingerprint probes the edited endpoint', (tester) async {
        final backing = FakeStore();
        Uri? probed;
        await tester.pumpWidget(wrap(SettingsPage(
            store: ConnectionSettingsStore(backing),
            strings: UiStrings(UiLocale.en),
            onVerifyFingerprint: (endpoint) async {
                probed = endpoint;
                return CertProbe(digest: 'c' * 64);
            },
        )));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const Key('settings.endpoint')), 'https://mac.local:8443');
        await tester.tap(find.byKey(const Key('settings.verify')));
        await tester.pumpAndSettle();
        expect(find.text('c' * 64), findsOneWidget);
        expect(probed, Uri.parse('https://mac.local:8443'));
    });

    testWidgets('verify then save enrolls the probed DER', (tester) async {
        final backing = FakeStore();
        final store = ConnectionSettingsStore(backing);
        final derB64 = base64Encode(List<int>.generate(64, (i) => i % 256));
        await tester.pumpWidget(wrap(SettingsPage(
            store: store,
            strings: UiStrings(UiLocale.en),
            onVerifyFingerprint: (endpoint) async =>
                CertProbe(digest: 'c' * 64, derB64: derB64),
        )));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const Key('settings.endpoint')), 'https://mac.local:8443');
        await tester.tap(find.byKey(const Key('settings.verify')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('settings.save')));
        await tester.pumpAndSettle();
        final saved = await store.load();
        expect(saved.certSha256, 'c' * 64);
        expect(saved.certDerB64, derB64);
    });

    testWidgets('hand-edited digest after verify drops the stale DER', (tester) async {
        final backing = FakeStore();
        final store = ConnectionSettingsStore(backing);
        final derB64 = base64Encode(List<int>.generate(64, (i) => i % 256));
        await tester.pumpWidget(wrap(SettingsPage(
            store: store,
            strings: UiStrings(UiLocale.en),
            onVerifyFingerprint: (endpoint) async =>
                CertProbe(digest: 'c' * 64, derB64: derB64),
        )));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const Key('settings.endpoint')), 'https://mac.local:8443');
        await tester.tap(find.byKey(const Key('settings.verify')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('settings.cert')), 'd' * 64);
        await tester.tap(find.byKey(const Key('settings.save')));
        await tester.pumpAndSettle();
        final saved = await store.load();
        expect(saved.certSha256, 'd' * 64);
        expect(saved.certDerB64, isEmpty);
    });

    testWidgets('settings store round-trips the pinned DER and reset clears it', (tester) async {
        final backing = FakeStore();
        final store = ConnectionSettingsStore(backing);
        final derB64 = base64Encode(List<int>.filled(32, 7));
        await store.save(ConnectionSettings(
            endpoint: Uri.parse('https://mac.local:8443'),
            certSha256: 'b' * 64,
            defaultCode: '123456',
            defaultPairing: '',
            certDerB64: derB64,
        ));
        final loaded = await store.load();
        expect(loaded.certDerB64, derB64);

        await store.reset();
        final cleared = await store.load();
        expect(cleared.certDerB64, isEmpty);
    });

    testWidgets('reset identity requires confirmation then resets', (tester) async {
        final backing = FakeStore();
        backing.values[ConnectionSettingsStore.codeKey] = '342666';
        final store = ConnectionSettingsStore(backing);
        await tester.pumpWidget(wrap(SettingsPage(
            store: store,
            strings: UiStrings(UiLocale.en),
            onVerifyFingerprint: (endpoint) async => null,
        )));
        await tester.pumpAndSettle();
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('settings.reset')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('settings.reset')));
        await tester.pumpAndSettle();
        expect(backing.values, isNotEmpty);
        await tester.tap(find.byKey(const Key('settings.resetConfirm')));
        await tester.pumpAndSettle();
        expect(backing.values, isEmpty);
    });
}
