import 'dart:async';
import 'dart:convert';
import 'dart:io' show TlsException;

import 'package:http/http.dart' as http;

import '../platform/secure_store.dart';
import 'native_auth_models.dart';

abstract interface class AuthClient {
    Uri get endpoint;
    set endpoint(Uri value);
    Future<AuthSession> login(String password);
    Future<void> logout(AuthSession session);
}

final class NativeAuthClient implements AuthClient {
  NativeAuthClient({
    required Uri endpoint,
    required this.httpClient,
    required this.secureStore,
    this.allowInsecureLoopback = false,
    DateTime Function()? now,
  }) : endpoint = endpoint,
       _now = now ?? DateTime.now {
    _requireTls(endpoint);
  }

  static const supportedProtocolVersion = 1;
  static const maximumResponseBytes = 4096;
  static const requestTimeout = Duration(seconds: 15);

  @override
  Uri endpoint;
  final http.Client httpClient;
  final SecureStore secureStore;
  final bool allowInsecureLoopback;
  final DateTime Function() _now;

  @override
  Future<AuthSession> login(String password) async {
    _requireTls(endpoint);
    final uri = endpoint.resolve('/api/native/v1/login');
    final http.Response response;
    try {
      response = await httpClient
          .post(
            uri,
            headers: const <String, String>{
              'content-type': 'application/json; charset=utf-8',
              'accept': 'application/json',
            },
            body: jsonEncode(<String, String>{'password': password}),
          )
          .timeout(requestTimeout);
    } on TlsException {
      throw const AuthFailure(AuthFailureCategory.tls);
    } on Exception {
      throw const AuthFailure(AuthFailureCategory.network);
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const AuthFailure(AuthFailureCategory.credentials);
    }
    if (response.statusCode != 200 || response.bodyBytes.length > maximumResponseBytes) {
      throw const AuthFailure(AuthFailureCategory.protocol);
    }
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is! Map<String, dynamic> || body['protocolVersion'] != supportedProtocolVersion) {
        throw const AuthFailure(AuthFailureCategory.protocolVersion);
      }
      final token = body['token'];
      final idle = body['idleExpiresAt'];
      final absolute = body['absoluteExpiresAt'];
      if (token is! String || !_isToken(token) || idle is! String || absolute is! String) {
        throw const AuthFailure(AuthFailureCategory.protocol);
      }
      final session = AuthSession(
        endpoint: endpoint,
        token: token,
        idleExpiresAt: DateTime.parse(idle).toUtc(),
        absoluteExpiresAt: DateTime.parse(absolute).toUtc(),
        protocolVersion: supportedProtocolVersion,
        splitVideo: response.headers['x-fusion-video'] == 'split-v1',
      );
      if (session.isExpired(_now())) {
        throw const AuthFailure(AuthFailureCategory.expired);
      }
      try {
        await secureStore.write(nativeTokenStorageKey, token);
      } on Object {
        throw const AuthFailure(AuthFailureCategory.storage);
      }
      return session;
    } on AuthFailure {
      rethrow;
    } on Object {
      throw const AuthFailure(AuthFailureCategory.protocol);
    }
  }

  @override
  Future<void> logout(AuthSession session) async {
    try {
      if (session.isExpired(_now())) {
        throw const AuthFailure(AuthFailureCategory.expired);
      }
      _requireTls(session.endpoint);
      try {
        final response = await httpClient
            .post(
              session.endpoint.resolve('/api/native/v1/logout'),
              headers: <String, String>{'authorization': 'Bearer ${session.token}'},
            )
            .timeout(requestTimeout);
        if (response.statusCode != 204 && response.statusCode != 401) {
          throw const AuthFailure(AuthFailureCategory.protocol);
        }
      } on AuthFailure {
        rethrow;
      } on Exception {
        throw const AuthFailure(AuthFailureCategory.network);
      }
    } finally {
      await secureStore.delete(nativeTokenStorageKey);
    }
  }

  void _requireTls(Uri uri) {
    final loopback =
        uri.host == 'localhost' ||
        uri.host == '127.0.0.1' ||
        uri.host == '::1' ||
        uri.host == '[::1]';
    if (uri.scheme != 'https' && !(allowInsecureLoopback && loopback && uri.scheme == 'http')) {
      throw const AuthFailure(AuthFailureCategory.tls);
    }
  }

  bool _isToken(String token) {
    return token.length == 64 && RegExp(r'^[0-9a-f]{64}$').hasMatch(token);
  }
}
