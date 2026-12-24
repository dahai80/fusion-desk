import 'dart:async';
import 'dart:convert';
import 'dart:io' show WebSocket, CompressionOptions;
import 'dart:math' show Random;
import 'dart:typed_data';

import 'package:web_socket_channel/io.dart';

typedef ConsoleSocketConnector = Future<ConsoleSocket> Function(
    Uri uri,
    Map<String, dynamic> headers,
    Duration protocolPingInterval,
);

abstract interface class ConsoleSocket {
    Stream<dynamic> get stream;

    Future<void> send(Object data);

    Future<void> close(int code);
}

final class IoConsoleSocket implements ConsoleSocket {
    IoConsoleSocket(this._channel);

    final IOWebSocketChannel _channel;

    @override
    Stream<dynamic> get stream => _channel.stream;

    @override
    Future<void> send(Object data) async => _channel.sink.add(data);

    @override
    Future<void> close(int code) => _channel.sink.close(code);
}

/// A negotiated pair is one logical console. All client messages, including
/// real video acknowledgements, go through the control socket. The second
/// TLS socket receives compressed video only. Failure of either closes both.
final class _SplitSocket implements ConsoleSocket {
    _SplitSocket(this._control, this._video) {
        _subscriptions = [
            _control.listen((dynamic value) {
                if (!_closing && !_incoming.isClosed) _incoming.add(value);
            }, onError: _failed, onDone: _ended),
            _video.listen((dynamic value) {
                if (_closing || _incoming.isClosed) return;
                if (value is! Uint8List || value.length < 28 || value[4] != 1) {
                    _failed(const TransportFailure(TransportFailureCategory.protocol));
                    return;
                }
                _incoming.add(value);
            }, onError: _failed, onDone: _ended),
        ];
    }

    final WebSocket _control;
    final WebSocket _video;
    final _incoming = StreamController<dynamic>(sync: true);
    late final List<StreamSubscription<dynamic>> _subscriptions;
    bool _closing = false;

    static Future<ConsoleSocket> open(
        Uri uri, Map<String, dynamic> headers, Duration ping,
    ) async {
        final random = Random.secure();
        final pair = List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
        Future<WebSocket> lane(String protocol) async {
            final connecting = WebSocket.connect(
                uri.toString(),
                headers: {...headers, 'X-Fusion-Pair': pair},
                protocols: [protocol],
                compression: CompressionOptions.compressionOff,
            );
            final socket = await connecting.timeout(const Duration(seconds: 14), onTimeout: () {
                unawaited(connecting.then<void>(_discard, onError: (_) {}));
                throw const TransportFailure(TransportFailureCategory.network);
            });
            if (socket.protocol != protocol) {
                _discard(socket);
                throw const TransportFailure(TransportFailureCategory.protocol);
            }
            socket.pingInterval = ping;
            return socket;
        }
        final sockets = await Future.wait(
            [lane('fusion.control.v1'), lane('fusion.video.v1')],
            eagerError: true,
            cleanUp: _discard,
        );
        return _SplitSocket(sockets[0], sockets[1]);
    }

    static void _discard(WebSocket socket) {
        unawaited(socket.close(1000).then<void>((_) {}, onError: (_) {}));
    }

    @override
    Stream<dynamic> get stream => _incoming.stream;

    @override
    Future<void> send(Object data) async => _control.add(data);

    void _failed(Object error) {
        if (!_closing && !_incoming.isClosed) {
            _incoming.addError(const TransportClosed(TransportCloseReason.failure));
        }
    }

    void _ended() {
        if (!_closing && !_incoming.isClosed) unawaited(_incoming.close());
    }

    @override
    Future<void> close(int code) async {
        if (_closing) return;
        _closing = true;
        for (final s in _subscriptions) {
            unawaited(s.cancel());
        }
        _discard(_control);
        _discard(_video);
        if (!_incoming.isClosed) unawaited(_incoming.close());
    }
}

sealed class TransportEvent {
    const TransportEvent();
}

final class ConsoleText extends TransportEvent {
    const ConsoleText(this.text);

    final String text;
}

final class ConsoleBinary extends TransportEvent {
    ConsoleBinary(List<int> bytes) : bytes = Uint8List.fromList(bytes);

    // dart:io owns a fresh buffer per complete WebSocket message. Retain a
    // read-only view across the synchronous transport and media listeners.
    ConsoleBinary._owned(Uint8List message) : bytes = message.asUnmodifiableView();

    final Uint8List bytes;
}

final class TransportClosed extends TransportEvent implements Exception {
    const TransportClosed([this.reason = TransportCloseReason.remote]);

    final TransportCloseReason reason;

    @override
    String toString() => 'Console transport closed: ${reason.name}';
}

enum TransportCloseReason { remote, disposed, oversized, overflow, failure }

enum TransportFailureCategory { tls, network, protocol }

final class TransportFailure implements Exception {
    const TransportFailure(this.category);

    final TransportFailureCategory category;

