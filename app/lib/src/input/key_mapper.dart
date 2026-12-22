import 'package:flutter/services.dart';

/// Maps Flutter logical keys to the stable web-style physical codes the
/// Airhand host protocol expects (KeyboardEvent.code vocabulary).
final class KeyMapper {
    KeyMapper._();

    // LogicalKeyboardKey overrides == / hashCode, so the map cannot be const.
    static final Map<LogicalKeyboardKey, String> _named = <LogicalKeyboardKey, String>{
        LogicalKeyboardKey.escape: 'Escape',
        LogicalKeyboardKey.tab: 'Tab',
        LogicalKeyboardKey.enter: 'Enter',
        LogicalKeyboardKey.backspace: 'Backspace',
        LogicalKeyboardKey.delete: 'Delete',
        LogicalKeyboardKey.space: 'Space',
        LogicalKeyboardKey.capsLock: 'CapsLock',
        LogicalKeyboardKey.arrowUp: 'ArrowUp',
        LogicalKeyboardKey.arrowDown: 'ArrowDown',
        LogicalKeyboardKey.arrowLeft: 'ArrowLeft',
        LogicalKeyboardKey.arrowRight: 'ArrowRight',
        LogicalKeyboardKey.home: 'Home',
        LogicalKeyboardKey.end: 'End',
        LogicalKeyboardKey.pageUp: 'PageUp',
        LogicalKeyboardKey.pageDown: 'PageDown',
        LogicalKeyboardKey.insert: 'Insert',
        LogicalKeyboardKey.f1: 'F1',
        LogicalKeyboardKey.f2: 'F2',
        LogicalKeyboardKey.f3: 'F3',
        LogicalKeyboardKey.f4: 'F4',
        LogicalKeyboardKey.f5: 'F5',
        LogicalKeyboardKey.f6: 'F6',
        LogicalKeyboardKey.f7: 'F7',
        LogicalKeyboardKey.f8: 'F8',
        LogicalKeyboardKey.f9: 'F9',
        LogicalKeyboardKey.f10: 'F10',
        LogicalKeyboardKey.f11: 'F11',
        LogicalKeyboardKey.f12: 'F12',
        LogicalKeyboardKey.shiftLeft: 'ShiftLeft',
        LogicalKeyboardKey.shiftRight: 'ShiftRight',
        LogicalKeyboardKey.controlLeft: 'ControlLeft',
        LogicalKeyboardKey.controlRight: 'ControlRight',
        LogicalKeyboardKey.altLeft: 'AltLeft',
        LogicalKeyboardKey.altRight: 'AltRight',
        LogicalKeyboardKey.metaLeft: 'MetaLeft',
        LogicalKeyboardKey.metaRight: 'MetaRight',
        LogicalKeyboardKey.comma: 'Comma',
        LogicalKeyboardKey.period: 'Period',
        LogicalKeyboardKey.slash: 'Slash',
        LogicalKeyboardKey.semicolon: 'Semicolon',
        LogicalKeyboardKey.quote: 'Quote',
        LogicalKeyboardKey.bracketLeft: 'BracketLeft',
        LogicalKeyboardKey.bracketRight: 'BracketRight',
        LogicalKeyboardKey.backquote: 'Backquote',
        LogicalKeyboardKey.minus: 'Minus',
        LogicalKeyboardKey.equal: 'Equal',
        LogicalKeyboardKey.backslash: 'Backslash',
    };

    static const Set<String> modifierCodes = <String>{
        'ShiftLeft', 'ShiftRight', 'ControlLeft', 'ControlRight',
        'AltLeft', 'AltRight', 'MetaLeft', 'MetaRight', 'CapsLock',
    };

    static String? webCode(LogicalKeyboardKey key) {
        final named = _named[key];
        if (named != null) {
            return named;
        }
        final label = key.keyLabel;
        if (label.length == 1) {
            final unit = label.toLowerCase();
            final code = unit.runes.single;
            if (code >= 0x61 && code <= 0x7A) {
                return 'Key${unit.toUpperCase()}';
            }
            if (code >= 0x30 && code <= 0x39) {
                return 'Digit$unit';
            }
        }
        return null;
    }
}
