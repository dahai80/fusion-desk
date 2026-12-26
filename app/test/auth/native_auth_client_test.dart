import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/auth/native_auth_client.dart';
import 'package:fusion_desk/src/auth/native_auth_models.dart';
import 'package:fusion_desk/src/platform/secure_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const token = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

final class MemorySecureStore implements SecureStore {
  final Map<String, String> values = <String, String>{};

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    if (failWrites) throw StateError('storage unavailable');
    values[key] = value;
  }

  bool failWrites = false;
}

void main() {
  late MemorySecureStore store;
  late Uri endpoint;

  Map<String, Object> successBody({int version = 1}) => <String, Object>{
    'token': token,
    'idleExpiresAt': '2026-12-21T01:00:00Z',
    'absoluteExpiresAt': '2026-12-21T12:00:00Z',
    'protocolVersion': version,
  };

  NativeAuthClient clientWith(http.Client httpClient, {DateTime Function()? now}) {
    return NativeAuthClient(
      endpoint: endpoint,
      httpClient: httpClient,
      secureStore: store,
      allowInsecureLoopback: true,
      now: now ?? () => DateTime.utc(2026, 12, 21),
    );
  }

  setUp(() {
    store = MemorySecureStore();
    endpoint = Uri.parse('http://127.0.0.1:43210');
  });

  test(
    'native login enables the optional independent video channel only when advertised',
    () async {
      final httpClient = MockClient(
        (_) async =>
            http.Response(jsonEncode(successBody()), 200, headers: {'x-fusion-video': 'split-v1'}),
      );
      expect((await clientWith(httpClient).login('fixture')).splitVideo, isTrue);
    },
  );

  test('login validates version then stores token and logout always deletes', () async {
    final requests = <http.BaseRequest>[];
    final bodies = <String>[];
    final httpClient = MockClient.streaming((request, bodyStream) async {
      requests.add(request);
      bodies.add(await bodyStream.bytesToString());
      if (request.url.path.endsWith('/logout')) {
        return http.StreamedResponse(const Stream<List<int>>.empty(), 204);
      }
      return http.StreamedResponse(
        Stream<List<int>>.value(utf8.encode(jsonEncode(successBody()))),
        200,
        headers: <String, String>{'content-type': 'application/json'},
      );
    });
    final client = clientWith(httpClient);
    final session = await client.login('pässword');
    expect(session.token, token);
    expect(session.idleExpiresAt, DateTime.utc(2026, 12, 21, 1));
    expect(session.absoluteExpiresAt, DateTime.utc(2026, 12, 21, 12));
    expect(session.protocolVersion, 1);
    expect(session.splitVideo, isFalse);
    expect(store.values['native-auth-token'], token);
    expect(requests[0].method, 'POST');
    expect(requests[0].url.path, '/api/native/v1/login');
    expect(requests[0].headers, isNot(contains('cookie')));
    expect(requests[0].headers, isNot(contains('authorization')));
    expect(jsonDecode(bodies[0]), <String, String>{'password': 'pässword'});
    await client.logout(session);
    expect(requests[1].url.path, '/api/native/v1/logout');
    expect(requests[1].headers['authorization'], 'Bearer $token');
    expect(store.values, isEmpty);
  });

  test('version mismatch rejects before storing session and sanitizes server data', () async {
    final client = clientWith(
      MockClient((request) async {
        return http.Response(jsonEncode(successBody(version: 2)), 200);
      }),
    );
    await expectLater(
      client.login('password'),
      throwsA(
        isA<AuthFailure>().having(
          (error) => error.category,
          'category',
          AuthFailureCategory.protocolVersion,
        ),
      ),
    );
    expect(store.values, isEmpty);
    try {
      await client.login('password');
    } on AuthFailure catch (error) {
      expect(error.toString(), isNot(contains(token)));
      expect(error.toString(), isNot(contains('password')));
    }
  });

  test('non HTTPS endpoint is rejected without network access', () async {
    var called = false;
    expect(
      () => NativeAuthClient(
        endpoint: Uri.parse('http://controller.example'),
        httpClient: MockClient((request) async {
          called = true;
          return http.Response('', 200);
        }),
        secureStore: store,
      ),
      throwsA(
        isA<AuthFailure>().having((error) => error.category, 'category', AuthFailureCategory.tls),
      ),
    );
    expect(called, isFalse);
  });

  test('expired stored session deletes token and does not contact logout', () async {
    await store.write('native-auth-token', token);
    final session = AuthSession(
      endpoint: endpoint,
      token: token,
      idleExpiresAt: DateTime.utc(2026, 12, 21, 1),
      absoluteExpiresAt: DateTime.utc(2026, 12, 21, 12),
      protocolVersion: 1,
    );
    var called = false;
    final client = clientWith(
      MockClient((request) async {
        called = true;
        return http.Response('', 204);
      }),
      now: () => DateTime.utc(2026, 12, 21, 13),
    );
    await expectLater(
      client.logout(session),
      throwsA(
        isA<AuthFailure>().having(
          (error) => error.category,
          'category',
          AuthFailureCategory.expired,
        ),
      ),
    );
    expect(called, isFalse);
    expect(store.values, isEmpty);
  });

  test('unauthorized and network failures are categorized without secrets', () async {
    final unauthorized = clientWith(
      MockClient((request) async {
        return http.Response('{"error":"$token"}', 401);
      }),
    );
    try {
      await unauthorized.login('secret-password');
      fail('login should fail');
    } on AuthFailure catch (error) {
      expect(error.category, AuthFailureCategory.credentials);
      expect(error.toString(), isNot(contains(token)));
      expect(error.toString(), isNot(contains('secret-password')));
    }
    expect(store.values, isEmpty);
    final network = clientWith(
      MockClient((request) async {
        throw http.ClientException('connection containing $token', request.url);
      }),
    );
    try {
      await network.login('secret-password');
      fail('login should fail');
    } on AuthFailure catch (error) {
      expect(error.category, AuthFailureCategory.network);
      expect(error.toString(), isNot(contains(token)));
      expect(error.toString(), isNot(contains('secret-password')));
    }
  });

  test('TLS and secure storage failures remain distinct from credential failures', () async {
    final tls = clientWith(MockClient((_) async => throw const HandshakeException()));
    await expectLater(tls.login('fixture'), throwsA(
      isA<AuthFailure>().having((e) => e.category, 'category', AuthFailureCategory.tls),
    ));
    store.failWrites = true;
    final valid = clientWith(MockClient((_) async => http.Response(jsonEncode(successBody()), 200)));
    await expectLater(valid.login('fixture'), throwsA(
      isA<AuthFailure>().having((e) => e.category, 'category', AuthFailureCategory.storage),
    ));
    expect(store.values, isEmpty);
  });

  test('malformed, oversized, and storage failures are visible and do not retain token', () async {
    final malformed = clientWith(
      MockClient((request) async {
        return http.Response('{', 200);
      }),
    );
    await expectLater(
      malformed.login('password'),
      throwsA(
        isA<AuthFailure>().having(
          (error) => error.category,
          'category',
          AuthFailureCategory.protocol,
        ),
      ),
    );
    final oversized = clientWith(
      MockClient((request) async {
        return http.Response(' ' * 4097, 200);
      }),
    );
    await expectLater(
      oversized.login('password'),
      throwsA(
        isA<AuthFailure>().having(
          (error) => error.category,
          'category',
          AuthFailureCategory.protocol,
        ),
      ),
    );
    expect(store.values, isEmpty);
  });

  test('real HTTP transport uses exact login and bearer logout requests', () async {
    final requests = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      requests.add(
        '${request.method} ${request.uri.path} '
        '${request.headers.value(HttpHeaders.authorizationHeader)} $body',
      );
      if (request.uri.path == '/api/native/v1/login') {
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(successBody()));
      } else {
        request.response.statusCode = HttpStatus.noContent;
      }
      await request.response.close();
    });
    addTearDown(() async {
      await subscription.cancel();
      await server.close(force: true);
    });
    final client = clientWith(http.Client(), now: () => DateTime.utc(2026, 12, 21));
    client.endpoint = Uri.parse('http://127.0.0.1:${server.port}');
    final session = await client.login('password');
    await client.logout(session);
    expect(requests, <String>[
      'POST /api/native/v1/login null {"password":"password"}',
      'POST /api/native/v1/logout Bearer $token ',
    ]);
  });
}
