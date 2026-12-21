import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/session/wss_transport.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

final class FakeSocket implements ConsoleSocket {
    FakeSocket() : _received = StreamController<dynamic>.broadcast();

    final StreamController<dynamic> _received;
    final List<Object> sent = <Object>[];
    Uri uri = Uri.parse('wss://placeholder');
    @override
    Stream<dynamic> get stream => _received.stream;
    bool closed = false;
    int closeCode = 0;

    @override
    Future<void> send(Object data) async {
        if (closed) {
            throw const SocketException('closed');
        }
        sent.add(data);
    }

    void receive(Object data) {
        if (!_received.isClosed) {
            _received.add(data);
        }
    }

    @override
    Future<void> close(int code) async {
        closed = true;
        closeCode = code;
        await _received.close();
    }
}

void main() {
    test('WSS uses bearer header and never a URL token', () async {
        Map<String, dynamic>? headers;
        Uri? connected;
        final socket = FakeSocket();
        final transport = await WssTransport.connect(
            Uri.parse('wss://controller.example/ws'),
            '0123456789abcdef',
            connector: (uri, suppliedHeaders, protocolPingInterval) async {
                connected = uri;
                headers = suppliedHeaders;
                return socket;
            },
        );
        expect(connected, Uri.parse('wss://controller.example/ws'));
        expect(headers?['Authorization'], 'Bearer 0123456789abcdef');
        expect(connected.toString(), isNot(contains('0123456789abcdef')));
        await transport.dispose();
    });

    test('plaintext non-loopback transport is rejected before connection', () async {
        var attempted = false;
        await expectLater(
            WssTransport.connect(Uri.parse('ws://controller.example/ws'), 'token',
                connector: (uri, headers, protocolPingInterval) async {
                    attempted = true;
                    return FakeSocket();
                }),
            throwsA(isA<TransportFailure>().having(
                (error) => error.category,
                'category',
                TransportFailureCategory.tls,
            )),
        );
        expect(attempted, isFalse);
    });

    test('connection with only control traffic stays alive past three ping intervals', () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final serverSubscription = server.listen((request) async {
            final socket = await WebSocketTransformer.upgrade(request);
            socket.pingInterval = const Duration(seconds: 15);
            socket.listen((_) {}, onDone: () {}, onError: (Object e) {});
        });
        final transport = await WssTransport.connect(
            Uri.parse('ws://127.0.0.1:${server.port}/ws'),
            'token',
            protocolPingInterval: const Duration(milliseconds: 100),
        );
        final events = <TransportEvent>[];
        final closed = Completer<TransportEvent>();
        final subscription = transport.events.listen((event) {
            if (event is TransportClosed && !closed.isCompleted) {
                closed.complete(event);
            }
            events.add(event);
        });
        await Future<void>.delayed(const Duration(milliseconds: 500));
        expect(transport.isClosed, isFalse,
            reason: 'transport closed with ${closed.isCompleted ? await closed.future : "no close event"}');
        expect(events.whereType<TransportClosed>(), isEmpty);
        await subscription.cancel();
        await transport.dispose();
        await serverSubscription.cancel();
        await server.close(force: true);
    });

    test('silent peer that never pongs closes via protocol ping timeout', () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        Socket? connection;
        final handshake = <int>[];
        var handshakeDone = false;
        final serverSubscription = server.listen((peer) {
            connection = peer;
            peer.listen((data) {
                if (handshakeDone) {
                    return;
                }
                handshake.addAll(data);
                final request = utf8.decode(handshake);
                if (!request.contains('\r\n\r\n')) {
                    return;
                }
                final key = RegExp(r'Sec-WebSocket-Key: (.*)', caseSensitive: false).firstMatch(request)!.group(1)!.trim();
                peer.add(utf8.encode(
                    'HTTP/1.1 101 Switching Protocols\r\n'
                    'Upgrade: websocket\r\n'
                    'Connection: Upgrade\r\n'
                    'Sec-WebSocket-Accept: ${WebSocketChannel.signKey(key)}\r\n'
                    '\r\n'));
                handshakeDone = true;
            });
        });
        final transport = await WssTransport.connect(
            Uri.parse('ws://127.0.0.1:${server.port}/ws'),
            'token',
            protocolPingInterval: const Duration(milliseconds: 100),
        );
        final closed = Completer<TransportClosed>();
        final subscription = transport.events.listen((event) {
            if (event is TransportClosed && !closed.isCompleted) {
                closed.complete(event);
            }
        });
        final closedEvent = await closed.future.timeout(const Duration(seconds: 3));
        expect(closedEvent.reason, TransportCloseReason.remote);
        expect(transport.isClosed, isTrue);
        await subscription.cancel();
        connection?.destroy();
        await serverSubscription.cancel();
        await server.close();
    });

    test('oversize incoming text closes with 1009', () async {
        final socket = FakeSocket();
        final transport = await WssTransport.connect(
            Uri.parse('wss://controller.example/ws'),
            'token',
            connector: (uri, headers, protocolPingInterval) async => socket,
        );
        final events = <TransportEvent>[];
        final subscription = transport.events.listen(events.add);
        socket.receive(' ' * (4 * 1024 * 1024 + 1));
        await Future<void>.delayed(Duration.zero);
        expect(transport.isClosed, isTrue);
        expect(socket.closeCode, 1009);
        expect(events.last, isA<TransportClosed>());
        await subscription.cancel();
        await transport.dispose();
    });

    test('routes binary as immutable received messages and preserves text order', () async {
        final socket = FakeSocket();
        final transport = await WssTransport.connect(
            Uri.parse('wss://controller.example/ws'),
            'token',
            connector: (uri, headers, protocolPingInterval) async => socket,
        );
        final events = <TransportEvent>[];
        final subscription = transport.events.listen(events.add);
        socket.receive('{"type":"server","state":"connecting"}');
        socket.receive(Uint8List.fromList(<int>[7, 0, 0, 0, 1, 2, 3]));
        socket.receive('{"type":"hostOnline","code":123456}');
        await Future<void>.delayed(Duration.zero);
        expect(events[0], isA<ConsoleText>());
        expect(events[1], isA<ConsoleBinary>());
        expect((events[1] as ConsoleBinary).bytes, <int>[7, 0, 0, 0, 1, 2, 3]);
        expect(events[2], isA<ConsoleText>());
        await subscription.cancel();
        await transport.dispose();
    });

    test('bounded outbox closes instead of retaining unlimited queued writes', () async {
        final socket = FakeSocket();
        final transport = await WssTransport.connect(
            Uri.parse('wss://controller.example/ws'),
            'token',
            connector: (uri, headers, protocolPingInterval) async => socket,
            blockWriter: true,
        );
        expect(WssTransport.maximumOutboxMessages, 1024);
        expect(WssTransport.maximumOutboxBytes, 32 * 1024 * 1024);
        for (var index = 0; index < 1024; index++) {
            transport.sendBinary(Uint8List(1));
        }
        expect(transport.isClosed, isFalse);
        expect(
            () => transport.sendBinary(Uint8List(1)),
            throwsA(isA<TransportClosed>()),
        );
        await Future<void>.delayed(Duration.zero);
        expect(transport.isClosed, isTrue);
        expect(socket.closeCode, 1009);
    });

    test('outbox byte ceiling closes on a single oversized queued payload', () async {
        final socket = FakeSocket();
        final transport = await WssTransport.connect(
            Uri.parse('wss://controller.example/ws'),
            'token',
            connector: (uri, headers, protocolPingInterval) async => socket,
            blockWriter: true,
        );
        expect(
            () => transport.sendBinary(Uint8List(32 * 1024 * 1024 + 1)),
            throwsA(isA<TransportClosed>()),
        );
        await Future<void>.delayed(Duration.zero);
        expect(transport.isClosed, isTrue);
        expect(socket.closeCode, 1009);
        await transport.dispose();
    });

    test('close is idempotent and sends after close fail explicitly', () async {
        final socket = FakeSocket();
        final transport = await WssTransport.connect(
            Uri.parse('wss://controller.example/ws'),
            'token',
            connector: (uri, headers, protocolPingInterval) async => socket,
        );
        await transport.dispose();
        await transport.dispose();
        expect(() => transport.sendText('{"cmd":"ping"}'), throwsA(isA<TransportClosed>()));
        expect(() => transport.sendBinary(Uint8List(1)), throwsA(isA<TransportClosed>()));
        expect(socket.closeCode, 1000);
    });
}
