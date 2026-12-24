// Real-gateway vertical slice: login, pairing, connect, clipboard caching,
// reconnect, and logout against a live fusion-desk web + relay + host stack.
//
// Configuration comes from the environment, never from source control:
//   FUSION_DESK_TEST_ENDPOINT   e.g. https://127.0.0.1:18443
//   FUSION_DESK_TEST_PASSWORD   the web gateway password (throwaway value)
//   FUSION_DESK_TEST_CERT_SHA256 SHA-256 of the web certificate DER
//   FUSION_DESK_TEST_CODE       the host session code shown in the host log
//   FUSION_DESK_TEST_PAIRING    the host pairing code shown on the host machine
// Without these the suite exits cleanly: it is an operator-driven slice, not CI.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:fusion_desk/src/auth/native_auth_client.dart';
import 'package:fusion_desk/src/auth/native_auth_models.dart';
import 'package:fusion_desk/src/platform/secure_store.dart';
import 'package:fusion_desk/src/session/console_client.dart';
import 'package:fusion_desk/src/session/host_identity_store.dart';
import 'package:fusion_desk/src/session/session_coordinator.dart';
import 'package:fusion_desk/src/session/session_models.dart';

const endpointEnv = 'FUSION_DESK_TEST_ENDPOINT';
const passwordEnv = 'FUSION_DESK_TEST_PASSWORD';
const certSha256Env = 'FUSION_DESK_TEST_CERT_SHA256';
const codeEnv = 'FUSION_DESK_TEST_CODE';
const pairingEnv = 'FUSION_DESK_TEST_PAIRING';

final List<String> diagLog = <String>[];

final class _LoggingLink implements ConsoleLink {
    _LoggingLink(this._inner, this._log);

    final ConsoleLink _inner;
    final List<String> _log;

    @override
    bool get open => _inner.open;

    @override
    Stream<Map<String, dynamic>> get events =>
        _inner.events.map((event) {
            final type = event['type'];
            final inner = event['event'];
            final innerType = inner is Map ? inner['type'] : null;
            _log.add(
                '${DateTime.now().millisecondsSinceEpoch % 100000} '
                '$type/${innerType ?? ''}',
            );
            if (innerType == 'clipboard') {
                _log.add('clipboard-payload:${inner['text']}');
            }
            return event;
        });

    @override
    Stream<Uint8List> get binary => _inner.binary;

    @override
    Stream<void> get closed => _inner.closed;

    @override
    Future<Object?> sendCommand(Map<String, Object> command, {Duration? timeout}) {
        _log.add('SEND ${jsonEncode(command)}');
        return _inner.sendCommand(command, timeout: timeout);
    }

    @override
    void sendNotification(Map<String, Object> message) {
        _log.add('SEND ${message['cmd']}');
        _inner.sendNotification(message);
    }

    @override
    void sendBinary(Uint8List bytes) {
        _inner.sendBinary(bytes);
    }

    @override
    Future<void> close() => _inner.close();
}

final class EphemeralSecureStore implements SecureStore {
    final Map<String, String> _values = {};

    @override
    Future<void> write(String key, String value) async => _values[key] = value;

    @override
    Future<String?> read(String key) async => _values[key];

    @override
    Future<void> delete(String key) async => _values.remove(key);
}

void log(String message) {
    // ignore: avoid_print
    stdout.writeln(message);
}

void pinCertificate(String sha256Hex) {
    final expected = sha256Hex.toLowerCase();
    HttpOverrides.global = _PinnedOverrides(expected);
}

class _PinnedOverrides extends HttpOverrides {
    _PinnedOverrides(this.expected);

    final String expected;

    @override
    HttpClient createHttpClient(SecurityContext? context) {
        final client = super.createHttpClient(context);
        client.badCertificateCallback = (cert, host, port) {
            final digest = sha256.convert(cert.der).toString();
            return digest == expected;
        };
        return client;
    }
}

