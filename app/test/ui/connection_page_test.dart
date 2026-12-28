import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:fusion_desk/src/auth/native_auth_models.dart';
import 'package:fusion_desk/src/platform/update_bridge.dart';
import 'package:fusion_desk/src/session/connection_settings.dart';
import 'package:fusion_desk/src/session/host_identity_store.dart';
import 'package:fusion_desk/src/session/session_coordinator.dart';
import 'package:fusion_desk/src/session/session_models.dart';
import 'package:fusion_desk/src/ui/connection_page.dart';
import 'package:fusion_desk/src/ui/localization.dart';
import 'package:fusion_desk/src/ui/theme.dart';
import 'package:fusion_desk/src/update/mobile_updates.dart';

import '../support/release_fixtures.dart';
import '../support/session_fakes.dart';

final endpoint = Uri.parse('https://desk.example');

const emptySettings = ConnectionSettings(
    endpoint: null,
    certSha256: '',
    defaultCode: '',
    defaultPairing: '',
);

AuthSession freshSession() {
    final now = DateTime(2026, 12, 21, 12);
    return AuthSession(
        endpoint: endpoint,
        token: 'token',
        idleExpiresAt: now.add(const Duration(hours: 1)),
        absoluteExpiresAt: now.add(const Duration(hours: 8)),
        protocolVersion: 1,
    );
}

Future<SessionCoordinator> buildCoordinator(FakeLink link) async {
    final identity = HostIdentityStore(FakeStore());
    return SessionCoordinator(
        linkFactory: () async => link,
        identity: identity,
        timerFactory: (delay, action) => FakeTimer(delay, action),
    );
}

Future<void> loginAs(WidgetTester tester, ConnectionPage page) async {
    await tester.pumpWidget(MaterialApp(theme: fusionTheme(Brightness.light), home: page));
    await tester.enterText(find.byKey(const Key('login.password')), 'secret');
    await tester.tap(find.byKey(const Key('login.submit')));
    await tester.pump();
    await tester.pump();
}

Future<void> connectAs(WidgetTester tester) async {
    await tester.enterText(find.byKey(const Key('connect.code')), '123456');
    await tester.pump();
    await tester.tap(find.byKey(const Key('connect.submit')));
    await tester.pump();
    await tester.pump();
}

