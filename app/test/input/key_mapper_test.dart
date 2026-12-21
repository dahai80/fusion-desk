import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/input/key_mapper.dart';

void main() {
    group('letters and digits', () {
        test('letters map to physical web codes', () {
            expect(KeyMapper.webCode(LogicalKeyboardKey.keyA), 'KeyA');
            expect(KeyMapper.webCode(LogicalKeyboardKey.keyZ), 'KeyZ');
            expect(KeyMapper.webCode(LogicalKeyboardKey.keyM), 'KeyM');
        });

        test('digits map to digit codes', () {
            expect(KeyMapper.webCode(LogicalKeyboardKey.digit0), 'Digit0');
            expect(KeyMapper.webCode(LogicalKeyboardKey.digit9), 'Digit9');
        });
    });

    group('modifiers', () {
        test('left and right modifiers stay distinct', () {
            expect(KeyMapper.webCode(LogicalKeyboardKey.shiftLeft), 'ShiftLeft');
            expect(KeyMapper.webCode(LogicalKeyboardKey.shiftRight), 'ShiftRight');
            expect(KeyMapper.webCode(LogicalKeyboardKey.controlLeft), 'ControlLeft');
            expect(KeyMapper.webCode(LogicalKeyboardKey.controlRight), 'ControlRight');
            expect(KeyMapper.webCode(LogicalKeyboardKey.altLeft), 'AltLeft');
            expect(KeyMapper.webCode(LogicalKeyboardKey.altRight), 'AltRight');
            expect(KeyMapper.webCode(LogicalKeyboardKey.metaLeft), 'MetaLeft');
            expect(KeyMapper.webCode(LogicalKeyboardKey.metaRight), 'MetaRight');
        });
    });

    group('control and navigation keys', () {
        test('control keys map by name', () {
            expect(KeyMapper.webCode(LogicalKeyboardKey.enter), 'Enter');
            expect(KeyMapper.webCode(LogicalKeyboardKey.backspace), 'Backspace');
            expect(KeyMapper.webCode(LogicalKeyboardKey.tab), 'Tab');
            expect(KeyMapper.webCode(LogicalKeyboardKey.space), 'Space');
            expect(KeyMapper.webCode(LogicalKeyboardKey.escape), 'Escape');
            expect(KeyMapper.webCode(LogicalKeyboardKey.delete), 'Delete');
            expect(KeyMapper.webCode(LogicalKeyboardKey.capsLock), 'CapsLock');
        });

        test('navigation keys map by name', () {
            expect(KeyMapper.webCode(LogicalKeyboardKey.arrowUp), 'ArrowUp');
            expect(KeyMapper.webCode(LogicalKeyboardKey.arrowDown), 'ArrowDown');
            expect(KeyMapper.webCode(LogicalKeyboardKey.arrowLeft), 'ArrowLeft');
            expect(KeyMapper.webCode(LogicalKeyboardKey.arrowRight), 'ArrowRight');
            expect(KeyMapper.webCode(LogicalKeyboardKey.home), 'Home');
            expect(KeyMapper.webCode(LogicalKeyboardKey.end), 'End');
            expect(KeyMapper.webCode(LogicalKeyboardKey.pageUp), 'PageUp');
            expect(KeyMapper.webCode(LogicalKeyboardKey.pageDown), 'PageDown');
        });

        test('function keys map by number', () {
            expect(KeyMapper.webCode(LogicalKeyboardKey.f1), 'F1');
            expect(KeyMapper.webCode(LogicalKeyboardKey.f5), 'F5');
            expect(KeyMapper.webCode(LogicalKeyboardKey.f12), 'F12');
        });
    });

    group('punctuation', () {
        test('punctuation keys map to web codes', () {
            expect(KeyMapper.webCode(LogicalKeyboardKey.comma), 'Comma');
            expect(KeyMapper.webCode(LogicalKeyboardKey.period), 'Period');
            expect(KeyMapper.webCode(LogicalKeyboardKey.slash), 'Slash');
            expect(KeyMapper.webCode(LogicalKeyboardKey.semicolon), 'Semicolon');
            expect(KeyMapper.webCode(LogicalKeyboardKey.quote), 'Quote');
            expect(KeyMapper.webCode(LogicalKeyboardKey.bracketLeft), 'BracketLeft');
            expect(KeyMapper.webCode(LogicalKeyboardKey.bracketRight), 'BracketRight');
            expect(KeyMapper.webCode(LogicalKeyboardKey.backquote), 'Backquote');
            expect(KeyMapper.webCode(LogicalKeyboardKey.minus), 'Minus');
            expect(KeyMapper.webCode(LogicalKeyboardKey.equal), 'Equal');
            expect(KeyMapper.webCode(LogicalKeyboardKey.backslash), 'Backslash');
        });
    });

    group('unknown keys', () {
        test('unmappable keys return null', () {
            expect(KeyMapper.webCode(LogicalKeyboardKey.fn), isNull);
            expect(KeyMapper.webCode(LogicalKeyboardKey.audioVolumeUp), isNull);
            expect(KeyMapper.webCode(LogicalKeyboardKey.power), isNull);
        });
    });
}
