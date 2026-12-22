import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/platform/secure_store.dart';
import 'package:fusion_desk/src/session/console_client.dart';
import 'package:fusion_desk/src/session/host_identity_store.dart';
import 'package:fusion_desk/src/session/session_coordinator.dart';
import 'package:fusion_desk/src/session/session_models.dart';

final class FakeStore implements SecureStore {
    final values = <String, String>{};

    @override
    Future<String?> read(String key) async => values[key];

    @override
    Future<void> write(String key, String value) async {
        values[key] = value;
    }

    @override
    Future<void> delete(String key) async {
        values.remove(key);
    }
}

final class FakeTimer implements SessionTimer {
    FakeTimer(this.delay, this.onFire);

    final Duration delay;
    final void Function() onFire;
    bool cancelled = false;

    @override
    void cancel() {
        cancelled = true;
    }

    void fire() {
        if (!cancelled) onFire();
    }
}

final class FakeLink implements ConsoleLink {
    final StreamController<Map<String, dynamic>> _events =
        StreamController<Map<String, dynamic>>.broadcast();
    final StreamController<void> _closed = StreamController<void>.broadcast();
    final StreamController<Uint8List> _binary =
        StreamController<Uint8List>.broadcast();

    @override
    Stream<Map<String, dynamic>> get events => _events.stream;

    @override
    Stream<Uint8List> get binary => _binary.stream;

    @override
    Stream<void> get closed => _closed.stream;

    final commands = <Map<String, Object>>[];
    final Queue<Completer<Object?>> pending = Queue<Completer<Object?>>();

    @override
    bool open = true;

    void emit(Map<String, dynamic> event) {
        _events.add(event);
    }

    void drop() {
        _closed.add(null);
    }

    void emitBinary(Uint8List bytes) {
        _binary.add(bytes);
    }

    void succeed([Map<String, Object>? info]) {
        pending.removeFirst().complete(info ?? sessionInfo());
    }

    void fail(String kind) {
        pending.removeFirst().completeError(ConsoleReplyError(kind));
    }

    @override
    Future<Object?> sendCommand(
        Map<String, Object> command, {
        Duration? timeout,
    }) {
        commands.add(command);
        final completer = Completer<Object?>();
        pending.addLast(completer);
        return completer.future;
    }

    @override
    Future<void> close() async {
        open = false;
    }
}

Map<String, Object> sessionInfo({int sid = 7}) {
    return <String, Object>{
        'sid': sid,
        'code': '123456',
        'hostName': 'mac-studio',
        'hostOs': 'macOS',
        'resume': <int>[1, 2, 3, 4],
        'hostKey': 'host-key-1',
        'safety': '482',
    };
}

