import 'dart:convert';

/// Latest remote clipboard text only: one in-memory value capped at 1 MiB of
/// UTF-8, no history, no persistence, no automatic OS write. Oversize text is
/// discarded and counted, never truncated.
final class RemoteClipboardCache {
    static const int maxUtf8Bytes = 1024 * 1024;

    String? _latest;
    int _oversizeCount = 0;

    String? get latest => _latest;

    bool get hasText => _latest != null && _latest!.isNotEmpty;

    int get oversizeCount => _oversizeCount;

    bool store(String text) {
        if (utf8.encode(text).length > maxUtf8Bytes) {
            _oversizeCount++;
            return false;
        }
        _latest = text;
        return true;
    }

    void clear() {
        _latest = null;
        _oversizeCount = 0;
    }
}
