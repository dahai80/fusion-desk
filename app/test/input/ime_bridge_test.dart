import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/input/coordinates.dart';
import 'package:fusion_desk/src/input/ime_bridge.dart';
import 'package:fusion_desk/src/input/input_controller.dart';

void main() {
    late ImeBridge bridge;
    late InputController controller;

    setUp(() {
        bridge = ImeBridge();
        controller = InputController(
            mapper: ViewportMapper(videoWidth: 1920, videoHeight: 1080),
            ime: bridge,
        );
        controller.layout(const Size(800, 450));
    });

    group('composition lifecycle', () {
        test('composition updates stay local and send nothing', () {
            expect(bridge.composing, isFalse);
            bridge.updateComposition('ni');
            expect(bridge.composing, isTrue);
            expect(bridge.composition, 'ni');
            bridge.updateComposition('ni hao');
            expect(bridge.composition, 'ni hao');
        });

        test('commit clears composition and reports the committed text', () {
            bridge.updateComposition('nihao');
            final committed = bridge.commit('你好');
            expect(committed, '你好');
            expect(bridge.composing, isFalse);
            expect(bridge.composition, '');
        });

        test('cancel clears composition without committed text', () {
            bridge.updateComposition('zhon');
            bridge.cancelComposition();
            expect(bridge.composing, isFalse);
            expect(bridge.composition, '');
            expect(bridge.takeCommitted(), isNull);
        });

        test('emoji commits as committed unicode text', () {
            bridge.updateComposition('');
            final committed = bridge.commit('🎉🚀');
            expect(committed, '🎉🚀');
        });
    });

    group('controller IME routing', () {
        test('composition updates never produce remote events', () {
            bridge.updateComposition('pei');
            final events = controller.applyComposition(bridge);
            expect(events, isEmpty);
        });

        test('commit produces exactly one text event', () {
            bridge.updateComposition('nihao');
            bridge.commit('你好');
            final events = controller.flushCommittedText(bridge);
            expect(events, hasLength(1));
            expect(events.single.toJson(), <String, Object>{
                'type': 'text',
                'text': '你好',
            });
        });

        test('second commit after flush produces no duplicate', () {
            bridge.commit('abc');
            expect(controller.flushCommittedText(bridge), hasLength(1));
            expect(controller.flushCommittedText(bridge), isEmpty);
        });

        test('physical printable keys are swallowed while composing', () {
            bridge.updateComposition('n');
            expect(controller.keyDown(LogicalKeyboardKey.keyN), isEmpty);
            expect(controller.keyUp(LogicalKeyboardKey.keyN), isEmpty);
            expect(controller.keyDown(LogicalKeyboardKey.keyI), isEmpty);
            bridge.cancelComposition();
            final down = controller.keyDown(LogicalKeyboardKey.keyN);
            expect(down.single.toJson(), <String, Object>{
                'type': 'key',
                'code': 'KeyN',
                'down': true,
            });
        });

        test('modifiers still track while composing', () {
            bridge.updateComposition('x');
            expect(controller.keyDown(LogicalKeyboardKey.shiftLeft), isEmpty);
            expect(controller.pressedCodes, contains('ShiftLeft'));
            expect(controller.keyUp(LogicalKeyboardKey.shiftLeft), isEmpty);
            expect(controller.pressedCodes, isEmpty);
        });
    });

    group('stale composition', () {
        test('composition cannot commit into a new generation', () {
            bridge.updateComposition('old');
            bridge.commit('stale text');
            controller.newGeneration();

            final events = controller.flushCommittedText(bridge);
            expect(events, isEmpty);
            expect(bridge.composing, isFalse);
            expect(bridge.composition, '');
        });

        test('held keys do not leak across generations', () {
            controller.keyDown(LogicalKeyboardKey.shiftLeft);
            expect(controller.pressedCodes, contains('ShiftLeft'));
            final released = controller.newGeneration();
            expect(released.single.toJson(), <String, Object>{'type': 'releaseAll'});
            expect(controller.pressedCodes, isEmpty);
        });
    });
}
