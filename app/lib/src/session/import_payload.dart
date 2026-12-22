import 'package:flutter/foundation.dart';

import 'connection_settings.dart';

String _encodeEndpointValue(String query) {
    return query.replaceAllMapped(
        RegExp(r'endpoint=([^&]*)'),
        (match) {
            final raw = match[1]!;
            // A bare-query endpoint may arrive already percent-encoded (copied
            // from the QR link) or raw. Decode first, then re-encode exactly
            // once, so encoded values are not double-encoded.
            final decoded = Uri.decodeQueryComponent(raw);
            return 'endpoint=${Uri.encodeQueryComponent(decoded)}';
        },
    );
}

final class ImportPayload {
    const ImportPayload({
        required this.endpoint,
        required this.code,
        required this.certSha256,
    });

    final Uri endpoint;
    final String code;
    final String certSha256;
}

ImportPayload parseImportPayload(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty || trimmed.length > 2048) {
        debugPrint('import: rejected (length)');
        throw const FormatException('import payload is empty or too large');
    }
    final Map<String, String> params;
    try {
        if (trimmed.startsWith('fusiondesk://')) {
            final uri = Uri.parse(trimmed);
            if (uri.scheme != 'fusiondesk' || uri.host != 'connect') {
                throw const FormatException('unsupported import URI');
            }
            params = uri.queryParameters;
        } else if (trimmed.contains('://') && !trimmed.startsWith('v=')) {
            throw const FormatException('unsupported import scheme');
        } else {
            params = Uri.splitQueryString(_encodeEndpointValue(trimmed));
        }
    } on FormatException {
        debugPrint('import: rejected (URI parse)');
        rethrow;
    } on ArgumentError {
        debugPrint('import: rejected (malformed encoding)');
        throw const FormatException('malformed import encoding');
    }
    if (params['v'] != '1') {
        debugPrint('import: rejected (version)');
        throw const FormatException('unsupported import version');
    }
    final endpointText = params['endpoint'];
    if (endpointText == null || validateEndpoint(endpointText) != null) {
        debugPrint('import: rejected (endpoint)');
        throw const FormatException('invalid import endpoint');
    }
    final code = params['code'];
    if (code == null || !RegExp(r'^[0-9]{1,10}$').hasMatch(code)) {
        debugPrint('import: rejected (code)');
        throw const FormatException('invalid import session code');
    }
    final cert = params['cert'];
    if (cert == null || validateCertSha256(cert) != null || cert.isEmpty) {
        debugPrint('import: rejected (cert)');
        throw const FormatException('invalid import certificate fingerprint');
    }
    return ImportPayload(
        endpoint: Uri.parse(endpointText),
        code: code,
        certSha256: cert.toLowerCase(),
    );
}
