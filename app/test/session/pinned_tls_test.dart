import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/session/pinned_tls.dart';

final class FakeCert implements X509Certificate {
    FakeCert(this.derBytes);

    final Uint8List derBytes;

    @override
    Uint8List get der => derBytes;

    String get sha256Hex => sha256.convert(derBytes).toString();

    @override
    String get pem => '';

    @override
    Uint8List get sha1 => Uint8List(0);

    @override
    String get subject => '';

    @override
    String get issuer => '';

    @override
    DateTime get startValidity => DateTime.utc(2026);

    @override
    DateTime get endValidity => DateTime.utc(2027);
}

void main() {
    Uint8List derFor(int seed) => Uint8List.fromList(List<int>.generate(64, (i) => (i + seed) % 256));
    String hexFor(int seed) => sha256.convert(derFor(seed)).toString();

    group('digest-only mode (no DER enrolled)', () {
        test('accepts a certificate whose digest matches the pin', () {
            final overrides = pinnedTlsOverrides(digest: hexFor(1));
            expect(overrides.strict, isFalse);
            expect(overrides.verifyPeer(FakeCert(derFor(1))), isTrue);
        });

        test('rejects a certificate with a different digest', () {
            final overrides = pinnedTlsOverrides(digest: hexFor(1));
            expect(overrides.verifyPeer(FakeCert(derFor(2))), isFalse);
        });
    });

    group('strict mode (DER enrolled)', () {
        test('rejects every untrusted certificate even with a matching digest', () {
            final derB64 = base64Encode(derFor(3));
            final overrides = pinnedTlsOverrides(digest: hexFor(3), derB64: derB64);
            expect(overrides.strict, isTrue);
            // Matching digest alone does not pass: strict mode accepts only
            // certificates the pinned trust store already validated.
            expect(overrides.verifyPeer(FakeCert(derFor(3))), isFalse);
        });

        test('malformed DER falls back to digest mode instead of throwing', () {
            final overrides = pinnedTlsOverrides(
                digest: hexFor(1),
                derB64: 'not-base64!!!',
            );
            expect(overrides.strict, isFalse);
            expect(overrides.verifyPeer(FakeCert(derFor(1))), isTrue);
        });
    });
}
