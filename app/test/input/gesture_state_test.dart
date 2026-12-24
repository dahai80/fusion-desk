import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/input/gesture_state.dart';

void main() {
    late GestureEngine engine;

    setUp(() {
        engine = GestureEngine();
    });

    test('single tap emits one left click position', () {
        final outputs = <GestureOutput>[
            ...engine.down(1, 100, 200, 0),
            ...engine.up(1, 100, 200, 50),
        ];
        final taps = outputs.whereType<GestureTap>().toList();
        expect(taps, hasLength(1));
        expect(taps.single.clicks, 1);
        expect(taps.single.position, const Offset(100, 200));
    });

    test('double tap emits a two-click gesture', () {
        final outputs = <GestureOutput>[
            ...engine.down(1, 100, 200, 0),
            ...engine.up(1, 100, 200, 40),
            ...engine.down(1, 102, 202, 150),
            ...engine.up(1, 102, 202, 190),
        ];
        final taps = outputs.whereType<GestureTap>().toList();
        expect(taps, hasLength(2));
        expect(taps.first.clicks, 1);
        expect(taps.last.clicks, 2);
    });

    test('two slow taps stay single clicks', () {
        final outputs = <GestureOutput>[
            ...engine.down(1, 100, 200, 0),
            ...engine.up(1, 100, 200, 40),
            ...engine.down(1, 100, 200, 900),
            ...engine.up(1, 100, 200, 940),
        ];
        final taps = outputs.whereType<GestureTap>().toList();
        expect(taps, hasLength(2));
        expect(taps.every((tap) => tap.clicks == 1), isTrue);
    });

    test('one-finger drag beyond slop emits cursor moves without clicks', () {
        final outputs = <GestureOutput>[
            ...engine.down(1, 100, 200, 0),
            ...engine.move(1, 130, 210, 30),
            ...engine.move(1, 160, 220, 60),
            ...engine.up(1, 160, 220, 90),
        ];
        expect(outputs.whereType<GestureTap>(), isEmpty);
        final moves = outputs.whereType<GestureMove>().toList();
        expect(moves, hasLength(2));
        expect(moves.first.position, const Offset(130, 210));
        expect(moves.last.position, const Offset(160, 220));
    });

    test('movement inside the slop stays a tap', () {
        final outputs = <GestureOutput>[
            ...engine.down(1, 100, 200, 0),
            ...engine.move(1, 106, 204, 30),
            ...engine.up(1, 106, 204, 50),
        ];
        expect(outputs.whereType<GestureMove>(), isEmpty);
        expect(outputs.whereType<GestureTap>(), hasLength(1));
    });

    test('second finger cancels a pending tap', () {
        final outputs = <GestureOutput>[
            ...engine.down(1, 100, 200, 0),
            ...engine.down(2, 300, 200, 30),
            ...engine.up(1, 100, 200, 50),
            ...engine.up(2, 300, 200, 60),
        ];
        expect(outputs.whereType<GestureTap>(), isEmpty);
        expect(outputs.whereType<GestureRightTap>(), hasLength(1));
    });

    test('two-finger tap without movement right-clicks', () {
        final outputs = <GestureOutput>[
            ...engine.down(1, 100, 200, 0),
            ...engine.down(2, 300, 200, 20),
            ...engine.up(2, 300, 200, 50),
            ...engine.up(1, 100, 200, 60),
        ];
        final rights = outputs.whereType<GestureRightTap>().toList();
        expect(rights, hasLength(1));
        expect(rights.single.position.dx, closeTo(200, 1e-9));
    });

    test('two-finger vertical move with constant span scrolls', () {
        final outputs = <GestureOutput>[
            ...engine.down(1, 100, 200, 0),
            ...engine.down(2, 300, 200, 10),
            ...engine.move(1, 100, 180, 40),
            ...engine.move(2, 300, 180, 40),
            ...engine.up(1, 100, 180, 60),
            ...engine.up(2, 300, 180, 60),
        ];
        final scrolls = outputs.whereType<GestureScroll>().toList();
        expect(scrolls, isNotEmpty);
        final totalDy = scrolls.fold<double>(0, (sum, scroll) => sum + scroll.dy);
        expect(totalDy, closeTo(-20, 1e-9));
        expect(outputs.whereType<GesturePinch>(), isEmpty);
        expect(outputs.whereType<GestureTap>(), isEmpty);
    });

    test('pinch zoom never becomes a remote drag or scroll', () {
        final outputs = <GestureOutput>[
            ...engine.down(1, 100, 200, 0),
            ...engine.down(2, 300, 200, 10),
            ...engine.move(1, 60, 160, 40),
            ...engine.move(2, 340, 240, 40),
            ...engine.move(1, 20, 120, 70),
            ...engine.move(2, 380, 280, 70),
            ...engine.up(1, 20, 120, 100),
            ...engine.up(2, 380, 280, 100),
        ];
        final pinches = outputs.whereType<GesturePinch>().toList();
        expect(pinches, isNotEmpty);
        expect(pinches.every((pinch) => pinch.scaleDelta > 1), isTrue);
        expect(outputs.whereType<GestureScroll>(), isEmpty);
        expect(outputs.whereType<GestureTap>(), isEmpty);
        expect(outputs.whereType<GestureRightTap>(), isEmpty);
        expect(outputs.whereType<GestureMove>(), isEmpty);
    });

    test('residual moves from a trailing finger after one finger lifts emit nothing', () {
        final outputs = <GestureOutput>[
            ...engine.down(1, 100, 400, 0),
            ...engine.down(2, 300, 400, 10),
            ...engine.move(1, 60, 360, 40),
            ...engine.move(2, 340, 440, 40),
        ];
        expect(outputs.whereType<GesturePinch>(), isNotEmpty);
        // One finger lifts; the trailing finger still drifts on the way up
        // (typical on touchscreens). Those moves must not emit a pinch with
        // a collapsed span - scaleDelta would collapse to 0 and reset the
        // zoom the gesture just applied.
        outputs.addAll(engine.up(1, 62, 362, 60));
        outputs.addAll(engine.move(2, 341, 441, 65));
        outputs.addAll(engine.move(2, 343, 443, 70));
        outputs.addAll(engine.up(2, 345, 445, 80));
        expect(outputs.whereType<GesturePinch>().every((p) => p.scaleDelta > 0), isTrue);
        expect(outputs.whereType<GestureScroll>(), isEmpty);
    });

    test('small incremental pinch zooms without remote scrolling', () {
        final outputs = <GestureOutput>[
            ...engine.down(1, 160, 400, 0),
            ...engine.down(2, 240, 400, 10),
        ];
        for (var step = 1; step <= 10; step++) {
            final halfSpan = (40 + step * 4).toDouble();
            outputs.addAll(engine.move(1, 200 - halfSpan, 400, 20 + step * 10));
            outputs.addAll(engine.move(2, 200 + halfSpan, 400, 20 + step * 10));
        }
        final pinches = outputs.whereType<GesturePinch>().toList();
        expect(pinches, isNotEmpty);
        expect(pinches.every((pinch) => pinch.scaleDelta > 1), isTrue);
        expect(
            pinches.fold<double>(1, (scale, pinch) => scale * pinch.scaleDelta),
            closeTo(2, 1e-9),
        );
        expect(outputs.whereType<GestureScroll>(), isEmpty);
        expect(outputs.whereType<GestureMove>(), isEmpty);
        expect(outputs.whereType<GestureTap>(), isEmpty);
        expect(outputs.whereType<GestureRightTap>(), isEmpty);
    });

    test('explicit cancel resets without emitting anything', () {
        final outputs = <GestureOutput>[
            ...engine.down(1, 100, 200, 0),
            ...engine.cancel(1),
            ...engine.down(1, 500, 500, 20),
            ...engine.up(1, 500, 500, 40),
        ];
        final taps = outputs.whereType<GestureTap>().toList();
        expect(taps, hasLength(1));
        expect(taps.single.position, const Offset(500, 500));
    });

    test('drag start cancels a pending double tap window', () {
        final outputs = <GestureOutput>[
            ...engine.down(1, 100, 200, 0),
            ...engine.up(1, 100, 200, 40),
            ...engine.down(1, 100, 200, 100),
            ...engine.move(1, 200, 200, 130),
        ];
        final taps = outputs.whereType<GestureTap>().toList();
        expect(taps, hasLength(1));
        expect(taps.single.clicks, 1);
        expect(outputs.whereType<GestureMove>(), isNotEmpty);
    });
}
