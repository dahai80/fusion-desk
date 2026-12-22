import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/session/import_payload.dart';

void main() {
    final validLink = 'fusiondesk://connect?v=1&endpoint=https%3A%2F%2F100.64.0.2%3A8443'
        '&code=342666&cert=${'a' * 64}';

    test('parses a valid fusiondesk link', () {
        final payload = parseImportPayload(validLink);
        expect(payload.endpoint, Uri.parse('https://100.64.0.2:8443'));
        expect(payload.code, '342666');
        expect(payload.certSha256, 'a' * 64);
    });

    test('accepts bare query strings', () {
        final payload = parseImportPayload(
            'v=1&endpoint=https://mac.local:8443&code=12&cert=${'B' * 64}',
        );
        expect(payload.endpoint.host, 'mac.local');
        expect(payload.code, '12');
        expect(payload.certSha256, 'b' * 64);
    });

    test('rejects unknown version', () {
        expect(
            () => parseImportPayload(validLink.replaceFirst('v=1', 'v=2')),
            throwsFormatException,
        );
    });

    test('rejects http for non-loopback endpoints', () {
        expect(
            () => parseImportPayload(validLink.replaceFirst('https', 'http')),
            throwsFormatException,
        );
    });

    test('accepts http loopback endpoints', () {
        final payload = parseImportPayload(
            validLink.replaceFirst('https%3A%2F%2F100.64.0.2', 'http%3A%2F%2F127.0.0.1'),
        );
        expect(payload.endpoint.scheme, 'http');
    });

    test('rejects short or non-hex certs', () {
        expect(
            () => parseImportPayload(validLink.replaceFirst('a' * 64, 'a' * 63)),
            throwsFormatException,
        );
        expect(
            () => parseImportPayload(validLink.replaceFirst('a' * 64, 'z' * 64)),
            throwsFormatException,
        );
    });

    test('rejects non-digit or oversized codes', () {
        expect(
            () => parseImportPayload(validLink.replaceFirst('342666', '34a66')),
            throwsFormatException,
        );
        expect(
            () => parseImportPayload(validLink.replaceFirst('342666', '1' * 11)),
            throwsFormatException,
        );
        expect(
            () => parseImportPayload(validLink.replaceFirst('342666', '')),
            throwsFormatException,
        );
    });

    test('rejects endpoints with embedded credentials', () {
        expect(
            () => parseImportPayload(
                validLink.replaceFirst('100.64.0.2', 'user:pass@100.64.0.2'),
            ),
            throwsFormatException,
        );
    });

    test('rejects missing required keys', () {
        expect(() => parseImportPayload('v=1&code=1'), throwsFormatException);
        expect(
            () => parseImportPayload('fusiondesk://connect?code=342666'),
            throwsFormatException,
        );
    });

    test('rejects oversized input', () {
        final huge = '$validLink&pad=${'x' * 4096}';
        expect(() => parseImportPayload(huge), throwsFormatException);
    });

    test('rejects other URI schemes', () {
        expect(
            () => parseImportPayload(validLink.replaceFirst('fusiondesk:', 'https:')),
            throwsFormatException,
        );
    });

    test('bare query with percent-encoded endpoint decodes without double-encoding', () {
        final payload = parseImportPayload(
            'v=1&endpoint=https%3A%2F%2F100.64.0.2%3A8443&code=342666&cert=${'a' * 64}',
        );
        expect(payload.endpoint, Uri.parse('https://100.64.0.2:8443'));
        expect(payload.endpoint.host, '100.64.0.2');
        expect(payload.endpoint.port, 8443);
    });

    test('rejects garbage text without throwing other errors', () {
        expect(() => parseImportPayload('::::'), throwsFormatException);
        expect(() => parseImportPayload(''), throwsFormatException);
        expect(() => parseImportPayload('%'), throwsFormatException);
    });
}
