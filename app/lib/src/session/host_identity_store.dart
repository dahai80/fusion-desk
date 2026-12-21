import 'dart:convert';

import '../platform/secure_store.dart';

/// Persists the pinned host key and the reconnect resume token per host code.
/// Both values are secrets-equivalent credentials and only ever live behind
/// the platform SecureStore, never in plain preferences or logs.
final class HostIdentityStore {
    HostIdentityStore(this._store);

    static const String _hostKeyPrefix = 'fusion_desk.hostKey.';
    static const String _resumePrefix = 'fusion_desk.resume.';

    final SecureStore _store;

    Future<String?> hostKey(String code) {
        return _store.read('$_hostKeyPrefix$code');
    }

    Future<void> saveHostKey(String code, String hostKey) {
        return _store.write('$_hostKeyPrefix$code', hostKey);
    }

    Future<List<int>?> resumeToken(String code) async {
        final raw = await _store.read('$_resumePrefix$code');
        if (raw == null || raw.isEmpty) {
            return null;
        }
        return base64Decode(raw);
    }

    Future<void> saveResumeToken(String code, List<int> token) {
        return _store.write('$_resumePrefix$code', base64Encode(token));
    }

    Future<void> clearResumeToken(String code) {
        return _store.delete('$_resumePrefix$code');
    }

    Future<void> forget(String code) async {
        await _store.delete('$_hostKeyPrefix$code');
        await _store.delete('$_resumePrefix$code');
    }
}
