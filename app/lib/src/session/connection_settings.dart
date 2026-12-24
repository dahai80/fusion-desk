import 'package:flutter/foundation.dart';

import '../platform/secure_store.dart';

final class ConnectionSettings {
    const ConnectionSettings({
        required this.endpoint,
        required this.certSha256,
        required this.defaultCode,
        required this.defaultPairing,
        this.certDerB64 = '',
    });

    final Uri? endpoint;
    final String certSha256;
    final String defaultCode;
    final String defaultPairing;

    /// Base64 DER of the pinned leaf certificate. Empty means digest-only
    /// pinning (TOFU fallback); present means strict enforcement: the DER is
    /// installed as the only trusted certificate at handshake time. Public
    /// key material — no secrecy requirement.
    final String certDerB64;

    ConnectionSettings copyWith({
        Uri? endpoint,
        String? certSha256,
        String? defaultCode,
        String? defaultPairing,
        String? certDerB64,
    }) {
        return ConnectionSettings(
            endpoint: endpoint ?? this.endpoint,
            certSha256: certSha256 ?? this.certSha256,
            defaultCode: defaultCode ?? this.defaultCode,
            defaultPairing: defaultPairing ?? this.defaultPairing,
            certDerB64: certDerB64 ?? this.certDerB64,
        );
    }
}

final class ConnectionSettingsStore {
    ConnectionSettingsStore(this._store);

    static const endpointKey = 'settings.endpoint';
    static const certKey = 'settings.web_cert_sha256';
    static const certDerKey = 'settings.cert_der_b64';
    static const codeKey = 'settings.default_code';
    static const pairingKey = 'settings.default_pairing';

    final SecureStore _store;

    Future<ConnectionSettings> load() async {
        final rawEndpoint = await _store.read(endpointKey);
        Uri? endpoint;
        if (rawEndpoint != null && validateEndpoint(rawEndpoint) == null) {
            endpoint = Uri.parse(rawEndpoint);
        } else if (rawEndpoint != null) {
            debugPrint('settings: ignoring invalid stored endpoint');
        }
        var cert = (await _store.read(certKey) ?? '').toLowerCase();
        if (validateCertSha256(cert) != null) {
            debugPrint('settings: ignoring malformed stored certificate');
            cert = '';
        }
        return ConnectionSettings(
            endpoint: endpoint,
            certSha256: cert,
            certDerB64: await _store.read(certDerKey) ?? '',
            defaultCode: await _store.read(codeKey) ?? '',
            defaultPairing: await _store.read(pairingKey) ?? '',
        );
    }

    Future<void> save(ConnectionSettings settings) async {
        final endpointError = settings.endpoint == null
            ? null
            : validateEndpoint(settings.endpoint.toString());
        if (endpointError != null) {
            throw ArgumentError('invalid endpoint: $endpointError');
        }
        if (validateCertSha256(settings.certSha256) != null) {
            throw ArgumentError('invalid certificate fingerprint');
        }
        if (settings.endpoint != null) {
            await _store.write(endpointKey, settings.endpoint.toString());
        } else {
            await _store.delete(endpointKey);
        }
        await _store.write(certKey, settings.certSha256.toLowerCase());
        if (settings.certDerB64.isNotEmpty) {
            await _store.write(certDerKey, settings.certDerB64);
        } else {
            await _store.delete(certDerKey);
        }
        // Empty values clear the key instead of writing '': some platforms
        // reject empty secrets outright (the OHOS asset store rejects a
        // zero-length SECRET tag), and load() already treats a missing key
        // as ''.
        if (settings.defaultCode.isNotEmpty) {
            await _store.write(codeKey, settings.defaultCode);
        } else {
            await _store.delete(codeKey);
        }
        if (settings.defaultPairing.isNotEmpty) {
            await _store.write(pairingKey, settings.defaultPairing);
        } else {
            await _store.delete(pairingKey);
        }
    }

    Future<void> reset() async {
        await _store.delete(endpointKey);
        await _store.delete(certKey);
        await _store.delete(certDerKey);
        await _store.delete(codeKey);
        await _store.delete(pairingKey);
    }
}

String? validateEndpoint(String value) {
    if (value.isEmpty) {
        return 'endpoint.empty';
    }
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty) {
        return 'endpoint.malformed';
    }
    if (uri.userInfo.isNotEmpty) {
        return 'endpoint.credentials';
    }
    if (uri.scheme == 'https') {
        return null;
    }
    final loopback = uri.host == 'localhost' ||
        uri.host == '127.0.0.1' ||
        uri.host == '::1' ||
        uri.host == '[::1]';
    if (uri.scheme == 'http' && loopback) {
        return null;
    }
    return 'endpoint.tls';
}

String? validateCertSha256(String value) {
    if (value.isEmpty) {
        return null;
    }
    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value)) {
        return 'cert.malformed';
    }
    return null;
}
