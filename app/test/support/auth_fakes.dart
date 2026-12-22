import 'package:fusion_desk/src/auth/native_auth_client.dart';
import 'package:fusion_desk/src/auth/native_auth_models.dart';
import 'package:fusion_desk/src/platform/secure_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Client noopHttpClient() {
    return MockClient((request) async => http.Response('{}', 404));
}

final class FakeAuthClient implements AuthClient {
    FakeAuthClient(this.endpoint, this.store, this._token);

    @override
    Uri endpoint;
    final SecureStore store;
    final String _token;

    @override
    Future<AuthSession> login(String password) async {
        final session = AuthSession(
            endpoint: endpoint,
            token: _token,
            idleExpiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
            absoluteExpiresAt: DateTime.now().toUtc().add(const Duration(hours: 8)),
            protocolVersion: 1,
        );
        await store.write(nativeTokenStorageKey, _token);
        return session;
    }

    @override
    Future<void> logout(AuthSession session) async {
        await store.delete(nativeTokenStorageKey);
    }
}
