import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/input/coordinates.dart';
import 'package:fusion_desk/src/input/input_controller.dart';

void main() {
    late InputController controller;
    late List<(double, double)> viewportTransforms;

    setUp(() {
        viewportTransforms = <(double, double)>[];
        controller = InputController(
            mapper: ViewportMapper(videoWidth: 1920, videoHeight: 1080),
            onViewportTransform: (scaleDelta, panDelta) {
                viewportTransforms.add((scaleDelta, panDelta.dx));
            },
        );
        controller.layout(const Size(800, 450));
    });

    group('pointer mapping', () {
        test('tap inside the video sends move and left click', () {
            final events = <Object?>[
                ...controller.pointerDown(1, const Offset(400, 225), 0),
                ...controller.pointerUp(1, const Offset(400, 225), 30),
            ];
            final json = events
                .whereType<InputEvent>()
                .map((event) => event.toJson())
                .toList();
            expect(json, <Map<String, Object>>[
                <String, Object>{'type': 'mouseMove', 'x': 0.5, 'y': 0.5},
                <String, Object>{'type': 'mouseButton', 'button': 'left', 'down': true},
                <String, Object>{'type': 'mouseButton', 'button': 'left', 'down': false},
            ]);
        });

        test('double tap sends two click pairs', () {
            final events = <Object?>[
                ...controller.pointerDown(1, const Offset(400, 225), 0),
                ...controller.pointerUp(1, const Offset(400, 225), 30),
                ...controller.pointerDown(1, const Offset(402, 227), 120),
                ...controller.pointerUp(1, const Offset(402, 227), 150),
            ];
            final buttons = events
                .whereType<MouseButtonInput>()
                .where((event) => event.down)
                .toList();
            expect(buttons, hasLength(2));
        });

        test('tap outside the video sends nothing', () {
            // Letterbox the 16:9 video inside a taller view so the top bar
            // exists and taps in it land outside the video.
            controller.layout(const Size(800, 600));
            final events = <Object?>[
                ...controller.pointerDown(1, const Offset(400, 10), 0),
                ...controller.pointerUp(1, const Offset(400, 10), 30),
            ];
            expect(events.whereType<InputEvent>(), isEmpty);
        });

        test('one-finger drag moves the cursor without pressing buttons', () {
            final events = <Object?>[
                ...controller.pointerDown(1, const Offset(200, 225), 0),
                ...controller.pointerMove(1, const Offset(300, 225), 20),
                ...controller.pointerUp(1, const Offset(600, 225), 40),
            ];
            final buttons = events.whereType<MouseButtonInput>().toList();
            expect(buttons, isEmpty);
            final moves = events.whereType<MouseMoveInput>().toList();
            expect(moves, hasLength(2));
            expect(moves.last.toJson()['x'], closeTo(0.75, 1e-9));
        });

        test('drag clamps at video edges instead of leaving 0..1', () {
            final events = <Object?>[
                ...controller.pointerDown(1, const Offset(100, 225), 0),
                ...controller.pointerMove(1, const Offset(2000, 225), 20),
            ];
            final moves = events.whereType<MouseMoveInput>().toList();
            expect(moves.last.toJson()['x'], 1);
        });

        test('wheel JSON uses signed 16-bit integers for both axes', () {
            final step = const WheelInput(dx: 0, dy: -144).toJson();
            expect(step['dx'], isA<int>());
            expect(step['dy'], isA<int>());
            final drag = const WheelInput(dx: 0.2, dy: -22.8).toJson();
            expect(drag['dx'], 0);
            expect(drag['dy'], -23);
            final extreme = const WheelInput(dx: 1e6, dy: -1e6).toJson();
            expect(extreme['dx'], 32767);
            expect(extreme['dy'], -32768);
        });

        test('two-finger scroll sends wheel events', () {
            final events = <Object?>[
                ...controller.pointerDown(1, const Offset(200, 200), 0),
                ...controller.pointerDown(2, const Offset(600, 200), 10),
                ...controller.pointerMove(1, const Offset(200, 180), 40),
                ...controller.pointerMove(2, const Offset(600, 180), 40),
            ];
            final wheels = events.whereType<WheelInput>().toList();
            expect(wheels, isNotEmpty);
            final totalDy = wheels.fold<double>(0, (sum, wheel) => sum + wheel.dy);
            expect(totalDy, lessThan(0));
            expect(events.whereType<MouseButtonInput>(), isEmpty);
        });

        test('two-finger tap right-clicks at the centroid', () {
            final events = <Object?>[
                ...controller.pointerDown(1, const Offset(200, 200), 0),
                ...controller.pointerDown(2, const Offset(600, 200), 10),
                ...controller.pointerUp(2, const Offset(600, 200), 40),
                ...controller.pointerUp(1, const Offset(200, 200), 50),
            ];
            final buttons = events.whereType<MouseButtonInput>().toList();
            expect(buttons, hasLength(2));
            expect(buttons.first.button, 'right');
            final move = events.whereType<MouseMoveInput>().single;
            expect(move.toJson()['x'], closeTo(0.5, 1e-9));
        });

        test('pinch only transforms the local viewport', () {
            final events = <Object?>[
                ...controller.pointerDown(1, const Offset(200, 225), 0),
                ...controller.pointerDown(2, const Offset(600, 225), 10),
                ...controller.pointerMove(1, const Offset(100, 225), 40),
                ...controller.pointerMove(2, const Offset(700, 225), 40),
                ...controller.pointerUp(1, const Offset(100, 225), 60),
                ...controller.pointerUp(2, const Offset(700, 225), 60),
            ];
            expect(events.whereType<InputEvent>(), isEmpty);
            expect(viewportTransforms, isNotEmpty);
            expect(viewportTransforms.every((transform) => transform.$1 > 1), isTrue);
            expect(controller.videoRect.width, greaterThan(800));
        });

        test('pinch keeps its off-center anchor and ignores a trailing finger', () {
            const anchor = Offset(200, 150);
            final events = [
                ...controller.pointerDown(1, const Offset(150, 150), 0),
                ...controller.pointerDown(2, const Offset(250, 150), 10),
                ...controller.pointerMove(1, const Offset(100, 150), 50),
                ...controller.pointerMove(2, const Offset(300, 150), 60),
                ...controller.pointerUp(2, const Offset(300, 150), 80),
                ...controller.pointerMove(1, const Offset(125, 130), 100),
                ...controller.pointerUp(1, const Offset(125, 130), 120),
            ];
            expect(events, isEmpty);
            expect(controller.videoRect.width, closeTo(1600, 0.001));
            controller.pointerDown(3, anchor, 200);
            final click = controller.pointerUp(3, anchor, 250);
            final point = click.whereType<MouseMoveInput>().single;
            expect(point.x, closeTo(0.25, 0.001));
            expect(point.y, closeTo(1 / 3, 0.001));
            expect(click.whereType<MouseButtonInput>().map((e) => e.down), [true, false]);
        });

        test('zoomed drag follows the finger, clamps and reverses without moving the cursor', () {
            controller.applyViewportTransform(2, Offset.zero);
            controller.pointerDown(1, const Offset(200, 180), 0);
            expect(controller.pointerMove(1, const Offset(300, 230), 40), isEmpty);
            expect(controller.videoRect.left, closeTo(-300, 0.001));
            expect(controller.videoRect.top, closeTo(-175, 0.001));
            expect(controller.pointerMove(1, const Offset(780, 230), 80), isEmpty);
            expect(controller.videoRect.left, 0);
            expect(controller.pointerMove(1, const Offset(750, 230), 100), isEmpty);
            expect(controller.videoRect.left, closeTo(-30, 0.001));
            expect(controller.pointerUp(1, const Offset(750, 230), 110), isEmpty);
            controller.applyViewportTransform(0.1, Offset.zero);
            expect(controller.videoRect.left, 0);
            expect(controller.videoRect.width, 800);
        });

        test('long press selects a word with exactly two left clicks', () {
            const at = Offset(400, 225);
            controller.pointerDown(1, at, 0);
            final events = controller.pointerUp(1, at, 600);
            expect(events.first, isA<MouseMoveInput>());
            expect(events.whereType<MouseButtonInput>().map((e) => e.down),
                [true, false, true, false]);
            expect(events.whereType<MouseButtonInput>().every((e) => e.button == 'left'), isTrue);
        });

        test('holding then dragging selects remotely even while zoomed', () {
            controller.applyViewportTransform(2, Offset.zero);
            final events = [
                ...controller.pointerDown(1, const Offset(200, 225), 0),
                ...controller.pointerMove(1, const Offset(203, 225), 120),
                ...controller.pointerMove(1, const Offset(600, 225), 600),
                ...controller.pointerUp(1, const Offset(620, 225), 750),
            ];
            expect(events.map((e) => e.toJson()['type']),
                ['mouseMove', 'mouseButton', 'mouseMove', 'mouseMove', 'mouseButton']);
            expect((events.first as MouseMoveInput).x, closeTo(0.375, 0.001));
            expect((events[2] as MouseMoveInput).x, closeTo(0.625, 0.001));
            expect(events.whereType<MouseButtonInput>().map((e) => e.down), [true, false]);
            expect(controller.videoRect.left, -400);
        });

        test('cancel, second finger and releaseAll never leave the selection button down', () {
            void start() {
                controller.pointerDown(1, const Offset(200, 225), 0);
                controller.pointerMove(1, const Offset(300, 225), 600);
                expect(controller.selecting, isTrue);
            }
            start();
            expect((controller.pointerCancel(1).single as MouseButtonInput).down, isFalse);
            expect(controller.selecting, isFalse);
            start();
            final interrupt = controller.pointerDown(2, const Offset(500, 225), 650);
            expect((interrupt.single as MouseButtonInput).down, isFalse);
            expect(controller.pointerUp(2, const Offset(500, 225), 700), isEmpty);
            expect(controller.pointerUp(1, const Offset(300, 225), 710), isEmpty);
            start();
            expect(controller.onAppBackground().single, isA<ReleaseAllInput>());
            expect(controller.selecting, isFalse);
            expect(controller.pointerUp(1, const Offset(300, 225), 780), isEmpty);
        });

        test('holding in a letterbox or adding a second finger does not select', () {
            controller.layout(const Size(800, 700));
            controller.pointerDown(1, const Offset(400, 10), 0);
            expect(controller.pointerUp(1, const Offset(400, 10), 850), isEmpty);
            controller.pointerDown(1, const Offset(300, 350), 1000);
            expect(controller.pointerDown(2, const Offset(500, 350), 1600), isEmpty);
            expect(controller.pointerMove(2, const Offset(600, 350), 1630), isEmpty);
            expect(controller.pointerCancel(2), isEmpty);
            expect(controller.pointerUp(1, const Offset(300, 350), 1680), isEmpty);
        });

        test('pointer cancel leaves no remote state behind', () {
            final events = <Object?>[
                ...controller.pointerDown(1, const Offset(200, 225), 0),
                ...controller.pointerCancel(1),
                ...controller.pointerDown(1, const Offset(400, 225), 30),
                ...controller.pointerUp(1, const Offset(400, 225), 60),
            ];
            final buttons = events.whereType<MouseButtonInput>().toList();
            expect(buttons, hasLength(2));
        });
    });

    group('keyboard', () {
        test('physical keys map to stable web codes with explicit state', () {
            final down = controller.keyDown(LogicalKeyboardKey.keyA);
            final up = controller.keyUp(LogicalKeyboardKey.keyA);
            expect(down.single.toJson(), <String, Object>{
                'type': 'key',
                'code': 'KeyA',
                'down': true,
            });
            expect(up.single.toJson(), <String, Object>{
                'type': 'key',
                'code': 'KeyA',
                'down': false,
            });
        });

        test('shift+a sends both modifier and letter', () {
            final events = <Object?>[
                ...controller.keyDown(LogicalKeyboardKey.shiftLeft),
                ...controller.keyDown(LogicalKeyboardKey.keyA),
                ...controller.keyUp(LogicalKeyboardKey.keyA),
                ...controller.keyUp(LogicalKeyboardKey.shiftLeft),
            ];
            final codes = events
                .whereType<KeyInput>()
                .map((event) => '${event.code}:${event.down}')
                .toList();
            expect(codes, <String>['ShiftLeft:true', 'KeyA:true', 'KeyA:false', 'ShiftLeft:false']);
        });

        test('keyup for a key that was never pressed sends nothing', () {
            expect(controller.keyUp(LogicalKeyboardKey.enter), isEmpty);
        });

        test('unmappable keys are skipped', () {
            expect(controller.keyDown(LogicalKeyboardKey.fn), isEmpty);
            expect(controller.pressedCodes, isEmpty);
        });

        test('releaseAll clears pressed keys and buttons', () {
            controller.keyDown(LogicalKeyboardKey.controlLeft);
            controller.keyDown(LogicalKeyboardKey.keyA);
            final released = controller.releaseAll();
            expect(released.single.toJson(), <String, Object>{'type': 'releaseAll'});
            expect(controller.pressedCodes, isEmpty);
            expect(controller.keyUp(LogicalKeyboardKey.keyA), isEmpty);
        });
    });

    group('system actions', () {
        test('known system actions map to the protocol event', () {
            final events = controller.systemAction('back');
            expect(events.single.toJson(), <String, Object>{
                'type': 'system',
                'action': 'back',
            });
        });

        test('unknown system actions are rejected', () {
            expect(controller.systemAction('reboot'), isEmpty);
        });

        test('opening the menu releases held input', () {
            controller.keyDown(LogicalKeyboardKey.shiftLeft);
            controller.pointerDown(1, const Offset(200, 225), 0);
            controller.pointerMove(1, const Offset(400, 225), 10);
            final events = controller.openMenu();
            expect(events.single.toJson(), <String, Object>{'type': 'releaseAll'});
            expect(controller.pressedCodes, isEmpty);
        });
    });

    group('lifecycle', () {
        test('background releases all held input', () {
            controller.keyDown(LogicalKeyboardKey.shiftLeft);
            final events = controller.onAppBackground();
            expect(events.single.toJson(), <String, Object>{'type': 'releaseAll'});
            expect(controller.pressedCodes, isEmpty);
        });

        test('generation change releases input and drops stale pointer state', () {
            controller.keyDown(LogicalKeyboardKey.shiftLeft);
            controller.pointerDown(1, const Offset(200, 225), 0);
            final events = controller.newGeneration();
            expect(events.single.toJson(), <String, Object>{'type': 'releaseAll'});
            expect(controller.pressedCodes, isEmpty);
            expect(events.whereType<MouseMoveInput>(), isEmpty);
            final after = <Object?>[
                ...controller.pointerUp(1, const Offset(400, 225), 10),
            ];
            expect(after.whereType<InputEvent>(), isEmpty);
        });
    });
}
