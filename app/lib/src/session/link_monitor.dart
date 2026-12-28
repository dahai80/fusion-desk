import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint;

import 'console_client.dart';
import 'pending_calls.dart';

/// Per-controller measurements. Only fixed labels, counts and durations enter
/// the small, in-memory log. Wire data, coordinates and errors never do.
final class LinkMonitor {
  LinkMonitor(this._emit);

  final void Function(String) _emit;
  final timing = DeliveryTiming();
  final _recent = Queue<String>();
  final _pendingInputs = <int>{};
  final _clock = Stopwatch()..start();
  int _nextInput = 0;
  int _epoch = 0;
  int _frames = 0;
  Timer? _timer;
  int? _rttMs;

  List<String> get history => _recent.toList(growable: false);
  int? get rttMs => _rttMs;

  void _record(String event) {
    final line = '+${_clock.elapsedMilliseconds}ms $event';
    if (_recent.length >= 50) _recent.removeFirst();
    _recent.addLast(line);
    _emit(line);
    debugPrint('fusion-link $line');
  }

  void reset() {
    stop();
    _clock.reset();
    _recent.clear();
  }

  void opened(Duration elapsed, {required bool split}) {
    _record('WebSocket open ${elapsed.inMilliseconds} ms, split video=$split');
  }

  void target(int height, int fps, int kbps) {
    _record('Video target short=$height fps=$fps kbps=$kbps');
  }

  void frame(int captureUs) {
    timing.videoTiming(captureUs: captureUs, arrivalUs: _clock.elapsedMicroseconds);
    if (++_frames == 1) _record('First video packet');
  }

  bool get waitingForFirstFrame => _frames == 0;

  void decoderBacklog() {
    _record('Decoder backlog, waiting for keyframe');
  }

  void firstFrameStalled() {
    _record('First video packet overdue');
  }

  void firstPicture() {
    _record('First texture frame read by Flutter');
  }

  void recoverPicture({required bool manual}) {
    _record(manual ? 'Manual video retry' : 'No texture frame, reopening video');
  }

  void interrupted() {
    _record('Session interrupted');
  }

  void pause() {
    _epoch++;
    timing.resetTiming();
    _timer?.cancel();
    _timer = null;
    _rttMs = null;
  }

  void stop() {
    pause();
    if (_pendingInputs.isNotEmpty) _record('Session ended, ${_pendingInputs.length} input(s) unconfirmed');
    _pendingInputs.clear();
    _frames = 0;
  }

  /// At most one application-level ping. The timer is independent of video
  /// arrival so a backed-up media socket can signal congestion by itself.
  void start({
    required Future<Object?> Function() ping,
    void Function()? onFirstTimeout,
    void Function()? onRepeatedTimeout,
  }) {
    pause();
    final epoch = _epoch;
    var busy = false;
    var first = true;
    var timeouts = 0;
    Future<void> probe() async {
      if (busy || epoch != _epoch) return;
      busy = true;
      final initial = first;
      first = false;
      final watch = Stopwatch()..start();
      try {
        await ping();
        if (epoch != _epoch) return;
        timeouts = 0;
        final elapsed = watch.elapsed;
        _rttMs = elapsed.inMilliseconds;
        final queueMs = timing.takePeakMs();
        _record('Console RTT ${elapsed.inMilliseconds} ms, video queue growth $queueMs ms');
      } on Object catch (error) {
        if (epoch != _epoch) return;
        _rttMs = null;
        if (error is ConsoleRequestTimeout) {
          _record('Console RTT timeout');
          if (initial) onFirstTimeout?.call();
          if (++timeouts >= 2) onRepeatedTimeout?.call();
        } else {
          timeouts = 0;
          _record('Console RTT unavailable');
        }
      } finally {
        busy = false;
      }
    }

    _timer = Timer.periodic(const Duration(seconds: 2), (_) => unawaited(probe()));
    unawaited(probe());
  }

  void dropped({required bool zoomed, required bool switching}) {
    _record(
      'Tap #${++_nextInput} zoomed=$zoomed dropped (${switching ? 'display switch' : 'offline'})',
    );
  }

  /// Bound receipt requests, without replaying unconfirmed input or logging text.
  void trackInput({
    bool text = false,
    required bool zoomed,
    required Future<Object?> Function() request,
    required void Function() oneWay,
  }) {
    final id = ++_nextInput;
    final name = text ? 'Text #$id' : 'Tap #$id zoomed=$zoomed';
    if (_pendingInputs.length >= 8) {
      _untracked(name, oneWay);
      return;
    }
    _pendingInputs.add(id);
    final watch = Stopwatch()..start();
    _record('$name queued');
    unawaited(_receipt(id, name, watch, request, oneWay));
  }

  void _untracked(String name, void Function() send) {
    try {
      send();
      _record('$name queued without receipt');
    } on Object {
      _record('$name queue failed');
    }
  }

  Future<void> _receipt(
    int id,
    String name,
    Stopwatch watch,
    Future<Object?> Function() request,
    void Function() oneWay,
  ) async {
    try {
      await request();
      if (_pendingInputs.remove(id)) {
        _record('$name accepted by console in ${watch.elapsedMilliseconds} ms');
      }
    } on ConsoleRequestLimit {
      // PendingCalls rejected the command before any bytes were queued.
      if (_pendingInputs.remove(id)) _untracked(name, oneWay);
    } on Object catch (error) {
      if (!_pendingInputs.remove(id)) return;
      final result = switch (error) {
        ConsoleReplyError() => 'rejected by console',
        ConsoleRequestTimeout() => 'receipt timed out',
        _ => 'unconfirmed',
      };
      _record('$name $result');
    }
  }
}

/// Passive jitter measurement. This has no access to encoder settings.
final class DeliveryTiming {
  int? _lastCapture;
  int? _lastArrival;
  int _peakDelayUs = 0;
  int _queueUs = 0;

  // Give an isolated jitter spike more room than the local decoder queue.
  // Baseline is the lowest observed transit time, not either wall clock.
  bool get backlogged => _queueUs >= 500000;

  // Compare intervals, never absolute clocks. A stationary desktop that
  // captures every two seconds is healthy if delivery keeps the same cadence.
  void videoTiming({required int captureUs, required int arrivalUs}) {
    if (captureUs <= 0) {
      _lastCapture = _lastArrival = null;
      _queueUs = 0;
      return;
    }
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

  int takePeakMs() {
    final peak = _peakDelayUs ~/ 1000;
    _queueUs = _peakDelayUs = 0;
    return peak;
  }

  void resetTiming() {
    _lastCapture = null;
    _lastArrival = null;
    _peakDelayUs = 0;
    _queueUs = 0;
  }
}
