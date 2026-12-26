import 'dart:ui';

sealed class GestureOutput {
    const GestureOutput();
}

/// Tap-to-click at a local position; [clicks] is 1 for single, 2 for double.
final class GestureTap extends GestureOutput {
    const GestureTap(this.position, this.clicks);

    final Offset position;
    final int clicks;
}

final class GestureRightTap extends GestureOutput {
    const GestureRightTap(this.position);

    final Offset position;
}

final class GestureMove extends GestureOutput {
    const GestureMove(this.position, this.delta);

    final Offset position;
    final Offset delta;
}

final class GestureSelectWord extends GestureOutput {
    const GestureSelectWord(this.position);

    final Offset position;
}

final class GestureSelectionStart extends GestureOutput {
    const GestureSelectionStart(this.position, {this.word = false});

    final bool word;

    final Offset position;
}

final class GestureSelectionEnd extends GestureOutput {
    const GestureSelectionEnd();
}

/// Two-finger pan, incremental local pixel deltas.
final class GestureScroll extends GestureOutput {
    const GestureScroll(this.dx, this.dy);

    final double dx;
    final double dy;
}

/// Pinch: a local viewport transform. Never a remote drag.
final class GesturePinch extends GestureOutput {
    const GesturePinch({
        required this.scaleDelta,
        required this.panDelta,
        required this.focalPoint,
    });

    final double scaleDelta;
    final Offset panDelta;
    final Offset focalPoint;
}

/// Deterministic trackpad-style gesture state machine. One recognizer owner
/// at a time: a gesture never simultaneously zooms the local viewport and
/// drags the remote pointer.
final class GestureEngine {
    GestureEngine({
        this.tapSlop = 12.0,
        this.tapTimeoutMs = 250,
        this.doubleTapMs = 300,
        this.longPressMs = 500,
        this.pinchRatioThreshold = 0.10,
    });

    final double tapSlop;
    final int tapTimeoutMs;
    final int doubleTapMs;
    final int longPressMs;
    final double pinchRatioThreshold;

    _SingleFinger? _single;
    Offset? _lastTapPos;
    int? _lastTapTime;
    final Map<int, Offset> _two = <int, Offset>{};
    int? _twoStartTime;
    Offset? _twoCentroid;
    Offset? _twoInitialCentroid;
    double? _twoSpan;
    double? _twoInitialSpan;
    bool _twoMoved = false;
    bool _twoIntentLocked = false;
    bool _twoPinching = false;

    List<GestureOutput> startWordSelection(int pointer) {
        final single = _single;
        if (single == null || single.pointer != pointer || single.dragging) return const [];
        single.dragging = true;
        single.selecting = true;
        _lastTapTime = null;
        _lastTapPos = null;
        return [GestureSelectionStart(single.start, word: true)];
    }

    List<GestureOutput> down(int pointer, double x, double y, int timeMs, {bool zoomed = false}) {
        if (_two.isNotEmpty) {
            if (_two.length == 1 && !_two.containsKey(pointer)) {
                _beginTwoFinger({..._two, pointer: Offset(x, y)}, timeMs);
                _twoMoved = true;
            }
            return const [];
        }
        final single = _single;
        if (single != null) {
            if (single.pointer == pointer) {
                return const [];
            }
            _beginTwoFinger(
                <int, Offset>{single.pointer: single.last, pointer: Offset(x, y)},
                timeMs,
            );
            _single = null;
            _lastTapTime = null;
            if (single.dragging) {
                _twoMoved = true;
            }
            if (single.selecting) {
                return const [GestureSelectionEnd()];
            }
            return const [];
        }
        // A short touch can drift by several logical pixels on lift. In a
        // magnified view, using the drag threshold for a trackpad would pan
        // instead of clicking. Keep this decision in screen coordinates.
        _single = _SingleFinger(pointer, Offset(x, y), timeMs, zoomed: zoomed);
        return const [];
    }

    List<GestureOutput> move(int pointer, double x, double y, int timeMs) {
        if (_two.isNotEmpty) {
            if (!_two.containsKey(pointer)) {
                return const [];
            }
            _two[pointer] = Offset(x, y);
            // Keep the remaining finger's position for a new pinch, but
            // never interpret a one-point span as a scale of zero.
            if (_two.length < 2) return const [];
            return _twoFingerMove();
        }
        final single = _single;
        if (single == null || single.pointer != pointer) {
            return const [];
        }
        final position = Offset(x, y);
        final previous = single.dragging ? single.last : single.start;
        final outputs = <GestureOutput>[];
        if (!single.dragging) {
            if ((position - single.start).distance <= single.slop(tapSlop)) {
                single.last = position;
                return const [];
            }
            single.dragging = true;
            // Fallback if motion is processed before the long-press timer.
            if (timeMs - single.startTime >= longPressMs) {
                single.selecting = true;
                outputs.add(GestureSelectionStart(single.start));
            }
            // A drag cancels any pending double-tap window.
            _lastTapPos = null;
            _lastTapTime = null;
        }
        single.last = position;
        return outputs..add(GestureMove(position, position - previous));
    }

