import 'dart:async';

import 'package:flutter/foundation.dart';

final class AckCoalescer {
  AckCoalescer(this._send);

  static const Duration flushAfter = Duration(milliseconds: 8);

  final void Function(Uint8List bytes) _send;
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
    if (_timers.containsKey(stream)) {
      return;
    }
    _timers[stream] = Timer(flushAfter, () {
      _timers.remove(stream);
      _flushStream(stream);
    });
  }

  void setSessionId(int sessionId) {
    if (_disposed) {
      return;
    }
    if (_sessionId != null && _sessionId != sessionId) {
      for (final timer in _timers.values) {
        timer.cancel();
      }
      _timers.clear();
      _latest.clear();
      debugPrint('ack: session changed, buffered sequences discarded');
    }
    _sessionId = sessionId;
    for (final stream in _latest.keys.toList(growable: false)) {
      _timers[stream]?.cancel();
      _timers[stream] = Timer(flushAfter, () {
        _timers.remove(stream);
        _flushStream(stream);
      });
    }
  }

  void dispose() {
    _disposed = true;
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
