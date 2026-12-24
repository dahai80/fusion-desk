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

/// One-finger drag: cursor movement without any button press.
final class GestureMove extends GestureOutput {
    const GestureMove(this.position);

    final Offset position;
}

/// Two-finger pan, incremental local pixel deltas.
final class GestureScroll extends GestureOutput {
    const GestureScroll(this.dx, this.dy);

    final double dx;
    final double dy;
}

/// Pinch: a local viewport transform. Never a remote drag.
final class GesturePinch extends GestureOutput {
    const GesturePinch({required this.scaleDelta, required this.panDelta});

    final double scaleDelta;
    final Offset panDelta;
}

/// Deterministic trackpad-style gesture state machine. One recognizer owner
/// at a time: a gesture never simultaneously zooms the local viewport and
/// drags the remote pointer.
final class GestureEngine {
    GestureEngine({
        this.tapSlop = 12.0,
        this.tapTimeoutMs = 250,
        this.doubleTapMs = 300,
        this.pinchRatioThreshold = 0.10,
    });

    final double tapSlop;
    final int tapTimeoutMs;
    final int doubleTapMs;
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

    List<GestureOutput> down(int pointer, double x, double y, int timeMs) {
        if (_two.isNotEmpty) {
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
            return const [];
        }
        _single = _SingleFinger(pointer, Offset(x, y), timeMs);
        return const [];
    }

    List<GestureOutput> move(int pointer, double x, double y, int timeMs) {
        if (_two.isNotEmpty) {
            if (!_two.containsKey(pointer)) {
                return const [];
            }
            _two[pointer] = Offset(x, y);
            return _twoFingerMove();
        }
        final single = _single;
        if (single == null || single.pointer != pointer) {
            return const [];
        }
        final position = Offset(x, y);
        if (!single.dragging) {
            if ((position - single.start).distance <= tapSlop) {
                single.last = position;
                return const [];
            }
            single.dragging = true;
            // A drag cancels any pending double-tap window.
            _lastTapPos = null;
            _lastTapTime = null;
        }
        single.last = position;
        return <GestureOutput>[GestureMove(position)];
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
            // The last move already reported this position.
            if (position == single.last) {
                return const [];
            }
            return <GestureOutput>[GestureMove(position)];
        }
        if (timeMs - single.startTime > tapTimeoutMs ||
            (position - single.start).distance > tapSlop) {
            return const [];
        }
        final lastTapTime = _lastTapTime;
        final lastTapPos = _lastTapPos;
        final isDouble = lastTapTime != null &&
            lastTapPos != null &&
            timeMs - lastTapTime <= doubleTapMs &&
            (position - lastTapPos).distance <= tapSlop * 2;
        _lastTapPos = position;
        _lastTapTime = timeMs;
        return <GestureOutput>[GestureTap(position, isDouble ? 2 : 1)];
    }

    List<GestureOutput> cancel(int pointer) {
        if (_two.isNotEmpty) {
            _two.remove(pointer);
            if (_two.isEmpty) {
                _resetTwoFinger();
            }
            return const [];
        }
        if (_single != null && _single!.pointer == pointer) {
            _single = null;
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
        _twoMoved = true;
        if (previousSpan == null || previousSpan <= 0) {
            return const [];
        }
        final panDelta = centroid - previousCentroid;
        var scaleDelta = span / previousSpan;
        var effectivePan = panDelta;
        if (!_twoIntentLocked) {
            if (initialSpan != null && initialSpan > 0 &&
                (span / initialSpan - 1).abs() > pinchRatioThreshold) {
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
        if (_twoPinching) {
            return <GestureOutput>[
                GesturePinch(
                    scaleDelta: scaleDelta,
                    panDelta: effectivePan,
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
    _SingleFinger(this.pointer, this.start, this.startTime)
        : last = start,
          dragging = false;

    final int pointer;
    final Offset start;
    final int startTime;
    Offset last;
    bool dragging;
}