    @override
    String toString() => 'Console transport failed: ${category.name}';
}

final class WssTransport {
    WssTransport._(
        this._socket, {
        bool blockWriter = false,
    }) {
        _blockWriter = blockWriter;
        _subscription = _socket.stream.listen(
            _receive,
            onError: (_) => _close(TransportCloseReason.failure),
            onDone: () => _close(TransportCloseReason.remote),
            cancelOnError: false,
        );
    }

    static const pingInterval = Duration(seconds: 15);
    static const maximumIncomingTextBytes = 4 * 1024 * 1024;
    static const maximumOutboxMessages = 1024;
    static const maximumOutboxBytes = 32 * 1024 * 1024;

    final ConsoleSocket _socket;
    final StreamController<TransportEvent> _events = StreamController<TransportEvent>.broadcast(sync: true);
    final List<({Object data, int bytes})> _outbox = <({Object data, int bytes})>[];
    late final StreamSubscription<dynamic> _subscription;
    late final bool _blockWriter;
    int _outboxBytes = 0;
    bool _writing = false;
    bool _closed = false;

    Stream<TransportEvent> get events => _events.stream;
    bool get isClosed => _closed;
    bool get hasVideoLane => _socket is _SplitSocket;

    static Future<WssTransport> connect(
        Uri uri,
        String bearerToken, {
        ConsoleSocketConnector? connector,
        bool splitVideo = false,
        bool blockWriter = false,
        Duration protocolPingInterval = pingInterval,
    }) async {
        final loopback = uri.host == 'localhost' || uri.host == '127.0.0.1' || uri.host == '::1';
        if (uri.scheme != 'wss' && !(loopback && uri.scheme == 'ws')) {
            throw const TransportFailure(TransportFailureCategory.tls);
        }
        final headers = <String, dynamic>{'Authorization': 'Bearer $bearerToken'};
        try {
            final open = connector ?? (splitVideo ? _SplitSocket.open : _connectIo);
            final socket = await open(uri, headers, protocolPingInterval).timeout(
                const Duration(seconds: 15),
            );
            return WssTransport._(socket, blockWriter: blockWriter);
        } on TransportFailure {
            rethrow;
        } on Object {
            throw const TransportFailure(TransportFailureCategory.network);
        }
    }

    static Future<ConsoleSocket> _connectIo(
        Uri uri,
        Map<String, dynamic> headers,
        Duration protocolPingInterval,
    ) async {
        final channel = IOWebSocketChannel.connect(
            uri,
            headers: headers,
            pingInterval: protocolPingInterval,
            connectTimeout: const Duration(seconds: 15),
        );
        await channel.ready;
        return IoConsoleSocket(channel);
    }

    void sendText(String text) {
        _enqueue(text, utf8.encode(text).length);
    }

    void sendBinary(Uint8List bytes) {
        _enqueue(bytes, bytes.length);
    }

    void _enqueue(Object data, int bytes) {
        if (_closed) {
            throw const TransportClosed(TransportCloseReason.disposed);
        }
        if (_outbox.length >= maximumOutboxMessages || _outboxBytes + bytes > maximumOutboxBytes) {
            _close(TransportCloseReason.overflow, closeCode: 1009);
            throw const TransportClosed(TransportCloseReason.overflow);
        }
        _outbox.add((data: data, bytes: bytes));
        _outboxBytes += bytes;
        if (!_blockWriter && !_writing) {
            unawaited(_write());
        }
    }

    Future<void> _write() async {
        if (_writing) {
            return;
        }
        _writing = true;
        try {
            while (_outbox.isNotEmpty && !_closed) {
                final message = _outbox.removeAt(0);
                _outboxBytes -= message.bytes;
                try {
                    await _socket.send(message.data);
                } on Object {
                    await _close(TransportCloseReason.failure);
                }
            }
        } finally {
            _writing = false;
        }
    }

    void _receive(dynamic data) {
        if (_closed) {
            return;
        }
        if (data is String) {
            if (utf8.encode(data).length > maximumIncomingTextBytes) {
                _close(TransportCloseReason.oversized, closeCode: 1009);
                return;
            }
            _events.add(ConsoleText(data));
        } else if (data is Uint8List && (_socket is IoConsoleSocket || _socket is _SplitSocket)) {
            _events.add(ConsoleBinary._owned(data));
        } else if (data is List<int>) {
            _events.add(ConsoleBinary(data));
        } else {
            _close(TransportCloseReason.failure);
        }
    }

    Future<void> dispose() => _close(TransportCloseReason.disposed);

    Future<void> _close(TransportCloseReason reason, {int closeCode = 1000}) async {
        if (_closed) {
            return;
        }
        _closed = true;
        _outbox.clear();
        _outboxBytes = 0;
        await _subscription.cancel();
        if (reason != TransportCloseReason.disposed) {
            _events.add(TransportClosed(reason));
        }
        await _socket.close(closeCode);
        await _events.close();
    }
}
