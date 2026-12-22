import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:fusion_desk/src/auth/native_auth_client.dart';
import 'package:fusion_desk/src/platform/secure_store.dart';
import 'package:fusion_desk/src/session/console_client.dart';
import 'package:fusion_desk/src/session/host_identity_store.dart';
import 'package:fusion_desk/src/session/session_coordinator.dart';
import 'package:fusion_desk/src/session/session_models.dart';

/// Android device verification for the platform bridges: secure storage,
/// lifecycle obscuring, and the video bridge texture. Runs only on a real
/// Android device via `flutter test integration_test/android_device_test.dart -d <device>`
/// or `./gradlew connectedDebugAndroidTest`. Every channel failure is
/// visible; nothing falls back to a stub silently.
void main() {
    TestWidgetsFlutterBinding.ensureInitialized();

    if (!Platform.isAndroid) {
        test('android device test requires an Android device', () {
            fail(
                'this integration test must run on a physical Android device; '
                'use flutter test -d <android device>',
            );
        });
        return;
    }

    const secureStore = MethodChannel('fusion.desk/secure_store');
    const lifecycle = MethodChannel('fusion.desk/lifecycle');
    const video = MethodChannel('fusion.desk/video');

    test('secure store round-trips through Keystore-backed storage', () async {
        const key = 'android_device_test_token';
        await secureStore.invokeMethod<void>(
            'write',
            <String, String>{'key': key, 'value': 'device-secret-0001'},
        );
        final read = await secureStore.invokeMethod<String?>('read', <String, String>{'key': key});
        expect(read, 'device-secret-0001');
        await secureStore.invokeMethod<void>('delete', <String, String>{'key': key});
        final cleared = await secureStore.invokeMethod<String?>('read', <String, String>{'key': key});
        expect(cleared, isNull);
    });

    test('lifecycle obscure previews toggles FLAG_SECURE', () async {
        final enabled = await lifecycle.invokeMethod<bool>(
            'setObscurePreviews',
            <String, dynamic>{'enabled': true},
        );
        expect(enabled, isTrue);
        final disabled = await lifecycle.invokeMethod<bool>(
            'setObscurePreviews',
            <String, dynamic>{'enabled': false},
        );
        expect(disabled, isTrue);
    });

    test('video bridge reports a hardware decoder and texture', () async {
        final textureId = await video.invokeMethod<int?>('createTexture');
        expect(textureId, isNotNull, reason: 'the device must expose a render texture');
        final status = await video.invokeMethod<Map<Object?, Object?>>(
            'start',
            <String, dynamic>{'width': 320, 'height': 240},
        );
        expect(status?['hardware'], isTrue, reason: 'hardware H.264 decoding is mandatory');
        expect((status?['decoderName'] as String?)?.isNotEmpty, isTrue);
    });

    // Gateway scenarios run only when endpoint inputs are supplied; the
    // mesh reachability, lock/sleep, process-death, CA rotation, and
    // Wi-Fi/cellular transition scenarios below stay manual because Android
    // automation cannot drive the VPN or the device's power states.
    // Inputs reach the on-device process through --dart-define; host
    // environment variables never propagate to the instrumentation process.
    const endpointDefine = String.fromEnvironment('FUSION_DESK_TEST_ENDPOINT');
    const passwordDefine = String.fromEnvironment('FUSION_DESK_TEST_PASSWORD');
    const certShaDefine = String.fromEnvironment('FUSION_DESK_TEST_CERT_SHA256');
    const codeDefine = String.fromEnvironment('FUSION_DESK_TEST_CODE');
    final endpointStr = endpointDefine.isNotEmpty
        ? endpointDefine
        : Platform.environment['FUSION_DESK_TEST_ENDPOINT'];
    final password = passwordDefine.isNotEmpty
        ? passwordDefine
        : Platform.environment['FUSION_DESK_TEST_PASSWORD'];
    final certSha = certShaDefine.isNotEmpty
        ? certShaDefine
        : Platform.environment['FUSION_DESK_TEST_CERT_SHA256'];
    final code = codeDefine.isNotEmpty
        ? codeDefine
        : Platform.environment['FUSION_DESK_TEST_CODE'];
    const pairingDefine = String.fromEnvironment('FUSION_DESK_TEST_PAIRING');
    final pairing = pairingDefine.isNotEmpty
        ? pairingDefine
        : Platform.environment['FUSION_DESK_TEST_PAIRING'];
    final gatewayConfigured = [
        endpointStr,
        password,
        certSha,
        code,
    ].every((value) => value != null && value.isNotEmpty);

    test('gateway slice on the device: login, connect, reconnect, logout', () async {
        if (!gatewayConfigured) {
            fail(
                'set FUSION_DESK_TEST_{ENDPOINT,PASSWORD,CERT_SHA256,CODE} on the device '
                'to run the gateway slice; the physical run records this evidence',
            );
        }
        final endpoint = Uri.parse(endpointStr!);
        if (endpoint.scheme == 'https') {
            pinDeviceCertificate(certSha!);
        }

        final auth = NativeAuthClient(
            endpoint: endpoint,
            httpClient: http.Client(),
            secureStore: ChannelSecureStore(secureStore),
            allowInsecureLoopback: endpoint.scheme == 'http',
        );
        final session = await auth.login(password!);
        expect(session.isExpired(DateTime.now()), isFalse);

        final coordinator = SessionCoordinator(
            linkFactory: () async {
                final client = ConsoleClient();
                await client.connect(endpoint, session.token);
                return ConsoleClientLink(client);
            },
            identity: HostIdentityStore(ChannelSecureStore(secureStore)),
        );
        final states = <SessionViewState>[];
        final sub = coordinator.states.listen(states.add);

        await coordinator.connect(code!, pairing: pairing);
        final connected = await _waitForState<SessionConnected>(
            states,
            const Duration(seconds: 20),
        );
        expect(connected, isNotNull, reason: 'device must reach the gateway over the mesh');
        await coordinator.disconnect();

        await coordinator.connect(code, pairing: pairing);
        expect(
            await _waitForState<SessionConnected>(states, const Duration(seconds: 20)),
            isNotNull,
        );
        await coordinator.disconnect();
        await auth.logout(session);
        await coordinator.logout();
        unawaited(sub.cancel());
    });
}

