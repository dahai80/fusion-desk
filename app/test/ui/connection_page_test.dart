import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/auth/native_auth_models.dart';
import 'package:fusion_desk/src/session/host_identity_store.dart';
import 'package:fusion_desk/src/session/session_coordinator.dart';
import 'package:fusion_desk/src/session/session_models.dart';
import 'package:fusion_desk/src/ui/connection_page.dart';
import 'package:fusion_desk/src/ui/localization.dart';
import 'package:fusion_desk/src/ui/theme.dart';

import '../support/session_fakes.dart';

final endpoint = Uri.parse('https://desk.example');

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

void main() {
    late FakeLink link;
    late SessionCoordinator coordinator;
    late DateTime now;

    ConnectionPage page({
        AuthSession? session,
        void Function()? onHostKeyRecovery,
        void Function(SessionConnected)? onConnected,
    }) {
        return ConnectionPage(
            strings: UiStrings(UiLocale.en),
            coordinator: coordinator,
            endpoint: endpoint,
            session: session,
            now: () => now,
            onLogin: (password) async => freshSession(),
            onHostKeyRecovery: onHostKeyRecovery,
            onConnected: onConnected,
        );
    }

    setUp(() {
        link = FakeLink();
        now = DateTime(2026, 12, 21, 12);
    });

    testWidgets('password login succeeds and shows the connect form', (tester) async {
        coordinator = await buildCoordinator(link);
        await loginAs(tester, page());
        expect(find.byKey(const Key('connect.code')), findsOneWidget);
        expect(find.byKey(const Key('connect.submit')), findsOneWidget);
    });

    testWidgets('login failure shows an actionable error', (tester) async {
        coordinator = await buildCoordinator(link);
        final failing = ConnectionPage(
            strings: UiStrings(UiLocale.en),
            coordinator: coordinator,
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
        await tester.enterText(find.byKey(const Key('connect.code')), '123456');
        await tester.tap(find.byKey(const Key('connect.submit')));
        await tester.pump();
        await tester.pump();
        link.fail('pairingRequired');
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const Key('pairing.code')), findsOneWidget);
        await tester.enterText(find.byKey(const Key('pairing.code')), '999');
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
        await tester.enterText(find.byKey(const Key('connect.code')), '123456');
        await tester.tap(find.byKey(const Key('connect.submit')));
        await tester.pump();
        await tester.pump();
        link.fail('hostKeyChanged');
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const Key('hostkey.recover')), findsOneWidget);
        await tester.tap(find.byKey(const Key('hostkey.recover')));
        await tester.pump();
        expect(recovered, 1);
    });

    testWidgets('terminal errors are actionable and retryable', (tester) async {
        coordinator = await buildCoordinator(link);
        await loginAs(tester, page());
        await tester.enterText(find.byKey(const Key('connect.code')), '123456');
        await tester.tap(find.byKey(const Key('connect.submit')));
        await tester.pump();
        await tester.pump();
        link.fail('invalidCode');
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const Key('failed.banner')), findsOneWidget);
        await tester.tap(find.byKey(const Key('failed.retry')));
        await tester.pump();
        await tester.pump();
        expect(link.commands.length, 2);
    });

    testWidgets('a connected session hands control to the session page', (tester) async {
        coordinator = await buildCoordinator(link);
        SessionConnected? connected;
        await loginAs(tester, page(onConnected: (state) => connected = state));
        await tester.enterText(find.byKey(const Key('connect.code')), '123456');
        await tester.tap(find.byKey(const Key('connect.submit')));
        await tester.pump();
        await tester.pump();
        link.succeed();
        await tester.pump();
        await tester.pump();
        expect(connected, isNotNull);
        expect(connected!.info.safety, '482');
    });

    testWidgets('Simplified Chinese strings render on the connect flow', (tester) async {
        coordinator = await buildCoordinator(link);
        await tester.pumpWidget(
            MaterialApp(
                theme: fusionTheme(Brightness.light),
                home: ConnectionPage(
                    strings: UiStrings(UiLocale.zh),
                    coordinator: coordinator,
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