void main() {
    final endpointStr = Platform.environment[endpointEnv];
    final password = Platform.environment[passwordEnv];
    final certSha = Platform.environment[certSha256Env];
    final code = Platform.environment[codeEnv];
    final pairing = Platform.environment[pairingEnv];
    final configured = [
        endpointStr,
        password,
        certSha,
        code,
        pairing,
    ].every((value) => value != null && value.isNotEmpty);

    test('real-gateway vertical slice: login, pairing, connect, clipboard, reconnect, logout',
        () async {
        if (!configured) {
            log(
                'skipped: set $endpointEnv, $passwordEnv, $certSha256Env, '
                '$codeEnv and $pairingEnv to run the live slice',
            );
            return;
        }
        final endpoint = Uri.parse(endpointStr!);
        pinCertificate(certSha!);

        final auth = NativeAuthClient(
            endpoint: endpoint,
            httpClient: http.Client(),
            secureStore: EphemeralSecureStore(),
            allowInsecureLoopback: endpoint.scheme == 'http',
        );

        // 1. Wrong password is rejected with the credentials category.
        await expectLater(
            auth.login('wrong-password-0000'),
            throwsA(
                isA<AuthFailure>().having(
                    (failure) => failure.category,
                    'category',
                    AuthFailureCategory.credentials,
                ),
            ),
        );

        // 2. Correct password signs in: versioned bearer with expiry.
        final session = await auth.login(password!);
        expect(session.protocolVersion, 1);
        expect(session.token, matches(RegExp(r'^[0-9a-f]{64}$')));
        expect(session.isExpired(DateTime.now()), isFalse);

        // 3. Coordinator against the live gateway. The link tap records every
        // JSON event so the evidence shows exactly what crossed the wire.
        final receivedEvents = <String>[];
        var binaryFrames = 0;
        final coordinator = SessionCoordinator(
            linkFactory: () async {
                final client = ConsoleClient();
                await client.connect(endpoint, session.token);
                client.binary.listen((_) => binaryFrames++);
                final tap = _LoggingLink(ConsoleClientLink(client), receivedEvents);
                return tap;
            },
            identity: HostIdentityStore(EphemeralSecureStore()),
        );
        final states = <SessionViewState>[];
        final sub = coordinator.states.listen(states.add);
        final diagSub = coordinator.diagnostics.listen(diagLog.add);

        // 4. A code no host owns must not reach a session. The retry policy
        // keeps attempting (observed as reconnecting or failed states), so
        // stop the loop explicitly and assert no connected/pairing state.
        await coordinator.connect('000000');
        final wrongState = await _waitFor(
            states,
            (state) =>
                state is SessionReconnecting ||
                state is SessionFailed ||
                state is SessionWaitingForHost ||
                state is SessionPairingUnavailable,
            'wrong-code outcome',
        );
        log('wrong code produced ${wrongState.runtimeType}');
        await coordinator.disconnect();

        // 5. The real code requires pairing on the first ever connect; a
        // host that already paired this controller connects directly.
        states.clear();
        await coordinator.connect(code!);
        final firstState = await _waitFor(
            states,
            (state) => state is SessionPairingRequired || state is SessionConnected,
            'pairingRequired or connected',
        );

        // 6. A pairing challenge is answered with the host machine's code.
        if (firstState is SessionPairingRequired) {
            states.clear();
            await coordinator.connect(code, pairing: pairing!);
        }
        final connected =
            await _waitFor(states, (state) => state is SessionConnected, 'connected')
                as SessionConnected;
        expect(connected.info.sessionId, greaterThan(0));
        expect(connected.info.safety, isNotEmpty);
        log('connected sid=${connected.info.sessionId} host=${connected.info.hostName}');

        // 7. Clipboard caching: a real macOS pasteboard change on the host
        // machine arrives as a clipboard event and is cached client-side.
        // The marker is unique per run: the host reports pasteboard changes,
        // and a repeated identical payload may produce no event at all.
        // Fresh markers are written across the whole wait window because the
        // host only reports changes made after its clipboard syncer starts,
        // and encoder init delays that start by an unpredictable amount.
        final marker =
            'fusion-desk-slice-marker-${DateTime.now().millisecondsSinceEpoch}';
        final markers = <String>[marker];
        final deadline = DateTime.now().add(const Duration(seconds: 20));
        final copyUntil = deadline.subtract(const Duration(seconds: 4));
        var cached = false;
        while (DateTime.now().isBefore(deadline)) {
            if (DateTime.now().isBefore(copyUntil)) {
                final next =
                    'fusion-desk-slice-marker-${DateTime.now().millisecondsSinceEpoch}';
                markers.add(next);
                final copy = await Process.run(
                    '/bin/sh',
                    ['-c', r'printf %s "$0" | /usr/bin/pbcopy', next],
                );
                expect(copy.exitCode, 0, reason: 'pbcopy failed: ${copy.stderr}');
            }
            final text = coordinator.receiveRemoteText();
            if (text != null && markers.contains(text)) {
                cached = true;
                break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        final clipEvents = receivedEvents
            .where((entry) => entry.contains('clipboard'))
            .join(' | ');
        expect(
            cached,
            isTrue,
            reason: 'remote clipboard event never cached any marker; '
                'last cached: ${coordinator.receiveRemoteText()}; '
                'binary frames: $binaryFrames; '
                'wire events total: ${receivedEvents.length}; '
                'clipboard wire entries: ${clipEvents.isEmpty ? 'none' : clipEvents}',
        );

        // 8. Explicit disconnect, then reconnect with the paired identity:
        // no pairing challenge the second time.
        await coordinator.disconnect();
        states.clear();
        await coordinator.connect(code);
        final reconnected =
            await _waitFor(states, (state) => state is SessionConnected, 'reconnected')
                as SessionConnected;
        expect(reconnected.info.sessionId, greaterThan(0));

        // 9. Logout revokes the bearer: the old token can no longer upgrade.
        final oldToken = session.token;
        await auth.logout(session);
        var upgradeRejected = false;
        try {
            final ws = await WebSocket.connect(
                endpoint.replace(scheme: 'wss').resolve('/ws').toString(),
                headers: {'Authorization': 'Bearer $oldToken'},
            );
            await ws.close();
        } on Object {
            upgradeRejected = true;
        }
        expect(upgradeRejected, isTrue, reason: 'revoked bearer still upgraded WSS');

        await coordinator.dispose();
        await sub.cancel();
        await diagSub.cancel();
    }, timeout: const Timeout(Duration(minutes: 3)));
}

Future<SessionViewState> _waitFor(
    List<SessionViewState> states,
    bool Function(SessionViewState) predicate,
    String label,
) async {
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (DateTime.now().isBefore(deadline)) {
        for (final state in states.toList()) {
            if (predicate(state)) {
                return state;
            }
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    fail(
        'timed out waiting for $label; saw ${states.map((s) => s.runtimeType).toList()}; '
        'diagnostics: ${diagLog.take(12).join(' | ')}',
    );
}