void main() {
    late FakeLink link;
    SessionCoordinator? coordinator;
    late DateTime now;

    ConnectionPage page({
        AuthSession? session,
        ConnectionSettings? settings,
        ConnectionSettingsStore? settingsStore,
        Future<AuthSession> Function(String)? login,
        void Function()? onHostKeyRecovery,
        void Function(SessionConnected)? onConnected,
        void Function()? onScanQr,
        Future<void> Function(String text)? onImportText,
        UpdateBridge? updates,
    }) {
        return ConnectionPage(
            strings: UiStrings(UiLocale.en),
            coordinator: coordinator!,
            endpoint: endpoint,
            settingsStore: settingsStore,
            session: session,
            settings: settings ??
                ConnectionSettings(
                    endpoint: endpoint,
                    certSha256: '',
                    defaultCode: '',
                    defaultPairing: '',
                ),
            now: () => now,
            onLogin: login ?? (password) async => freshSession(),
            onHostKeyRecovery: onHostKeyRecovery,
            onConnected: onConnected,
            onScanQr: onScanQr,
            onImportText: onImportText,
            updates: updates,
        );
    }

    UpdateBridge bridge(List<Map<String, Object>> catalog, {String version = '0.4.5'}) {
        final channel = const MethodChannel('fusion.desk/lifecycle');
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
          if (call.method != 'appVersion') throw MissingPluginException(call.method);
          return {'version': version, 'build': '405', 'bundle': 'com.fusion.desk'};
        });
        return UpdateBridge(MobilePlatform.android,
            releases: MobileUpdates(
                client: () => MockClient((_) async =>
                    http.Response(jsonEncode(catalog), 200))));
    }

    setUp(() {
        link = FakeLink();
        now = DateTime(2026, 12, 21, 12);
    });

    tearDown(() async {
        await coordinator?.dispose();
        coordinator = null;
    });

    testWidgets('password login succeeds and shows the connect form', (tester) async {
        coordinator = await buildCoordinator(link);
        await loginAs(tester, page());
        expect(find.byKey(const Key('connect.code')), findsOneWidget);
        expect(find.byKey(const Key('connect.submit')), findsOneWidget);
    });

    testWidgets('a newer release is offered once after the page settles', (tester) async {
        final channel = const MethodChannel('fusion.desk/lifecycle');
        addTearDown(() => tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null));
        coordinator = await buildCoordinator(link);
        await tester.pumpWidget(MaterialApp(
            theme: fusionTheme(Brightness.light),
            home: page(updates: bridge([release('v0.5.1', ['fusion-desk-0.5.1-android.apk'])])),
        ));
        await tester.pump();
        // The prompt waits for the page to settle before checking.
        expect(find.byKey(const Key('update.install')), findsNothing);
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('update.install')), findsOneWidget);
    });

    testWidgets('an up-to-date install stays quiet', (tester) async {
        final channel = const MethodChannel('fusion.desk/lifecycle');
        addTearDown(() => tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null));
        coordinator = await buildCoordinator(link);
        await tester.pumpWidget(MaterialApp(
            theme: fusionTheme(Brightness.light),
            home: page(updates: bridge([release('v0.4.5', ['fusion-desk-0.4.5-android.apk'])], version: '0.4.5')),
        ));
        await tester.pump();
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('update.install')), findsNothing);
        expect(find.byKey(const Key('login.password')), findsOneWidget);
    });

    testWidgets('a failed check never interrupts sign-in', (tester) async {
        final channel = const MethodChannel('fusion.desk/lifecycle');
        addTearDown(() => tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null));
        coordinator = await buildCoordinator(link);
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
            (call) async => {'version': '0.4.5', 'build': '405', 'bundle': 'com.fusion.desk'});
        final updates = UpdateBridge(
            MobilePlatform.android,
            releases: MobileUpdates(
                client: () => MockClient((_) async => http.Response('oops', 503)),
            ),
        );
        await tester.pumpWidget(MaterialApp(
            theme: fusionTheme(Brightness.light),
            home: page(updates: updates),
        ));
        await tester.pump();
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('update.install')), findsNothing);
        expect(find.byKey(const Key('login.password')), findsOneWidget);
    });

    testWidgets('password field opts into autofill hints', (tester) async {
        coordinator = await buildCoordinator(link);
        await tester.pumpWidget(
            MaterialApp(theme: fusionTheme(Brightness.light), home: page()),
        );
        final field = tester.widget<TextField>(
            find.byKey(const Key('login.password')),
        );
        expect(field.autofillHints, contains(AutofillHints.password));
    });

    testWidgets('connect stays disabled until the code matches the six-digit format', (tester) async {
        coordinator = await buildCoordinator(link);
        await loginAs(tester, page());
        await tester.enterText(find.byKey(const Key('connect.code')), '023456');
        await tester.pump();
        expect(
            tester.widget<FilledButton>(
                find.byKey(const Key('connect.submit')),
            ).onPressed,
            isNull,
        );
        await tester.enterText(find.byKey(const Key('connect.code')), '342666');
        await tester.pump();
        expect(
            tester.widget<FilledButton>(
                find.byKey(const Key('connect.submit')),
            ).onPressed,
            isNotNull,
        );
    });

    testWidgets('paste fills the code field from the clipboard', (tester) async {
        coordinator = await buildCoordinator(link);
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async => call.method == 'Clipboard.getData'
                ? const <String, Object>{'text': '342666'}
                : null,
        );
        addTearDown(() {
            tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
                SystemChannels.platform,
                null,
            );
        });
        await loginAs(tester, page());
        await tester.tap(find.byKey(const Key('connect.paste')));
        await tester.pump();
        expect(
            tester.widget<TextField>(find.byKey(const Key('connect.code'))).controller!.text,
            '342666',
        );
    });

    testWidgets('paste splits a 12-digit clipboard into code and pairing', (tester) async {
        coordinator = await buildCoordinator(link);
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async => call.method == 'Clipboard.getData'
                ? const <String, Object>{'text': '123456789012'}
                : null,
        );
        addTearDown(() {
            tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
                SystemChannels.platform,
                null,
            );
        });
        await loginAs(tester, page());
        await tester.tap(find.byKey(const Key('connect.paste')));
        await tester.pump();
        expect(
            tester.widget<TextField>(find.byKey(const Key('connect.code'))).controller!.text,
            '123456',
        );
        await tester.tap(find.byKey(const Key('connect.submit')));
        await tester.pump();
        link.fail('pairingRequired');
        await tester.pump();
        await tester.pump();
        expect(
            tester.widget<TextField>(find.byKey(const Key('pairing.code'))).controller!.text,
            '789012',
        );
    });

    testWidgets('paste shows an error when the clipboard has no valid code', (tester) async {
        coordinator = await buildCoordinator(link);
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async => call.method == 'Clipboard.getData'
                ? const <String, Object>{'text': 'not a code'}
                : null,
        );
        addTearDown(() {
            tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
                SystemChannels.platform,
                null,
            );
        });
        await loginAs(tester, page());
        await tester.tap(find.byKey(const Key('connect.paste')));
        await tester.pump();
        expect(find.byKey(const Key('connect.pasteError')), findsOneWidget);
    });

    testWidgets('remembering is opt-in, restores a masked field and can be turned off', (tester) async {
        coordinator = await buildCoordinator(link);
        final store = ConnectionSettingsStore(FakeStore());
        final toggle = find.byKey(const Key('login.rememberPassword'));
        final field = find.byKey(const Key('login.password'));
        Future<void> reopen() async {
            await tester.pumpWidget(const SizedBox());
            await tester.pumpWidget(MaterialApp(home: page(settingsStore: store)));
            await tester.pumpAndSettle();
        }
        await loginAs(tester, page(settingsStore: store));
        expect(await store.readPassword(endpoint, ''), isNull);
        await reopen();
        expect(tester.widget<Switch>(toggle).value, isFalse);
        await tester.enterText(field, 'example');
        await tester.tap(toggle);
        await tester.pump();
        expect(await store.readPassword(endpoint, ''), isNull);
        await tester.tap(find.byKey(const Key('login.submit')));
        await tester.pumpAndSettle();
        expect(await store.readPassword(endpoint, ''), 'example');
        await reopen();
        final password = tester.widget<TextField>(field);
        expect(password.obscureText, isTrue);
        expect(password.controller!.text, 'example');
        expect(tester.widget<Switch>(toggle).value, isTrue);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(await store.readPassword(endpoint, ''), isNull);
        await reopen();
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    });

    testWidgets('logout can reach the page before the parent clears its session', (tester) async {
        coordinator = await buildCoordinator(link);
        final store = ConnectionSettingsStore(FakeStore());
        final pinned = emptySettings.copyWith(endpoint: endpoint, certSha256: 'ab' * 32);
        await store.rememberPassword(endpoint, pinned.certSha256, 'example');
        final session = freshSession();
        Future<void> show(AuthSession? current) async {
            await tester.pumpWidget(MaterialApp(home: page(
                settings: pinned,
                settingsStore: store,
                session: current,
                login: (_) async => session,
            )));
            await tester.pumpAndSettle();
        }

        await show(null);
        await tester.tap(find.byKey(const Key('login.submit')));
        await show(session);
        await coordinator!.logout();
        await tester.pumpAndSettle();
        final field = find.byKey(const Key('login.password'));
        expect(field, findsNothing);
        await show(null);
        expect(tester.widget<TextField>(field).controller!.text, 'example');
    });

    testWidgets('a slow password read after logout preserves manual input', (tester) async {
        coordinator = await buildCoordinator(link);
        final backing = FakeStore();
        final store = ConnectionSettingsStore(backing);
        await store.rememberPassword(endpoint, '', 'example');
        await tester.pumpWidget(MaterialApp(home: page(settingsStore: store)));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('login.submit')));
        await tester.pumpAndSettle();

        final pending = Completer<void>();
        backing.readBarrier = pending.future;
        await coordinator!.logout();
        await tester.pumpAndSettle();
        final field = find.byKey(const Key('login.password'));
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
        await tester.enterText(field, 'manual');
        pending.complete();
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).controller!.text, 'manual');
    });

    testWidgets('a pending password read cannot cross a certificate change', (tester) async {
        coordinator = await buildCoordinator(link);
        final pending = Completer<void>();
        final backing = FakeStore()..readBarrier = pending.future;
        final store = ConnectionSettingsStore(backing);
        final pinned = emptySettings.copyWith(endpoint: endpoint, certSha256: 'ab' * 32);
        await store.rememberPassword(endpoint, pinned.certSha256, 'example');

        await tester.pumpWidget(MaterialApp(home: page(settingsStore: store, settings: pinned)));
        await tester.pumpWidget(MaterialApp(home: page(
            settingsStore: store,
            settings: pinned.copyWith(certSha256: 'cd' * 32),
        )));
        pending.complete();
        await tester.pumpAndSettle();
        final field = tester.widget<TextField>(find.byKey(const Key('login.password')));
        expect(field.controller!.text, isEmpty);
        expect(tester.widget<Switch>(find.byKey(const Key('login.rememberPassword'))).value, isFalse);
    });

    testWidgets('a failed sign-in cannot replace a previously saved password', (tester) async {
        coordinator = await buildCoordinator(link);
        final store = ConnectionSettingsStore(FakeStore());
        await store.rememberPassword(endpoint, '', 'previous');
        await tester.pumpWidget(MaterialApp(home: page(
            settingsStore: store,
            login: (_) async => throw const AuthFailure(AuthFailureCategory.credentials),
        )));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('login.password')), 'wrong');
        await tester.tap(find.byKey(const Key('login.submit')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('login.error')), findsOneWidget);
        expect(await store.readPassword(endpoint, ''), 'previous');
    });

    testWidgets('login failure shows an actionable error', (tester) async {
        coordinator = await buildCoordinator(link);
        final failing = ConnectionPage(
            strings: UiStrings(UiLocale.en),
            coordinator: coordinator!,
            endpoint: endpoint,
            now: () => now,
            onLogin: (password) async => throw const AuthFailure(AuthFailureCategory.credentials),
        );
        await tester.pumpWidget(MaterialApp(theme: fusionTheme(Brightness.light), home: failing));
        await tester.enterText(find.byKey(const Key('login.password')), 'wrong');
        await tester.tap(find.byKey(const Key('login.submit')));
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const Key('login.error')), findsOneWidget);
        expect(find.byKey(const Key('connect.code')), findsNothing);
    });

    testWidgets('connection failures do not ask the user to change the password', (tester) async {
        coordinator = await buildCoordinator(link);
        await loginAs(tester, page(
            login: (_) async => throw const AuthFailure(AuthFailureCategory.network),
        ));
        final error = tester.widget<Text>(find.descendant(
            of: find.byKey(const Key('login.error')), matching: find.byType(Text),
        ));
        expect(error.data, contains('network'));
        expect(error.data, isNot(contains('password')));
    });

    testWidgets('login shows progress and disables the button while pending', (tester) async {
        coordinator = await buildCoordinator(link);
        final completer = Completer<AuthSession>();
        final pending = ConnectionPage(
            strings: UiStrings(UiLocale.en),
            coordinator: coordinator!,
            endpoint: endpoint,
            now: () => now,
            onLogin: (password) => completer.future,
        );
        await tester.pumpWidget(MaterialApp(theme: fusionTheme(Brightness.light), home: pending));
        await tester.enterText(find.byKey(const Key('login.password')), 'secret');
        await tester.tap(find.byKey(const Key('login.submit')));
        await tester.pump();
        expect(find.byKey(const Key('login.progress')), findsOneWidget);
        final button = tester.widget<FilledButton>(find.byKey(const Key('login.submit')));
        expect(button.onPressed, isNull, reason: 'double-submit must be blocked while pending');
        completer.complete(freshSession());
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const Key('login.progress')), findsNothing);
    });

    testWidgets('an expired session returns to the login prompt', (tester) async {
        coordinator = await buildCoordinator(link);
        final expired = AuthSession(
            endpoint: endpoint,
            token: 'token',
            idleExpiresAt: now.subtract(const Duration(minutes: 1)),
            absoluteExpiresAt: now.add(const Duration(hours: 8)),
            protocolVersion: 1,
        );
        await tester.pumpWidget(MaterialApp(theme: fusionTheme(Brightness.light), home: page(session: expired)));
        expect(find.byKey(const Key('login.expiredBanner')), findsOneWidget);
        expect(find.byKey(const Key('login.password')), findsOneWidget);
    });

    testWidgets('endpoint and trust information is displayed', (tester) async {
        coordinator = await buildCoordinator(link);
        await loginAs(tester, page());
        expect(find.byKey(const Key('connect.endpoint')), findsOneWidget);
        expect(find.text('desk.example'), findsWidgets);
        expect(find.byKey(const Key('connect.trust')), findsOneWidget);
    });

    testWidgets('pairing challenge collects a pairing code and retries', (tester) async {
        coordinator = await buildCoordinator(link);
        await loginAs(tester, page());
        await connectAs(tester);
        link.fail('pairingRequired');
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const Key('pairing.code')), findsOneWidget);
        await tester.enterText(find.byKey(const Key('pairing.code')), '999');
        await tester.ensureVisible(find.byKey(const Key('pairing.submit')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('pairing.submit')));
        await tester.pump();
        await tester.pump();
        final last = link.commands.last;
        expect(last['cmd'], 'connect');
        expect(last['pairing'], '999');
    });

    testWidgets('host key change offers explicit recovery', (tester) async {
        coordinator = await buildCoordinator(link);
        var recovered = 0;
        await loginAs(tester, page(onHostKeyRecovery: () => recovered++));
        await connectAs(tester);
        link.fail('hostKeyChanged');
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const Key('hostkey.recover')), findsOneWidget);
        await tester.ensureVisible(find.byKey(const Key('hostkey.recover')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('hostkey.recover')));
        await tester.pump();
        expect(recovered, 1);
    });

    testWidgets('terminal errors are actionable and retryable', (tester) async {
        coordinator = await buildCoordinator(link);
        await loginAs(tester, page());
        await connectAs(tester);
        link.fail('invalidCode');
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const Key('failed.banner')), findsOneWidget);
        await tester.ensureVisible(find.byKey(const Key('failed.retry')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('failed.retry')));
        await tester.pump();
        await tester.pump();
        expect(link.commands.length, 2);
    });

    testWidgets('a connected session hands control to the session page', (tester) async {
        coordinator = await buildCoordinator(link);
        SessionConnected? connected;
        await loginAs(tester, page(onConnected: (state) => connected = state));
        await connectAs(tester);
        link.succeed();
        await tester.pump();
        await tester.pump();
        expect(connected, isNotNull);
        expect(connected!.info.safety, '482');
    });

    testWidgets('connected handoff runs once across page rebuilds', (tester) async {
        coordinator = await buildCoordinator(link);
        var handoffs = 0;
        await loginAs(tester, page(onConnected: (state) => handoffs++));
        await connectAs(tester);
        link.succeed();
        await tester.pump();
        await tester.pump();
        expect(handoffs, 1);

        await tester.pumpWidget(
            MaterialApp(
                theme: fusionTheme(Brightness.light),
                home: page(onConnected: (state) => handoffs++),
            ),
        );
        await tester.pump();
        expect(handoffs, 1);
    });

    testWidgets('connect stays disabled without a configured endpoint', (tester) async {
        coordinator = await buildCoordinator(link);
        await loginAs(tester, page(settings: emptySettings));
        expect(find.text('Not configured'), findsWidgets);
        await tester.enterText(find.byKey(const Key('connect.code')), '123456');
        await tester.pump();
        final button = tester.widget<FilledButton>(
            find.byKey(const Key('connect.submit')),
        );
        expect(button.onPressed, isNull, reason: 'no endpoint configured');
    });

    testWidgets('connect enables with endpoint and code', (tester) async {
        coordinator = await buildCoordinator(link);
        await loginAs(tester, page());
        await tester.enterText(find.byKey(const Key('connect.code')), '123456');
        await tester.pump();
        final button = tester.widget<FilledButton>(
            find.byKey(const Key('connect.submit')),
        );
        expect(button.onPressed, isNotNull);
    });

    testWidgets('server card shows the configured endpoint host', (tester) async {
        coordinator = await buildCoordinator(link);
        final configured = ConnectionSettings(
            endpoint: endpoint,
            certSha256: 'aabb',
            defaultCode: '654321',
            defaultPairing: '',
        );
        await loginAs(tester, page(settings: configured));
        expect(find.byKey(const Key('connect.endpoint')), findsOneWidget);
        expect(find.text('desk.example'), findsWidgets);
        expect(find.text('Not configured'), findsNothing);
        final code = tester.widget<TextField>(find.byKey(const Key('connect.code')));
        expect(code.controller?.text, '654321');
    });

    testWidgets('paste import row forwards the pasted text', (tester) async {
        coordinator = await buildCoordinator(link);
        final imported = <String>[];
        await loginAs(tester, page(onImportText: (text) async => imported.add(text)));
        await tester.ensureVisible(find.byKey(const Key('import.paste')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('import.paste')));
        await tester.pump();
        await tester.ensureVisible(find.byKey(const Key('import.field')));
        await tester.pump();
        await tester.enterText(find.byKey(const Key('import.field')), 'fusiondesk://connect?v=1');
        await tester.ensureVisible(find.byKey(const Key('import.confirm')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('import.confirm')));
        await tester.pump();
        await tester.pump();
        expect(imported, ['fusiondesk://connect?v=1']);
    });

    testWidgets('trust row shows not-configured when no cert is pinned', (tester) async {
        coordinator = await buildCoordinator(link);
        await loginAs(tester, page()); // default settings cert is ''
        final trust = find.byKey(const Key('connect.trust'));
        expect(trust, findsOneWidget);
        expect(
            find.descendant(of: trust, matching: find.text('Not configured')),
            findsOneWidget,
        );
    });

    testWidgets('persisted default pairing is sent with the connect command', (tester) async {
        coordinator = await buildCoordinator(link);
        final configured = ConnectionSettings(
            endpoint: endpoint,
            certSha256: '',
            defaultCode: '123456',
            defaultPairing: '591973',
        );
        await loginAs(tester, page(settings: configured));
        await connectAs(tester);
        link.fail('pairingRequired');
        await tester.pump();
        await tester.pump();
        // Submit the pairing challenge without typing: the persisted default
        // pairing code should be used automatically.
        await tester.ensureVisible(find.byKey(const Key('pairing.submit')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('pairing.submit')));
        await tester.pump();
        await tester.pump();
        expect(link.commands.last['pairing'], '591973');
    });

    testWidgets('imported default code updates the visible code field', (tester) async {
        coordinator = await buildCoordinator(link);
        await loginAs(tester, page());
        final codeBefore = tester.widget<TextField>(find.byKey(const Key('connect.code')));
        expect(codeBefore.controller?.text, '');
        // Rebuild with a new imported default code (as _applyImport triggers).
        await tester.pumpWidget(MaterialApp(
            theme: fusionTheme(Brightness.light),
            home: page(settings: ConnectionSettings(
                endpoint: endpoint,
                certSha256: '',
                defaultCode: '342666',
                defaultPairing: '',
            )),
        ));
        await tester.pump();
        final codeAfter = tester.widget<TextField>(find.byKey(const Key('connect.code')));
        expect(codeAfter.controller?.text, '342666');
        expect(find.textContaining('Imported'), findsWidgets);
    });

    testWidgets('scan row invokes the scanner callback', (tester) async {
        coordinator = await buildCoordinator(link);
        var scans = 0;
        await loginAs(tester, page(onScanQr: () => scans++));
        await tester.ensureVisible(find.byKey(const Key('import.scan')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('import.scan')));
        await tester.pump();
        expect(scans, 1);
    });

    testWidgets('Simplified Chinese strings render on the connect flow', (tester) async {
        coordinator = await buildCoordinator(link);
        await tester.pumpWidget(
            MaterialApp(
                theme: fusionTheme(Brightness.light),
                home: ConnectionPage(
                    strings: UiStrings(UiLocale.zh),
                    coordinator: coordinator!,
                    endpoint: endpoint,
                    now: () => now,
                    onLogin: (password) async => freshSession(),
                ),
            ),
        );
        expect(find.text('Fusion 远程桌面'), findsWidgets);
        expect(find.text('登录'), findsWidgets);
    });

    test('dark theme resolves a dark color scheme', () {
        final dark = fusionTheme(Brightness.dark);
        final light = fusionTheme(Brightness.light);
        expect(dark.colorScheme.brightness, Brightness.dark);
        expect(dark.scaffoldBackgroundColor, const Color(0xFF000000));
        expect(dark.scaffoldBackgroundColor, isNot(light.scaffoldBackgroundColor));
    });
}
