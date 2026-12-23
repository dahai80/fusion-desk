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
