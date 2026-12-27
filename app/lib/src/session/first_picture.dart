import 'dart:async';

import 'package:flutter/foundation.dart';

enum PictureState { waiting, ready, noPackets, noOutput }

/// Control handshakes, packet delivery and decoder admission can all succeed
/// without Flutter ever reading a pixel buffer. Only the current view counts.
final class FirstPicture {
  FirstPicture({required this.enabled});

  final bool enabled;
  final state = ValueNotifier(PictureState.ready);
  int _ticket = 0;
  bool _armed = false;
  bool _sawPacket = false;
  bool _retried = false;
  Timer? _deadline;

  int get ticket => _armed ? _ticket : 0;
  bool get sawPacket => _sawPacket;
  bool get ready => state.value == PictureState.ready;

  void begin({bool resetRetry = false}) {
    if (!enabled) return;
    stop();
    _armed = true;
    _ticket++;
    if (resetRetry) _retried = false;
    _sawPacket = false;
    state.value = PictureState.waiting;
  }

  void packet() {
    if (_armed) _sawPacket = true;
  }

  bool presented(int value) {
    if (!_armed || value != _ticket || ready) return false;
    _deadline?.cancel();
    _retried = false;
    state.value = PictureState.ready;
    return true;
  }

  /// Start counting only once the handshake succeeds. The separate video
  /// socket may already have supplied a valid picture before that happens.
  void watch({required VoidCallback request, required VoidCallback reconnect}) {
    if (!_armed || ready) return;
    _deadline?.cancel();
    final expected = _ticket;
    var attempts = 0;
    void check() {
      if (expected != ticket || ready) return;
      if (attempts++ < 2) {
        _deadline = Timer(const Duration(seconds: 4), check);
        request();
        return;
      }
      if (!_retried) {
        _retried = true;
        reconnect();
      } else {
        // Keep listening: a Mac that just woke can still produce a late frame.
        state.value = _sawPacket ? PictureState.noOutput : PictureState.noPackets;
      }
    }

    _deadline = Timer(const Duration(seconds: 2), check);
  }

  void stop() {
    _deadline?.cancel();
    _armed = false;
  }

  void dispose() {
    stop();
    state.dispose();
  }
}
