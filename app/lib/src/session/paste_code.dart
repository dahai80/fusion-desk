/// Parses a pasted session code the way the web console does: NFKC-style
/// digit normalization, optional whitespace/dash separators, and a 12-digit
/// "code + pairing" split. Returns null when the paste is not a usable code.
final class PastedCode {
    const PastedCode({required this.code, this.pairing});

    final String code;
    final String? pairing;
}

const String _fullwidthDigits = '０１２３４５６７８９';

PastedCode? parsePastedCode(String raw) {
    // Web parity: NFKC-style fullwidth digit folding, then strip every
    // non-digit (connection-form.ts codeDigits) so prose-wrapped codes and
    // any separator parse the same on mobile.
    final buffer = StringBuffer();
    for (final rune in raw.runes) {
        final ch = String.fromCharCode(rune);
        final fw = _fullwidthDigits.indexOf(ch);
        if (fw >= 0) {
            buffer.writeCharCode(0x30 + fw);
        } else if (rune >= 0x30 && rune <= 0x39) {
            buffer.writeCharCode(rune);
        }
    }
    final digits = buffer.toString();
    final code = RegExp(r'^[1-9]\d{5}$');
    final pairing = RegExp(r'^\d{6}$');
    if (digits.length == 12) {
        final head = digits.substring(0, 6);
        final tail = digits.substring(6);
        if (code.hasMatch(head) && pairing.hasMatch(tail)) {
            return PastedCode(code: head, pairing: tail);
        }
        return null;
    }
    if (code.hasMatch(digits)) {
        return PastedCode(code: digits);
    }
    return null;
}
