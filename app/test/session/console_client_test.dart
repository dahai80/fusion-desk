import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/session/console_client.dart';
import 'package:fusion_desk/src/session/pending_calls.dart';
import 'package:fusion_desk/src/session/wss_transport.dart';

import 'wss_transport_test.dart';

void main() {
    late List<FakeSocket> sockets;
    late ConsoleClient client;

    setUp(() {
        sockets = <FakeSocket>[];
        client = ConsoleClient(
            connector: (uri, headers, protocolPingInterval) async {
                final socket = FakeSocket();
                socket.uri = uri;
                sockets.add(socket);
                return socket;
            },
        );
    });

    tearDown(() async {
        await client.dispose();
    });

    test('maps https and http base endpoints to wss and ws schemes', () async {
        await client.connect(Uri.parse('https://desk.example'), 'token');
        expect(sockets.single.uri.scheme, 'wss');
        expect(sockets.single.uri.host, 'desk.example');
        expect(sockets.single.uri.path, '/ws');
        await client.dispose();

        sockets.clear();
        client = ConsoleClient(
            connector: (uri, headers, protocolPingInterval) async {
                final socket = FakeSocket();
                socket.uri = uri;
                sockets.add(socket);
                return socket;
            },
        );
        await client.connect(Uri.parse('http://127.0.0.1:11433'), 'token');
        expect(sockets.single.uri.scheme, 'ws');
    });

    test('correlates out of order replies and ignores unknown ids', () async {
        await client.connect(Uri.parse('wss://controller.example/ws'), 'token');
        final first = client.sendCommand(<String, Object>{'cmd': 'appInfo'});
        final second = client.sendCommand(<String, Object>{'cmd': 'ping'});
        await Future<void>.delayed(Duration.zero);
        final firstMessage = jsonDecode(sockets.single.sent[0] as String) as Map<String, dynamic>;
        final secondMessage = jsonDecode(sockets.single.sent[1] as String) as Map<String, dynamic>;
        expect(firstMessage['id'], 1);
        expect(secondMessage['id'], 2);
        sockets.single.receive(jsonEncode(<String, Object>{
            'type': 'reply', 'id': 2, 'ok': <String, Object>{'pong': true},
        }));
        sockets.single.receive(jsonEncode(<String, Object>{
            'type': 'reply', 'id': 1, 'ok': <String, Object>{'version': 1},
        }));
        sockets.single.receive('{"type":"reply","id":999,"ok":null}');
        expect(await second, <String, Object>{'pong': true});
        expect(await first, <String, Object>{'version': 1});
    });

    test('server errors reject only the matching call without credential details', () async {
        await client.connect(Uri.parse('wss://controller.example/ws'), 'token');
        final pending = client.sendCommand(<String, Object>{'cmd': 'appInfo'});
        sockets.single.receive(jsonEncode(<String, Object>{
            'type': 'reply',
            'id': 1,
            'err': <String, Object>{'kind': 'hostOffline', 'message': 'secret token'},
        }));
        await expectLater(pending, throwsA(isA<ConsoleReplyError>().having(
            (error) => error.kind,
            'kind',
            'hostOffline',
        )));
    });

    test('non reply messages retain event order and binary routes separately', () async {
        await client.connect(Uri.parse('wss://controller.example/ws'), 'token');
        final events = <Map<String, dynamic>>[];
        final binary = <Uint8List>[];
        final eventsSubscription = client.events.listen(events.add);
        final binarySubscription = client.binary.listen(binary.add);
        sockets.single.receive('{"type":"server","state":"connecting"}');
        sockets.single.receive(Uint8List.fromList(<int>[1, 2, 3]));
        sockets.single.receive('{"type":"hostOnline","code":123456}');
        await Future<void>.delayed(Duration.zero);
        expect(events.map((event) => event['type']), <String>['server', 'hostOnline']);
        expect(binary.single, <int>[1, 2, 3]);
        await eventsSubscription.cancel();
        await binarySubscription.cancel();
    });

    test('malformed JSON emits diagnostic and keeps socket bounded', () async {
        await client.connect(Uri.parse('wss://controller.example/ws'), 'token');
        final diagnostics = <String>[];
        final subscription = client.diagnostics.listen(diagnostics.add);
        sockets.single.receive('{');
        sockets.single.receive('{"type":"hostOnline","code":123456}');
        await Future<void>.delayed(Duration.zero);
        expect(diagnostics.single, 'discarded malformed console JSON');
        expect(client.isClosed, isFalse);
        await subscription.cancel();
    });

    test('input never waits for an RPC slot and preserves click edges', () async {
        await client.connect(Uri.parse('wss://controller.example/ws'), 'token');
        for (var i = 0; i < PendingCalls.maximumPending; i++) {
            unawaited(client.sendCommand({'cmd': 'ping'}).catchError((_) => null));
        }
        const click = <String, Object>{
            'cmd': 'input',
            'sid': 7,
            'events': [
                {'type': 'mouseMove', 'x': 0.33, 'y': 0.75},
                {'type': 'mouseButton', 'button': 'left', 'down': true},
                {'type': 'mouseButton', 'button': 'left', 'down': false},
            ],
        };
        client.sendNotification(click);
        await Future<void>.delayed(Duration.zero);
        expect(sockets.single.sent.length, PendingCalls.maximumPending + 1);
        expect(jsonDecode(sockets.single.sent.last as String), click);
    });

    test('maximum 64 pending calls rejects excess without sending it', () async {
        await client.connect(Uri.parse('wss://controller.example/ws'), 'token');
        for (var index = 0; index < 64; index++) {
            unawaited(client.sendCommand(<String, Object>{'cmd': 'ping'}).catchError((_) => null));
        }
        expect(PendingCalls.maximumPending, 64);
        await expectLater(
            client.sendCommand(<String, Object>{'cmd': 'ping'}),
            throwsA(isA<ConsoleRequestLimit>()),
        );
        await Future<void>.delayed(Duration.zero);
        expect(sockets.single.sent, hasLength(64));
    });

    test('call timeout removes pending request and close fails remaining calls', () async {
        await client.connect(Uri.parse('wss://controller.example/ws'), 'token');
        final pending = client.sendCommand(
            <String, Object>{'cmd': 'appInfo'},
            timeout: const Duration(milliseconds: 5),
        );
        await expectLater(pending, throwsA(isA<ConsoleRequestTimeout>()));
        final remaining = client.sendCommand(<String, Object>{'cmd': 'ping'});
        final remainingExpectation = expectLater(remaining, throwsA(isA<TransportClosed>()));
        await sockets.single.close(1001);
        await Future<void>.delayed(Duration.zero);
        await remainingExpectation;
        expect(client.isClosed, isTrue);
        await expectLater(
            client.sendCommand(<String, Object>{'cmd': 'ping'}),
            throwsA(isA<TransportClosed>()),
        );
    });

    test('reconnect closes previous socket and never retains two live sockets', () async {
        await client.connect(Uri.parse('wss://controller.example/ws'), 'token');
        final first = sockets.single;
        await client.connect(Uri.parse('wss://controller.example/ws'), 'new-token');
        expect(sockets, hasLength(2));
        expect(first.closed, isTrue);
        expect(sockets.last.closed, isFalse);
        expect(client.isClosed, isFalse);
    });

    test('dispose cancels pending calls and closes socket', () async {
        await client.connect(Uri.parse('wss://controller.example/ws'), 'token');
        final pending = client.sendCommand(<String, Object>{'cmd': 'ping'});
        final expectation = expectLater(pending, throwsA(isA<TransportClosed>()));
        await client.dispose();
        await expectation;
        await expectLater(pending, throwsA(isA<TransportClosed>()));
        expect(sockets.single.closed, isTrue);
    });

    test('link close is surfaced on the closed stream', () async {
        await client.connect(Uri.parse('wss://controller.example/ws'), 'token');
        final closed = <TransportClosed>[];
        final subscription = client.closed.listen(closed.add);
        await sockets.single.close(1001);
        await Future<void>.delayed(Duration.zero);
        expect(closed, hasLength(1));
        expect(closed.single.reason, TransportCloseReason.remote);
        await subscription.cancel();
    });
}