    List<GestureOutput> up(int pointer, double x, double y, int timeMs) {
        if (_two.isNotEmpty) {
            if (!_two.containsKey(pointer)) {
                return const [];
            }
            _two.remove(pointer);
            if (_two.isNotEmpty) {
                // One finger lifted; ignore the rest of the gesture.
                return const [];
            }
            final centroid = _twoCentroid ?? Offset(x, y);
            final started = _twoStartTime ?? timeMs;
            final moved = _twoMoved;
            _resetTwoFinger();
            if (!moved && timeMs - started <= tapTimeoutMs) {
                return <GestureOutput>[GestureRightTap(centroid)];
            }
            return const [];
        }
        final single = _single;
        if (single == null || single.pointer != pointer) {
            return const [];
        }
        final position = Offset(x, y);
        _single = null;
        if (single.dragging) {
            return [
                if (position != single.last) GestureMove(position, position - single.last),
                if (single.selecting) const GestureSelectionEnd(),
            ];
        }
        if ((position - single.start).distance > single.slop(tapSlop)) {
            return const [];
        }
        if (timeMs - single.startTime >= longPressMs) {
            _lastTapTime = null;
            return [GestureSelectWord(single.start)];
        }
        // Use the point the finger landed on, even if it drifted at lift.
        final target = single.zoomed ? single.start : position;
        final lastTapTime = _lastTapTime;
        final lastTapPos = _lastTapPos;
        final isDouble = lastTapTime != null &&
            lastTapPos != null &&
            timeMs - lastTapTime <= doubleTapMs &&
            (target - lastTapPos).distance <= tapSlop * 2;
        _lastTapPos = target;
        _lastTapTime = timeMs;
        return <GestureOutput>[GestureTap(target, isDouble ? 2 : 1)];
    }

    List<GestureOutput> cancel(int pointer) {
        if (_two.isNotEmpty) {
            if (_two.remove(pointer) != null) {
                _twoMoved = true;
            }
            if (_two.isEmpty) {
                _resetTwoFinger();
            }
            return const [];
        }
        if (_single != null && _single!.pointer == pointer) {
            final selecting = _single!.selecting;
            _single = null;
            if (selecting) {
                return const [GestureSelectionEnd()];
            }
        }
        return const [];
    }

    void reset() {
        _single = null;
        _lastTapPos = null;
        _lastTapTime = null;
        _resetTwoFinger();
    }

    void _beginTwoFinger(Map<int, Offset> fingers, int timeMs) {
        _two
            ..clear()
            ..addAll(fingers);
        _twoStartTime = timeMs;
        _twoMoved = false;
        _twoCentroid = _centroid();
        _twoInitialCentroid = _twoCentroid;
        _twoSpan = _span();
        _twoInitialSpan = _twoSpan;
        _twoIntentLocked = false;
        _twoPinching = false;
    }

    List<GestureOutput> _twoFingerMove() {
        if (_two.length < 2) {
            // One finger already lifted; a trailing move has no span. Emit
            // nothing - a collapsed span would produce scaleDelta 0 and
            // reset the zoom the gesture just applied.
            return const [];
        }
        final centroid = _centroid();
        final span = _span();
        final previousCentroid = _twoCentroid ?? centroid;
        final previousSpan = _twoSpan;
        final initialSpan = _twoInitialSpan;
        _twoCentroid = centroid;
        _twoSpan = span;
        if (previousSpan == null || previousSpan <= 0) {
            return const [];
        }
        final panDelta = centroid - previousCentroid;
        var scaleDelta = span / previousSpan;
        var effectivePan = panDelta;
        if (!_twoIntentLocked) {
            if (initialSpan != null && initialSpan > 0 &&
                ((span / initialSpan - 1).abs() > pinchRatioThreshold ||
                    (span - initialSpan).abs() > tapSlop)) {
                _twoIntentLocked = true;
                _twoPinching = true;
                scaleDelta = span / initialSpan;
                effectivePan = centroid - (_twoInitialCentroid ?? centroid);
            } else if (panDelta.distance > tapSlop ||
                (centroid - (_twoInitialCentroid ?? centroid)).distance > tapSlop) {
                _twoIntentLocked = true;
                _twoPinching = false;
                effectivePan = centroid - (_twoInitialCentroid ?? centroid);
            } else {
                return const [];
            }
        }
        _twoMoved = true;
        if (_twoPinching) {
            return <GestureOutput>[
                GesturePinch(
                    scaleDelta: scaleDelta,
                    panDelta: effectivePan,
                    focalPoint: centroid,
                ),
            ];
        }
        return <GestureOutput>[
            GestureScroll(effectivePan.dx, effectivePan.dy),
        ];
    }

    Offset _centroid() {
        var sum = Offset.zero;
        for (final position in _two.values) {
            sum += position;
        }
        return sum / _two.length.toDouble();
    }

    double _span() {
        if (_two.length < 2) {
            return 0;
        }
        final positions = _two.values.toList();
        return (positions[0] - positions[1]).distance;
    }

    void _resetTwoFinger() {
        _two.clear();
        _twoStartTime = null;
        _twoCentroid = null;
        _twoInitialCentroid = null;
        _twoSpan = null;
        _twoInitialSpan = null;
        _twoMoved = false;
        _twoIntentLocked = false;
        _twoPinching = false;
    }
}

final class _SingleFinger {
    _SingleFinger(this.pointer, this.start, this.startTime, {required this.zoomed})
        : last = start,
          dragging = false;

    final int pointer;
    final Offset start;
    final int startTime;
    final bool zoomed;

    double slop(double normal) => zoomed && normal < 18 ? 18 : normal;

    Offset last;
    bool dragging;
    bool selecting = false;
}