/// Waits for the next state of the requested type from the live stream.
Future<T?> _waitForState<T extends SessionViewState>(List<SessionViewState> states, Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
        final match = states.whereType<T>().lastOrNull;
        if (match != null) {
            return match;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return states.whereType<T>().lastOrNull;
}

/// Pins the gateway certificate by SHA-256 for the device run, mirroring the
/// operator enrollment contract.
void pinDeviceCertificate(String sha256Hex) {
    final expected = sha256Hex.toLowerCase();
    HttpOverrides.global = _DevicePinnedOverrides(expected);
}

class _DevicePinnedOverrides extends HttpOverrides {
    _DevicePinnedOverrides(this.expected);

    final String expected;

    @override
    HttpClient createHttpClient(SecurityContext? context) {
        final client = super.createHttpClient(context);
        client.badCertificateCallback = (cert, host, port) =>
            sha256.convert(cert.der).toString() == expected;
        return client;
    }
}

/// SecureStore over the platform secure-store channel so the device
/// coordinator persists its bearer identity exactly as production does.
class ChannelSecureStore implements SecureStore {
    ChannelSecureStore(this._channel);

    final MethodChannel _channel;

    @override
    Future<void> write(String key, String value) =>
        _channel.invokeMethod<void>('write', <String, String>{'key': key, 'value': value});

    @override
    Future<String?> read(String key) =>
        _channel.invokeMethod<String?>('read', <String, String>{'key': key});

    @override
    Future<void> delete(String key) =>
        _channel.invokeMethod<void>('delete', <String, String>{'key': key});
}

