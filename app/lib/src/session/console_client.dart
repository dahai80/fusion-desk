import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'pending_calls.dart';
import 'wss_transport.dart';

final class ConsoleClient {
    // Named parameters cannot be private, so the lint suggestion is not legal Dart.
    // ignore: prefer_initializing_formals
    ConsoleClient({ConsoleSocketConnector? connector}) : _connector = connector;

    final ConsoleSocketConnector? _connector;
    final PendingCalls _pending = PendingCalls();
    final StreamController<Map<String, dynamic>> _events =
        StreamController<Map<String, dynamic>>.broadcast(sync: true);
    final StreamController<Uint8List> _binary = StreamController<Uint8List>.broadcast(sync: true);
    final StreamController<String> _diagnostics = StreamController<String>.broadcast(sync: true);
    final StreamController<TransportClosed> _closes =
        StreamController<TransportClosed>.broadcast(sync: true);
    WssTransport? _transport;
    StreamSubscription<TransportEvent>? _subscription;
    bool _closed = false;

    Stream<Map<String, dynamic>> get events => _events.stream;
    Stream<Uint8List> get binary => _binary.stream;
    Stream<String> get diagnostics => _diagnostics.stream;
    Stream<TransportClosed> get closed => _closes.stream;
    bool get isClosed => _closed;

    bool get hasVideoLane => _transport?.hasVideoLane ?? false;

    // These controllers can keep input and acknowledgements flowing while
    // a large keyframe is still in flight on the separate video socket.
    static bool supportsVideoLane(String os) => os == 'ios' || os == 'ohos' || os == 'android';

    Future<void> connect(Uri endpoint, String bearerToken, {bool splitVideo = false}) async {
        final previous = _transport;
        _transport = null;
        await _subscription?.cancel();
        _pending.failAll(const TransportClosed(TransportCloseReason.disposed));
        await previous?.dispose();
        // Callers pass the HTTPS gateway base URL used for authentication;
        // the console socket upgrades the same host to its secure scheme.
        final base = endpoint.replace(
            scheme: endpoint.scheme == 'http' ? 'ws' : 'wss',
        );
        final transport = await WssTransport.connect(
            base.resolve('/ws'),
            bearerToken,
            connector: _connector,
            splitVideo: splitVideo,
        );
        _transport = transport;
        _closed = false;
        _subscription = transport.events.listen(_receive);
    }

    Future<Object?> sendCommand(
        Map<String, Object> command, {
        Duration timeout = const Duration(seconds: 15),
    }) async {
        final transport = _requireOpen();
        final call = _pending.add(timeout: timeout);
        try {
            transport.sendText(jsonEncode(<String, Object>{'id': call.id, ...command}));
        } on Object catch (error) {
            // A synchronous encoding/enqueue error must not leave a second,
            // unobserved error when the pending request later times out.
            _pending.completeError(call.id, error);
        }
        return call.result;
    }

    /// Ordered, one-way console messages have no reply ID. Pointer traffic
    /// must never fill the request table or wait behind a pending RPC.
    void sendNotification(Map<String, Object> message) {
        assert(!message.containsKey('id'));
        _requireOpen().sendText(jsonEncode(message));
    }

    void sendBinary(Uint8List bytes) {
        _requireOpen().sendBinary(bytes);
    }

    void _receive(TransportEvent event) {
        switch (event) {
            case ConsoleText():
                _receiveText(event.text);
            case ConsoleBinary():
                _binary.add(event.bytes);
            case TransportClosed():
                _closed = true;
                _pending.failAll(event);
                _closes.add(event);
        }
    }

    void _receiveText(String text) {
        final Object? decoded;
        try {
            decoded = jsonDecode(text);
        } on FormatException {
            _diagnostics.add('discarded malformed console JSON');
            return;
        }
        if (decoded is! Map<String, dynamic>) {
            _diagnostics.add('discarded malformed console JSON');
            return;
        }
        if (decoded['type'] != 'reply') {
            _events.add(decoded);
            return;
        }
        final id = decoded['id'];
        if (id is! int) {
            _diagnostics.add('discarded console reply without numeric id');
            return;
        }
        if (decoded.containsKey('err')) {
            final error = decoded['err'];
            final kind = error is Map<String, dynamic> ? error['kind'] : null;
            _pending.completeError(id, ConsoleReplyError(kind is String ? kind : 'unknown'));
        } else {
            _pending.complete(id, decoded['ok']);
        }
    }

    WssTransport _requireOpen() {
        final transport = _transport;
        if (_closed || transport == null || transport.isClosed) {
            throw const TransportClosed(TransportCloseReason.disposed);
        }
        return transport;
    }

    Future<void> dispose() async {
        _closed = true;
        _pending.failAll(const TransportClosed(TransportCloseReason.disposed));
        await _subscription?.cancel();
        _subscription = null;
        await _transport?.dispose();
        _transport = null;
        await _closes.close();
    }
}

final class ConsoleReplyError implements Exception {
    const ConsoleReplyError(this.kind);

    final String kind;

    @override
    String toString() => 'Console request rejected: $kind';
}
