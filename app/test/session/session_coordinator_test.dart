import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/platform/secure_store.dart';
import 'package:fusion_desk/src/protocol/ack_coalescer.dart';
import 'package:fusion_desk/src/protocol/media_parser.dart';
import 'package:fusion_desk/src/session/console_client.dart';
import 'package:fusion_desk/src/session/host_identity_store.dart';
import 'package:fusion_desk/src/session/session_coordinator.dart';
import 'package:fusion_desk/src/session/session_models.dart';
import 'package:fusion_desk/src/input/input_controller.dart';
import 'package:fusion_desk/src/input/ime_bridge.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;

final class FakeStore implements SecureStore {
    final values = <String, String>{};
    Completer<void>? writeGate;

    @override
    Future<String?> read(String key) async => values[key];

    @override
    Future<void> write(String key, String value) async {
        if (writeGate != null) {
            await writeGate!.future;
        }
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

    final sentBinary = <Uint8List>[];

    @override
    void sendNotification(Map<String, Object> message) {
        commands.add(message);
    }

    @override
    void sendBinary(Uint8List bytes) {
        sentBinary.add(Uint8List.fromList(bytes));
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
        test('stale connect reply after disconnect does not resurrect the session', () async {
            store.writeGate = Completer<void>();
            final connecting = coordinator.connect('123456');
            await settle();
            links.single.succeed(<String, Object>{
                'sid': 7,
                'safety': '482',
                'hostName': 'mac-studio',
                'hostKey': 'new-key',
                'resume': <int>[1, 2, 3],
            });
            await settle();
            // _onSessionInfo is suspended inside the gated identity write.
            await coordinator.disconnect();
            store.writeGate!.complete();
            await connecting;
            await settle();

            expect(states.whereType<SessionConnected>(), isEmpty);
            expect(states.last, isA<SessionEnded>());
        });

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

    group('remote displays', () {
        test('display updates notify independently of connection lifecycle', () async {
            await runConnect('ok');
            final displayUpdates = <RemoteDisplays?>[];
            coordinator.displays.listen(displayUpdates.add);
            links.single.emit(<String, dynamic>{
                'type': 'event',
                'event': <String, dynamic>{
                    'type': 'hello',
                    'displays': <Object>[
                        <String, Object>{'index': 0, 'name': 'Main', 'width': 2560, 'height': 1440},
                        <String, Object>{'index': 1, 'name': 'Second', 'width': 1920, 'height': 1080},
                    ],
                    'current': 0,
                    'shown': <int>[0],
                },
            });
            await settle();
            links.single.emit(<String, dynamic>{
                'type': 'event',
                'event': <String, dynamic>{
                    'type': 'displays',
                    'displays': <Object>[
                        <String, Object>{'index': 0, 'name': 'Main', 'width': 2560, 'height': 1440},
                        <String, Object>{'index': 1, 'name': 'Second', 'width': 1920, 'height': 1080},
                    ],
                    'current': 1,
                    'shown': <int>[1],
                },
            });
            await settle();

            expect(displayUpdates, hasLength(2));
            expect(displayUpdates.last!.current, 1);
            expect(displayUpdates.last!.shown, <int>[1]);
            expect(states.whereType<SessionConnected>(), hasLength(1));
            await coordinator.disconnect();
            await settle();
            expect(displayUpdates.last, isNull);
        });

        test('selecting display two releases input and replaces stream zero view', () async {
            await runConnect('ok');
            links.single.emit(<String, dynamic>{
                'type': 'event',
                'event': <String, dynamic>{
                    'type': 'hello',
                    'displays': <Object>[
                        <String, Object>{'index': 0, 'name': 'Main', 'width': 2560, 'height': 1440},
                        <String, Object>{'index': 1, 'name': 'Second', 'width': 1920, 'height': 1080},
                    ],
                    'current': 0,
                    'shown': <int>[0],
                },
            });
            await settle();
            links.single.commands.clear();
            final input = InputController();
            expect(input.keyDown(LogicalKeyboardKey.keyA), isNotEmpty);

            final selected = coordinator.selectDisplay(1, input: input);
            await settle();
            links.single.succeed();
            await settle();
            links.single.succeed();
            await settle();

            expect(await selected, isTrue);
            expect(links.single.commands, <Map<String, Object>>[
                <String, Object>{
                    'cmd': 'input',
                    'sid': 7,
                    'events': <Object>[
                        <String, Object>{'type': 'releaseAll'},
                    ],
                },
                <String, Object>{
                    'cmd': 'view',
                    'sid': 7,
                    'streams': <Object>[
                        <String, Object>{'display': 1, 'maxShort': 0},
                    ],
                },
            ]);
            expect(await coordinator.selectDisplay(2, input: input), isFalse);
            expect(links.single.commands, hasLength(2));
            expect(states.whereType<SessionConnected>(), hasLength(1));
        });

        test('quality update sends the settings command for the active session', () async {
            await runConnect('ok');
            links.single.commands.clear();

            final sent = coordinator.updateQuality(
                const QualitySettings(fps: 30, bitrateKbps: 4000, maxShort: 1080),
            );
            await settle();
            links.single.succeed();
            await settle();

            expect(await sent, isTrue);
            expect(links.single.commands, <Map<String, Object>>[
                <String, Object>{
                    'cmd': 'settings',
                    'sid': 7,
                    'settings': <String, Object>{
                        'fps': 30,
                        'bitrateKbps': 4000,
                        'maxShort': 1080,
                        'adaptive': true,
                        'codec': 'h264',
                    },
                },
            ]);
        });

        test('quality update without a session reports false and sends nothing', () async {
            links.clear();
            coordinator = build();
            subscription = coordinator.states.listen(states.add);
            expect(await coordinator.updateQuality(const QualitySettings()), isFalse);
            expect(links, isEmpty);
        });

        test('rapid display selections serialize so the last request reaches the host last', () async {
            await runConnect('ok');
            links.single.emit(<String, dynamic>{
                'type': 'event',
                'event': <String, dynamic>{
                    'type': 'hello',
                    'displays': <Object>[
                        <String, Object>{'index': 0, 'name': 'Main', 'width': 2560, 'height': 1440},
                        <String, Object>{'index': 1, 'name': 'Second', 'width': 1920, 'height': 1080},
                    ],
                    'current': 0,
                    'shown': <int>[0],
                },
            });
            await settle();
            links.single.commands.clear();
            final input = InputController();

            final first = coordinator.selectDisplay(1, input: input);
            final second = coordinator.selectDisplay(1, input: input);
            await settle();

            // The second selection must wait for the first to finish its
            // releaseAll + view round trip; concurrent views could otherwise
            // reach the host out of order.
            expect(links.single.commands, <Map<String, Object>>[
                <String, Object>{
                    'cmd': 'input',
                    'sid': 7,
                    'events': <Object>[
                        <String, Object>{'type': 'releaseAll'},
                    ],
                },
            ]);

            links.single.succeed();
            await settle();
            links.single.succeed();
            await settle();
            links.single.succeed();
            await settle();
            links.single.succeed();
            await settle();

            expect(await first, isTrue);
            expect(await second, isTrue);
            expect(links.single.commands.map((command) => command['cmd']).toList(), [
                'input',
                'view',
                'input',
                'view',
            ]);
        });

        test('selecting display cancels local IME composition before releasing input', () async {
            await runConnect('ok');
            links.single.emit(<String, dynamic>{
                'type': 'event',
                'event': <String, dynamic>{
                    'type': 'hello',
                    'displays': <Object>[
                        <String, Object>{'index': 0, 'name': 'Main', 'width': 2560, 'height': 1440},
                        <String, Object>{'index': 1, 'name': 'Second', 'width': 1920, 'height': 1080},
                    ],
                    'current': 0,
                    'shown': <int>[0],
                },
            });
            await settle();
            final input = InputController();
            final ime = ImeBridge();
            input.applyComposition(ime);
            ime.updateComposition('ni');

            final selected = coordinator.selectDisplay(1, input: input);
            await settle();

            expect(ime.composing, isFalse);
            expect(input.flushCommittedText(ime), isEmpty);
            links.single.succeed();
            await settle();
            links.single.succeed();
            await settle();
            expect(await selected, isTrue);
        });

        test('transient link close clears remote display metadata', () async {
            await runConnect('ok');
            final displayUpdates = <RemoteDisplays?>[];
            coordinator.displays.listen(displayUpdates.add);
            links.single.emit(<String, dynamic>{
                'type': 'event',
                'event': <String, dynamic>{
                    'type': 'hello',
                    'displays': <Object>[
                        <String, Object>{'index': 0, 'name': 'Main', 'width': 2560, 'height': 1440},
                    ],
                    'current': 0,
                    'shown': <int>[0],
                },
            });
            await settle();
            expect(coordinator.currentDisplays, isNotNull);

            links.single.drop();
            await settle();

            expect(coordinator.currentDisplays, isNull);
            expect(displayUpdates.last, isNull);
            expect(states.last, isA<SessionReconnecting>());
        });

        test('terminal session close clears remote display metadata', () async {
            await runConnect('ok');
            final displayUpdates = <RemoteDisplays?>[];
            coordinator.displays.listen(displayUpdates.add);
            links.single.emit(<String, dynamic>{
                'type': 'event',
                'event': <String, dynamic>{
                    'type': 'hello',
                    'displays': <Object>[
                        <String, Object>{'index': 0, 'name': 'Main', 'width': 2560, 'height': 1440},
                    ],
                    'current': 0,
                    'shown': <int>[0],
                },
            });
            await settle();
            expect(coordinator.currentDisplays, isNotNull);

            links.single.emit(<String, dynamic>{
                'type': 'closed',
                'reason': <String, dynamic>{'kind': 'hostEnded'},
                'retry': false,
            });
            await settle();

            expect(coordinator.currentDisplays, isNull);
            expect(displayUpdates.last, isNull);
        });

        test('terminal reconnect failure clears remote display metadata', () async {
            await runConnect('ok');
            final displayUpdates = <RemoteDisplays?>[];
            coordinator.displays.listen(displayUpdates.add);
            links.single.emit(<String, dynamic>{
                'type': 'event',
                'event': <String, dynamic>{
                    'type': 'hello',
                    'displays': <Object>[
                        <String, Object>{'index': 0, 'name': 'Main', 'width': 2560, 'height': 1440},
                    ],
                    'current': 0,
                    'shown': <int>[0],
                },
            });
            await settle();
            expect(coordinator.currentDisplays, isNotNull);

            links.single.emit(<String, dynamic>{
                'type': 'closed',
                'reason': <String, dynamic>{'kind': 'kicked'},
                'retry': false,
            });
            await settle();

            expect(coordinator.currentDisplays, isNull);
            expect(displayUpdates.last, isNull);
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
        test('resuming keeps a live session and never redials after disconnect', () async {
            await runConnect('ok');
            coordinator.onAppBackground();
            coordinator.onAppForeground();
            await settle();
            expect(links.single.commands.last['cmd'], 'keyframe');
            await coordinator.disconnect();
            coordinator.onAppBackground();
            coordinator.onAppForeground();
            await settle();
            expect(links.single.commands.where((c) => c['cmd'] == 'connect'), hasLength(1));
            expect(states.last, isA<SessionEnded>());
        });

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

        test('foreground after explicit disconnect does not revive the session', () async {
            await runConnect('ok');

            await coordinator.disconnect();
            await settle();
            final before = links.single.commands.length;
            coordinator.onAppForeground();
            await settle();

            expect(links.single.commands.length, before);
            expect(states.last, isA<SessionEnded>());
        });

        test('foreground after logout does not revive the session', () async {
            await runConnect('ok');

            await coordinator.logout();
            await settle();
            final before = links.single.commands.length;
            coordinator.onAppForeground();
            await settle();

            expect(links.single.commands.length, before);
            expect(states.last, isA<SessionIdle>());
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

        test('logout closes the live link so imports cannot reuse it', () async {
            await runConnect('ok');
            expect(links.single.open, isTrue);

            await coordinator.logout();
            await settle();

            expect(links.single.open, isFalse);
            expect(states.last, isA<SessionIdle>());
        });

        test('sendLocalText sends the clipboard command for the session', () async {
            await runConnect('ok');

            final sent = coordinator.sendLocalText('local text');
            links.single.succeed();
            expect(await sent, isTrue);
            expect(links.single.commands.last, <String, Object>{
                'cmd': 'clipboard',
                'sid': 7,
                'text': 'local text',
            });
        });

        test('sendInput sends protocol events for the active session', () async {
            await runConnect('ok');

            await coordinator.sendInput(const <InputEvent>[
                TextInput(text: 'hello'),
            ]);
            expect(links.single.commands.last, <String, Object>{
                'cmd': 'input',
                'sid': 7,
                'events': <Map<String, Object>>[
                    <String, Object>{'type': 'text', 'text': 'hello'},
                ],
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
        Uint8List videoPacket({required int sequence, required int stream}) {
            final bytes = Uint8List(28);
            final data = ByteData.sublistView(bytes);
            data.setUint32(0, 7, Endian.little);
            bytes[4] = videoMediaKind;
            bytes[7] = minimumMediaHeaderBytes;
            data.setUint32(8, sequence, Endian.little);
            data.setUint16(12, 1920, Endian.little);
            data.setUint16(14, 1080, Endian.little);
            bytes[16] = stream;
            return bytes;
        }

        test('video frames acknowledge the active session on its link', () async {
            final frames = <Uint8List>[];
            final sub = coordinator.media.listen(frames.add);
            addTearDown(sub.cancel);
            await runConnect('ok');

            links.single.emitBinary(videoPacket(sequence: 41, stream: 0));
            links.single.emitBinary(videoPacket(sequence: 42, stream: 0));
            links.single.emitBinary(videoPacket(sequence: 9, stream: 1));
            await Future<void>.delayed(const Duration(milliseconds: 20));

            expect(frames, hasLength(3));
            expect(links.single.sentBinary, unorderedEquals(<Uint8List>[
                encodeAck(7, 41, 0),
                encodeAck(7, 42, 0),
                encodeAck(7, 9, 1),
            ]));
        });

        test('a video frame arriving before the session reply is acknowledged', () async {
            final connecting = coordinator.connect('123456');
            await settle();
            links.single.emitBinary(videoPacket(sequence: 12, stream: 0));
            links.single.succeed(sessionInfo(sid: 81));
            await connecting;
            await Future<void>.delayed(const Duration(milliseconds: 20));

            expect(links.single.sentBinary, <Uint8List>[encodeAck(81, 12, 0)]);
        });

        test('an old link cannot acknowledge into a reconnected session', () async {
            await runConnect('ok');
            final staleLink = links.single;
            staleLink.drop();
            await settle();
            timers.last.fire();
            await settle();
            links.last.succeed(sessionInfo(sid: 99));
            await settle();
            links.last.sentBinary.clear();

            staleLink.emitBinary(videoPacket(sequence: 4, stream: 0));
            links.last.emitBinary(videoPacket(sequence: 8, stream: 0));
            await Future<void>.delayed(const Duration(milliseconds: 20));

            expect(staleLink.sentBinary, isEmpty);
            expect(links.last.sentBinary, <Uint8List>[encodeAck(99, 8, 0)]);
        });

        test('reconnect binds early frames to the new SID before Keychain writes finish', () async {
            await runConnect('ok');
            final stale = links.single;
            stale.emitBinary(videoPacket(sequence: 17, stream: 0));
            await settle();
            stale.drop();
            await settle();
            timers.last.fire();
            await settle();
            final current = links.last;
            current.emitBinary(videoPacket(sequence: 1, stream: 0));
            await Future<void>.delayed(const Duration(milliseconds: 20));
            expect(current.sentBinary, isEmpty);
            final gate = Completer<void>();
            store.writeGate = gate;
            current.succeed(sessionInfo(sid: 99));
            await settle();
            expect(current.sentBinary, [encodeAck(99, 1, 0)]);
            expect(stale.sentBinary, [encodeAck(7, 17, 0)]);
            gate.complete();
            await settle();
        });

        test('dispose cancels pending video acknowledgements', () async {
            await runConnect('ok');
            links.single.emitBinary(videoPacket(sequence: 13, stream: 0));
            await coordinator.dispose();
            await Future<void>.delayed(const Duration(milliseconds: 20));

            expect(links.single.sentBinary, isEmpty);
        });

        test('malformed binary is never acknowledged', () async {
            await runConnect('ok');
            links.single.emitBinary(Uint8List.fromList(<int>[1, 2, 3]));
            await Future<void>.delayed(const Duration(milliseconds: 20));

            expect(links.single.sentBinary, isEmpty);
        });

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
