import 'dart:math' as math;

import 'session_models.dart';

/// Limits the encoder before video can fill a long-latency WebSocket.
/// The user's preset is always the ceiling, even for custom low settings.
final class LinkQuality {
  static const _limits = [
    (short: 720, fps: 24, kbps: 1200),
    (short: 540, fps: 15, kbps: 600),
    (short: 360, fps: 8, kbps: 260),
  ];
  int _level = 0;
  int _healthy = 0;

  int? _lastCapture;
  int? _lastArrival;
  int _peakDelayUs = 0;
  int _queueUs = 0;

  // Compare intervals, never absolute clocks. A stationary desktop that
  // captures every two seconds is healthy if delivery keeps the same cadence.
  void videoTiming({required int captureUs, required int arrivalUs}) {
    if (captureUs <= 0) return;
    final previous = _lastCapture;
    final received = _lastArrival;
    _lastCapture = captureUs;
    _lastArrival = arrivalUs;
    if (previous == null || received == null) return;
    final captureGap = captureUs - previous;
    if (captureGap <= 0 || captureGap > 3000000) {
      _queueUs = 0;
      return;
    }
    _queueUs = math.max(0, _queueUs + arrivalUs - received - captureGap);
    _peakDelayUs = math.max(_peakDelayUs, _queueUs);
  }

  int get peakDelayMs => _peakDelayUs ~/ 1000;

  void resetTiming() {
    _lastCapture = null;
    _lastArrival = null;
    _peakDelayUs = 0;
    _queueUs = 0;
    _healthy = 0;
  }

  void decoderBacklog() {
    _level = math.min(_limits.length, _level + 1);
    _healthy = 0;
  }

  QualitySettings target(QualitySettings preference) {
    if (!preference.adaptive || _level == 0) return preference;
    final cap = _limits[_level - 1];
    return preference.copyWith(
      maxShort: preference.maxShort == 0 ? cap.short : math.min(cap.short, preference.maxShort),
      fps: math.min(cap.fps, preference.fps),
      bitrateKbps: math.min(cap.kbps, preference.bitrateKbps),
    );
  }

  void reset() {
    _level = 0;
    resetTiming();
  }

  // An HTTPS upgrade takes several trips. Use it only to pick a conservative
  // initial size, never as a reported RTT or as proof of a particular route.
  void opened(Duration elapsed) {
    final ms = elapsed.inMilliseconds;
    final level = switch (ms) {
      >= 1200 => 3,
      >= 600 => 2,
      >= 260 => 1,
      _ => 0,
    };
    _level = math.max(_level, level);
    _healthy = 0;
  }

  void stalled() {
    _level = _limits.length;
    _healthy = 0;
  }

  /// Fall quickly, but require four consecutive good probes with video
  /// progress and a margin below the downgrade threshold to step back up.
  void sample(Duration rtt, {required bool receivedVideo}) {
    final ms = rtt.inMilliseconds;
    // Rebase each probe window. A route delay change should not suppress
    // recovery forever once delivery has caught up.
    final delay = peakDelayMs;
    _queueUs = _peakDelayUs = 0;
    final requiredLevel = math.max(
      switch (delay) {
        >= 650 => 3,
        >= 300 => 2,
        >= 150 => 1,
        _ => 0,
      },
      switch (ms) {
        >= 1100 => 3,
        >= 400 => 2,
        >= 180 => 1,
        _ => 0,
      },
    );
    if (requiredLevel > _level) {
      _level = requiredLevel;
      _healthy = 0;
      return;
    }
    final recoverBelow = const [0, 130, 300, 800][_level];
    if (!receivedVideo || delay >= 90 || ms >= recoverBelow) {
      _healthy = 0;
    } else if (++_healthy >= 4) {
      _level--;
      _healthy = 0;
    }
  }
}
