import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:fusion_desk/src/platform/secure_store.dart';
import 'package:fusion_desk/src/session/console_client.dart';
import 'package:fusion_desk/src/session/session_coordinator.dart';

final class FakeStore implements SecureStore {
    final values = <String, String>{};
    Future<void>? readBarrier;

    @override
    Future<String?> read(String key) async {
        final value = values[key];
        if (readBarrier != null) await readBarrier;
        return value;
    }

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
