import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/session/paste_code.dart';

void main() {
    test('splits a 12-digit paste into code and pairing', () {
        final parsed = parsePastedCode('123456789012');
        expect(parsed, isNotNull);
        expect(parsed!.code, '123456');
        expect(parsed.pairing, '789012');
    });

    test('normalizes fullwidth digits and separators', () {
        final parsed = parsePastedCode('１２３４５６－７８９０１２');
        expect(parsed, isNotNull);
        expect(parsed!.code, '123456');
        expect(parsed.pairing, '789012');
    });

    test('accepts a bare six-digit code', () {
        final parsed = parsePastedCode(' 342666 ');
        expect(parsed, isNotNull);
        expect(parsed!.code, '342666');
        expect(parsed.pairing, isNull);
    });

    test('rejects junk, leading-zero codes, and wrong lengths', () {
        expect(parsePastedCode('hello'), isNull);
        expect(parsePastedCode('023456'), isNull);
        expect(parsePastedCode('12345'), isNull);
        expect(parsePastedCode('1234567'), isNull);
        expect(parsePastedCode('1234567890123'), isNull);
        expect(parsePastedCode('123456abc123'), isNull);
    });
}
