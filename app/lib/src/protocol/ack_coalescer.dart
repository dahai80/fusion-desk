import 'dart:async';

import 'package:flutter/foundation.dart';

final class AckCoalescer {
  AckCoalescer(this._send);

  static const Duration flushAfter = Duration(milliseconds: 8);

  final void Function(Uint8List bytes) _send;
  final Stopwatch _clock = Stopwatch()..start();
  final Map<int, int> _lastSentUs = <int, int>{};
  final Map<int, int> _latest = <int, int>{};
  final Map<int, Timer> _timers = <int, Timer>{};
  int? _sessionId;
  bool _disposed = false;

  void receive({required int sequence, required int stream}) {
    if (_disposed || _sessionId == null) {
      if (!_disposed) {
        _latest[stream] = sequence;
      }
      return;
    }
    _latest[stream] = sequence;
    _schedule(stream);
  }

  // Match the web receiver: deliver isolated frames immediately and
  // coalesce only bursts. A busy UI isolate must not defer every ACK.
  void _schedule(int stream) {
    final last = _lastSentUs[stream];
    final elapsed = last == null ? flushAfter.inMicroseconds : _clock.elapsedMicroseconds - last;
    final wait = flushAfter.inMicroseconds - elapsed;
    if (wait <= 0) {
      _timers.remove(stream)?.cancel();
      _flushStream(stream);
    } else {
      _timers[stream] ??= Timer(Duration(microseconds: wait), () {
        _timers.remove(stream);
        _flushStream(stream);
      });
    }
  }

  void setSessionId(int sessionId) {
    if (_disposed) {
      return;
    }
    if (_sessionId != null && _sessionId != sessionId) {
      reset();
      debugPrint('ack: session changed, buffered sequences discarded');
    }
    _sessionId = sessionId;
    for (final stream in _latest.keys.toList(growable: false)) {
      _schedule(stream);
    }
  }

  void dispose() {
    _disposed = true;
    reset();
  }

  void reset() {
    _sessionId = null;
    _lastSentUs.clear();
    _latest.clear();
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
  }

  void _flushStream(int stream) {
    final sequence = _latest.remove(stream);
    final sessionId = _sessionId;
    if (_disposed || sequence == null || sessionId == null) {
      return;
    }
    _lastSentUs[stream] = _clock.elapsedMicroseconds;
    _send(encodeAck(sessionId, sequence, stream));
  }
}

Uint8List encodeAck(int sid, int sequence, int stream) {
  RangeError.checkValueInInterval(sid, 0, 0xffffffff, 'sid');
  RangeError.checkValueInInterval(sequence, 0, 0xffffffff, 'sequence');
  RangeError.checkValueInInterval(stream, 0, 0xff, 'stream');
  final bytes = Uint8List(10);
  final data = ByteData.sublistView(bytes);
  data.setUint8(0, 1);
  data.setUint32(1, sid, Endian.little);
  data.setUint32(5, sequence, Endian.little);
  data.setUint8(9, stream);
  return bytes;
}