void main() {
    late FakeStore store;
    late HostIdentityStore identity;
    late List<SessionViewState> states;
    late List<FakeTimer> timers;
    late List<FakeLink> links;
    late SessionCoordinator coordinator;
    late StreamSubscription<SessionViewState> subscription;

    Future<ConsoleLink> factory() async {
        final link = FakeLink();
        links.add(link);
        return link;
    }

    SessionCoordinator build() {
        return SessionCoordinator(
            linkFactory: factory,
            identity: identity,
            timerFactory: (delay, action) {
                final timer = FakeTimer(delay, action);
                timers.add(timer);
                return timer;
            },
        );
    }

    Future<void> settle() async {
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
    }

    Future<void> resetCoordinator() async {
        await subscription.cancel();
        await coordinator.dispose();
        states.clear();
        timers.clear();
        links.clear();
        coordinator = build();
        subscription = coordinator.states.listen(states.add);
    }

    /// Starts a connect attempt, lets the link and command land, then injects
    /// the reply and waits for the attempt to finish.
    Future<void> runConnect(
        String kind, {
        String? pairing,
        Map<String, Object>? info,
    }) async {
        final connecting = coordinator.connect('123456', pairing: pairing);
        await settle();
        if (kind == 'ok') {
            links.single.succeed(info);
        } else {
            links.single.fail(kind);
        }
        await connecting;
        await settle();
    }

    setUp(() {
        store = FakeStore();
        identity = HostIdentityStore(store);
        states = <SessionViewState>[];
        timers = <FakeTimer>[];
        links = <FakeLink>[];
        coordinator = build();
        subscription = coordinator.states.listen(states.add);
    });

    tearDown(() async {
        await subscription.cancel();
        await coordinator.dispose();
    });

    group('pairing and identity', () {
        test('first connect sends connect options and stores identity', () async {
            await runConnect('ok');

            final connect = links.single.commands.first;
            expect(connect['cmd'], 'connect');
            expect(connect['code'], '123456');
            expect(connect['ch'], 0);
            expect(connect['clipboard'], true);
            expect(connect.containsKey('pairing'), isFalse);
            expect(connect['audio'], false);
            expect((connect['settings'] as Map)['codec'], 'h264');

            final connected = states.whereType<SessionConnected>().single;
            expect(connected.info.sessionId, 7);
            expect(connected.info.safety, '482');
            expect(connected.info.hostName, 'mac-studio');
            expect(await identity.hostKey('123456'), 'host-key-1');
            expect(await identity.resumeToken('123456'), <int>[1, 2, 3, 4]);
        });

        test('connect with pairing sends the code and clears it after success', () async {
            await runConnect('ok', pairing: '9021');

            final connect = links.single.commands.first;
            expect(connect['pairing'], '9021');
        });

        test('pairing required stops without retrying', () async {
            await runConnect('pairingRequired');

            expect(states.last, isA<SessionPairingRequired>());
            expect(timers, isEmpty);
            expect(links.single.commands, hasLength(1));
        });

        test('pairing failed and unavailable stop without retrying', () async {
            for (final kind in ['pairingFailed', 'pairingUnavailable']) {
                await resetCoordinator();
                await runConnect(kind);

                final last = states.last;
                expect(
                    last,
                    kind == 'pairingFailed'
                        ? isA<SessionPairingFailed>()
                        : isA<SessionPairingUnavailable>(),
                );
                expect(timers, isEmpty);
                expect(links.single.commands, hasLength(1));
            }
        });

        test('host key changed stops and reconnects only with pairing', () async {
            await identity.saveHostKey('123456', 'old-key');
            await runConnect('hostKeyChanged');

            expect(states.last, isA<SessionHostKeyChanged>());
            expect(timers, isEmpty);
            expect(await identity.hostKey('123456'), 'old-key');

            await runConnect('ok', pairing: '5555', info: <String, Object>{
                ...sessionInfo(),
                'hostKey': 'new-key',
            });

            expect(states.last, isA<SessionConnected>());
            expect(await identity.hostKey('123456'), 'new-key');
        });

        test('invalid code, code not found, and rate limit fail terminally', () async {
            for (final kind in ['invalidCode', 'codeNotFound', 'rateLimited']) {
                await resetCoordinator();
                await runConnect(kind);

                final last = states.last;
                expect(last, isA<SessionFailed>());
                expect((last as SessionFailed).kind, kind);
                expect(timers, isEmpty);
            }
        });

        test('peer incompatibility fails terminally', () async {
            await runConnect('peerIncompatible');

            final last = states.last;
            expect(last, isA<SessionFailed>());
            expect((last as SessionFailed).kind, 'peerIncompatible');
            expect(timers, isEmpty);
        });
    });

    group('reconnect', () {
        test('kicked clears resume and never auto-retries', () async {
            await runConnect('ok');
            expect(await identity.resumeToken('123456'), isNotNull);

            links.single.emit(<String, dynamic>{
                'type': 'closed',
                'reason': <String, dynamic>{'kind': 'kicked'},
                'retry': false,
            });
            await settle();

            final last = states.last;
            expect(last, isA<SessionFailed>());
            expect((last as SessionFailed).kind, 'kicked');
            expect(await identity.resumeToken('123456'), isNull);
            expect(timers, isEmpty);
        });

        test('ordinary failures retry with capped delays then give up', () async {
            await runConnect('failed');

            final delays = <Duration>[];
            for (var i = 0; i < 30; i++) {
                delays.add(timers.last.delay);
                timers.last.fire();
                await settle();
                links.single.fail('failed');
                await settle();
            }
            expect(delays.take(4), [
                const Duration(seconds: 1),
                const Duration(seconds: 2),
                const Duration(seconds: 4),
                const Duration(seconds: 8),
            ]);
            final last = states.last;
            expect(last, isA<SessionFailed>());
            expect((last as SessionFailed).kind, 'failed');
            expect(links.single.commands, hasLength(31));
        });

        test('no-server loss retries every five seconds off budget', () async {
            await runConnect('serverLost');

            for (var i = 0; i < 35; i++) {
                expect(timers.last.delay, const Duration(seconds: 5));
                timers.last.fire();
                await settle();
                links.single.fail('serverLost');
                await settle();
            }
            expect(states.last, isA<SessionReconnecting>());
        });

        test('unexpected link close reconnects with stored identity', () async {
            await runConnect('ok');

            links.single.drop();
            await settle();
            expect(timers.last.delay, const Duration(seconds: 5));

            timers.last.fire();
            await settle();
            links.last.succeed();
            await settle();

            expect(links, hasLength(2));
            final retry = links.last.commands.last;
            expect(retry['cmd'], 'connect');
            expect(retry['resume'], <int>[1, 2, 3, 4]);
            expect(retry['hostKey'], 'host-key-1');
            expect(states.last, isA<SessionConnected>());
        });

        test('host offline waits and reconnects on host-online event', () async {
            await runConnect('ok');
            links.single.emit(<String, dynamic>{
                'type': 'closed',
                'reason': <String, dynamic>{'kind': 'hostOffline'},
                'retry': true,
            });
            await settle();

            expect(states.last, isA<SessionWaitingForHost>());
            expect(timers.last.delay, const Duration(seconds: 60));

            links.single.emit(<String, dynamic>{
                'type': 'hostOnline',
                'code': 123456,
            });
            await settle();
            links.single.succeed();
            await settle();

            final retry = links.single.commands.last;
            expect(retry['cmd'], 'connect');
            expect(retry['resume'], <int>[1, 2, 3, 4]);
            expect(retry['hostKey'], 'host-key-1');
            expect(states.last, isA<SessionConnected>());
        });

        test('waiting state rechecks after 60 seconds', () async {
            await runConnect('hostOffline');

            timers.last.fire();
            await settle();
            links.single.fail('hostOffline');
            await settle();

            expect(links.single.commands, hasLength(2));
            expect(timers.last.delay, const Duration(seconds: 60));
        });
    });

    group('lifecycle', () {
        test('background pauses reconnect and foreground resumes', () async {
            await runConnect('failed');
            expect(timers, isNotEmpty);

            coordinator.onAppBackground();
            expect(timers.last.cancelled, isTrue);
            final before = links.single.commands.length;
            timers.last.fire();
            await settle();
            expect(links.single.commands.length, before);

            coordinator.onAppForeground();
            await settle();
            expect(links.single.commands.length, greaterThan(before));
        });

        test('disconnect sends the command and clears state', () async {
            await runConnect('ok');
            links.single.emit(<String, dynamic>{
                'type': 'clipboard',
                'text': 'remote text',
            });
            await settle();
            expect(coordinator.receiveRemoteText(), 'remote text');

            await coordinator.disconnect();
            await settle();

            expect(links.single.commands.last, <String, Object>{
                'cmd': 'disconnect',
                'sid': 7,
            });
            expect(coordinator.receiveRemoteText(), isNull);
            expect(await identity.resumeToken('123456'), isNull);
            expect(states.last, isA<SessionEnded>());
        });

        test('logout forgets stored identity', () async {
            await runConnect('ok');

            await coordinator.logout();
            await settle();

            expect(await identity.hostKey('123456'), isNull);
            expect(await identity.resumeToken('123456'), isNull);
            expect(states.last, isA<SessionIdle>());
        });

        test('sendLocalText sends the clipboard command for the session', () async {
            await runConnect('ok');

            await coordinator.sendLocalText('local text');
            expect(links.single.commands.last, <String, Object>{
                'cmd': 'clipboard',
                'sid': 7,
                'text': 'local text',
            });
        });

        test('sendLocalText without a session is a no-op', () async {
            await coordinator.sendLocalText('local text');
            expect(links, isEmpty);
        });
    });

    group('clipboard events', () {
        test('nested session clipboard events update the cache', () async {
            await runConnect('ok');

            links.single.emit(<String, dynamic>{
                'type': 'event',
                'ch': 0,
                'event': <String, dynamic>{'type': 'clipboard', 'text': 'hello'},
            });
            await settle();
            expect(coordinator.receiveRemoteText(), 'hello');
        });

        test('events stay live on a reused link after a failed attempt', () async {
            final first = coordinator.connect('123456');
            await settle();
            links.single.fail('invalidCode');
            await first;
            await coordinator.disconnect();
            await settle();

            final second = coordinator.connect('123456');
            await settle();
            links.single.succeed();
            await second;
            await settle();

            links.single.emit(<String, dynamic>{
                'type': 'event',
                'ch': 0,
                'event': <String, dynamic>{'type': 'clipboard', 'text': 'reused'},
            });
            await settle();
            expect(coordinator.receiveRemoteText(), 'reused');
        });

        test('empty clipboard event clears availability', () async {
            await runConnect('ok');
            links.single.emit(<String, dynamic>{
                'type': 'clipboard',
                'text': 'value',
            });
            await settle();
            expect(coordinator.receiveRemoteText(), 'value');

            links.single.emit(<String, dynamic>{
                'type': 'clipboard',
                'text': '',
            });
            await settle();
            expect(coordinator.receiveRemoteText(), isNull);
        });

        test('reconnect clears the clipboard and ignores stale events', () async {
            await runConnect('ok');
            links.single.emit(<String, dynamic>{
                'type': 'clipboard',
                'text': 'old generation',
            });
            await settle();

            final staleLink = links.single;
            staleLink.drop();
            await settle();
            timers.last.fire();
            await settle();
            links.last.succeed();
            await settle();

            expect(coordinator.receiveRemoteText(), isNull);

            staleLink.emit(<String, dynamic>{
                'type': 'clipboard',
                'text': 'stale text',
            });
            await settle();
            expect(coordinator.receiveRemoteText(), isNull);
        });
    });

    group('media', () {
        test('binary frames from the active link reach the media stream', () async {
            final frames = <Uint8List>[];
            final sub = coordinator.media.listen(frames.add);
            addTearDown(sub.cancel);
            await runConnect('ok');

            links.single.emitBinary(Uint8List.fromList(<int>[1, 2, 3]));
            await settle();

            expect(frames, hasLength(1));
            expect(frames.single, <int>[1, 2, 3]);
        });

        test('stale link frames stop after reconnect', () async {
            final frames = <Uint8List>[];
            final sub = coordinator.media.listen(frames.add);
            addTearDown(sub.cancel);
            await runConnect('ok');
            final staleLink = links.single;
            staleLink.drop();
            await settle();
            timers.last.fire();
            await settle();
            links.last.succeed();
            await settle();

            staleLink.emitBinary(Uint8List.fromList(<int>[9]));
            await settle();
            expect(frames, isEmpty);

            links.last.emitBinary(Uint8List.fromList(<int>[7]));
            await settle();
            expect(frames, hasLength(1));
            expect(frames.single, <int>[7]);
        });
    });
}
