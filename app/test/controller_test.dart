import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fusion_desk/main.dart';
import 'package:fusion_desk/src/auth/native_auth_client.dart';
import 'package:fusion_desk/src/auth/native_auth_models.dart';
import 'package:fusion_desk/src/platform/secure_store.dart';
import 'package:fusion_desk/src/session/connection_settings.dart';
import 'package:fusion_desk/src/ui/connection_page.dart';

import 'support/session_fakes.dart';
import 'support/auth_fakes.dart';

void main() {
    final endpoint = Uri.parse('https://desk.example');

    ConnectionSettings settings() => ConnectionSettings(
        endpoint: endpoint,
        certSha256: '',
        defaultCode: '',
        defaultPairing: '',
    );

    testWidgets('startup store failure still renders the connection page', (tester) async {
        await tester.pumpWidget(FusionDeskController(
            endpoint: endpoint,
            settingsStore: ConnectionSettingsStore(_ThrowingStore()),
            secureStore: FakeStore(),
            authFactory: (ep, secure) => NativeAuthClient(
                endpoint: ep,
                httpClient: noopHttpClient(),
                secureStore: secure,
                allowInsecureLoopback: true,
            ),
            linkFactory: (session) async => FakeLink(),
        ));
        await tester.pump();
        await tester.pump();
        expect(find.byType(ConnectionPage), findsOneWidget);
    });

    testWidgets('production link factory connects with the live session token', (tester) async {
        FakeLink? captured;
        AuthSession? usedSession;
        final token = 'a' * 64;
        await tester.pumpWidget(FusionDeskController(
            endpoint: endpoint,
            settingsStore: ConnectionSettingsStore(FakeStore()),
            secureStore: FakeStore(),
            initialSettings: settings(),
            authFactory: (ep, secure) => FakeAuthClient(ep, secure, token),
            linkFactory: (session) async {
                usedSession = session;
                captured = FakeLink();
                return captured!;
            },
        ));
        await tester.pump();
        await tester.pump();
        await tester.enterText(find.byKey(const Key('login.password')), 'secret');
        await tester.tap(find.byKey(const Key('login.submit')));
        await tester.pump();
        await tester.pump();
        await tester.enterText(find.byKey(const Key('connect.code')), '123456');
        await tester.pump();
        await tester.tap(find.byKey(const Key('connect.submit')));
        await tester.pump();
        await tester.pump();
        expect(captured, isNotNull, reason: 'link factory was not invoked');
        expect(usedSession, isNotNull);
        expect(usedSession!.token, token);
    });

    testWidgets('import clears the previous session and stored token', (tester) async {
        final secure = FakeStore();
        final token = 'a' * 64;
        await tester.pumpWidget(FusionDeskController(
            endpoint: endpoint,
            settingsStore: ConnectionSettingsStore(FakeStore()),
            secureStore: secure,
            initialSettings: settings(),
            authFactory: (ep, s) => FakeAuthClient(ep, s, token),
            linkFactory: (session) async => FakeLink(),
        ));
        await tester.pump();
        await tester.pump();
        await tester.enterText(find.byKey(const Key('login.password')), 'secret');
        await tester.tap(find.byKey(const Key('login.submit')));
        await tester.pump();
        await tester.pump();
        expect(secure.values[nativeTokenStorageKey], token);

        final newEndpoint = Uri.parse('https://other.example');
        final cert = 'b' * 64;
        final link = 'fusiondesk://connect?v=1&endpoint='
            '${Uri.encodeQueryComponent(newEndpoint.toString())}'
            '&code=999&cert=$cert';
        await tester.runAsync(() async {
            final state = tester.state(find.byType(FusionDeskController));
            await (state as dynamic).debugImportText(link);
        });
        await tester.pump();
        await tester.pump();

        expect(secure.values[nativeTokenStorageKey], isNull);
        expect(find.byKey(const Key('login.password')), findsOneWidget);
    });
}

final class _ThrowingStore implements SecureStore {
    @override
    Future<String?> read(String key) async => throw StateError('secure store unavailable');

    @override
    Future<void> write(String key, String value) async {}

    @override
    Future<void> delete(String key) async {}
}
