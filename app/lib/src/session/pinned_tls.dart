import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'lan_route.dart';

/// TLS pinning for the controller's HTTPS/WSS traffic.
///
/// Two modes:
/// - Strict (a DER was enrolled): the pinned leaf certificate is installed
///   as the ONLY trusted certificate on the client context, so platform
///   trust validation itself enforces the pin. A CA-valid certificate for
///   a different identity fails the handshake — [verifyPeer] accepts
///   nothing in this mode.
/// - Digest-only fallback (no DER, e.g. QR/deep-link import): legacy
///   behavior, pin checked only when platform trust already failed. A
///   CA-valid certificate with the wrong identity passes in this mode;
///   the UI labels it and re-enrollment closes the gap.
final class PinnedTlsOverrides extends HttpOverrides {
    PinnedTlsOverrides({required String digest, this.derB64 = ''})
        : digest = digest.toLowerCase();

    final String digest;

    /// Base64 DER of the pinned leaf certificate; empty selects the
    /// digest-only fallback.
    final String derB64;

    Uint8List? _decodedDer() {
        if (derB64.isEmpty) {
            return null;
        }
        try {
            final der = base64Decode(derB64);
            return der.isEmpty ? null : der;
        } on FormatException {
            debugPrint('tls: stored DER is malformed, falling back to digest pin');
            return null;
        }
    }

    /// True when the strict DER trust store is active.
    bool get strict => _decodedDer() != null;

    /// Trust decision for the handshake peer. In strict mode the trust store
    /// already rejected anything but the pinned certificate, so this accepts
    /// nothing. In digest mode this replicates the legacy first-use pin.
    bool verifyPeer(X509Certificate cert) {
        if (strict) {
            debugPrint('tls: untrusted peer rejected by strict pin');
            return false;
        }
        final actual = sha256.convert(cert.der).toString();
        final matches = actual == digest;
        if (!matches) {
            debugPrint('tls: digest pin mismatch');
        }
        return matches;
    }

    @override
    HttpClient createHttpClient(SecurityContext? context) {
        final der = _decodedDer();
        if (der != null) {
            final pinnedContext = SecurityContext();
            pinnedContext.setTrustedCertificatesBytes(der);
            final client = HttpClient(context: pinnedContext);
            client.badCertificateCallback = (cert, host, port) => verifyPeer(cert);
            return LanRoute.current.configure(client);
        }
        final client = super.createHttpClient(context);
        client.badCertificateCallback = (cert, host, port) => verifyPeer(cert);
        return LanRoute.current.configure(client);
    }
}

PinnedTlsOverrides pinnedTlsOverrides({
    required String digest,
    String derB64 = '',
}) {
    return PinnedTlsOverrides(digest: digest, derB64: derB64);
}
