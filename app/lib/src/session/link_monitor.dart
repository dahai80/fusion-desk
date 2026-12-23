import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart' show debugPrint;

import 'console_client.dart';
import 'link_quality.dart';
import 'pending_calls.dart';

/// Per-controller measurements. Only fixed labels, counts and durations enter
/// the small, in-memory log. Wire data, coordinates and errors never do.
final class LinkMonitor {
  LinkMonitor(this._emit);

  final void Function(String) _emit;
  final quality = LinkQuality();
  final _recent = Queue<String>();
  final _taps = <int>{};
  final _clock = Stopwatch()..start();
  int _nextTap = 0;
  int _epoch = 0;
  int _frames = 0;
  int _sampledFrames = 0;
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
    quality.reset();
    _clock.reset();
    _recent.clear();
  }

  void opened(Duration elapsed) {
    quality.opened(elapsed);
    _record('WebSocket open ${elapsed.inMilliseconds} ms');
  }

  void target(int height, int fps, int kbps) {
    _record('Video target short=$height fps=$fps kbps=$kbps');
  }

  void frame(int captureUs) {
    quality.videoTiming(captureUs: captureUs, arrivalUs: _clock.elapsedMicroseconds);
    if (++_frames == 1) _record('First video packet');
  }

  bool get waitingForFirstFrame => _frames == 0;

  void decoderBacklog() {
    quality.decoderBacklog();
    _record('Decoder backlog, waiting for keyframe');
  }

  void firstFrameStalled() {
    quality.stalled();
    _record('First video packet overdue');
  }

  void interrupted() {
    quality.stalled();
    _record('Session interrupted');
  }

  void pause() {
    _epoch++;
    quality.resetTiming();
    _timer?.cancel();
    _timer = null;
    _rttMs = null;
    _sampledFrames = _frames;
  }

  void stop() {
    pause();
    if (_taps.isNotEmpty) _record('Session ended, ${_taps.length} tap(s) unconfirmed');
    _taps.clear();
    _frames = 0;
    _sampledFrames = 0;
  }

  /// At most one application-level ping. The timer is independent of video
  /// arrival so a backed-up media socket can signal congestion by itself.
  void start({required Future<Object?> Function() ping, required void Function() onSample}) {
    pause();
    final epoch = _epoch;
    var busy = false;
    Future<void> probe() async {
      if (busy || epoch != _epoch) return;
      busy = true;
      final watch = Stopwatch()..start();
      try {
        await ping();
        if (epoch != _epoch) return;
        final elapsed = watch.elapsed;
        _rttMs = elapsed.inMilliseconds;
        final queueMs = quality.peakDelayMs;
        quality.sample(elapsed, receivedVideo: _frames != _sampledFrames);
        _record('Console RTT ${elapsed.inMilliseconds} ms, video queue growth $queueMs ms');
      } on Object catch (error) {
        if (epoch != _epoch) return;
        _rttMs = null;
        if (error is ConsoleRequestTimeout) {
          quality.stalled();
          _record('Console RTT timeout');
        } else {
          _record('Console RTT unavailable');
        }
      } finally {
        busy = false;
      }
      _sampledFrames = _frames;
      onSample();
    }

    _timer = Timer.periodic(const Duration(seconds: 2), (_) => unawaited(probe()));
    unawaited(probe());
  }

  void dropped({required bool zoomed, required bool switching}) {
    _record(
      'Tap #${++_nextTap} zoomed=$zoomed dropped (${switching ? 'display switch' : 'offline'})',
    );
  }

  /// Only complete taps request an existing console reply. Keep room for
  /// control RPCs even on a congested socket. Never replay an uncertain tap.
  void tap({
    required bool zoomed,
    required Future<Object?> Function() request,
    required void Function() oneWay,
  }) {
    final id = ++_nextTap;
    final name = 'Tap #$id zoomed=$zoomed';
    if (_taps.length >= 8) {
      _untracked(name, oneWay);
      return;
    }
    _taps.add(id);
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
      if (_taps.remove(id)) {
        _record('$name accepted by console in ${watch.elapsedMilliseconds} ms');
      }
    } on ConsoleRequestLimit {
      // PendingCalls rejected the command before any bytes were queued.
      if (_taps.remove(id)) _untracked(name, oneWay);
    } on Object catch (error) {
      if (!_taps.remove(id)) return;
      final result = switch (error) {
        ConsoleReplyError() => 'rejected by console',
        ConsoleRequestTimeout() => 'receipt timed out',
        _ => 'unconfirmed',
      };
      _record('$name $result');
    }
  }
}
