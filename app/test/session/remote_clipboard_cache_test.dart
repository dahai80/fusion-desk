import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/session/remote_clipboard_cache.dart';

void main() {
    test('stores the latest remote text', () {
        final cache = RemoteClipboardCache();
        expect(cache.store('first'), isTrue);
        expect(cache.latest, 'first');
        expect(cache.hasText, isTrue);
    });

    test('keeps only the newest value', () {
        final cache = RemoteClipboardCache();
        cache.store('older');
        cache.store('newer');
        expect(cache.latest, 'newer');
    });

    test('replaces with same-size and smaller values', () {
        final cache = RemoteClipboardCache();
        cache.store('longer text value');
        cache.store('tiny');
        expect(cache.latest, 'tiny');
    });

    test('discards oversize text instead of truncating', () {
        final cache = RemoteClipboardCache();
        final oversize = 'a' * (RemoteClipboardCache.maxUtf8Bytes + 1);
        expect(cache.store(oversize), isFalse);
        expect(cache.hasText, isFalse);
        expect(cache.latest, isNull);
        expect(cache.oversizeCount, 1);
    });

    test('accepts text of exactly the byte limit', () {
        final cache = RemoteClipboardCache();
        final exact = 'a' * RemoteClipboardCache.maxUtf8Bytes;
        expect(cache.store(exact), isTrue);
        expect(cache.latest, exact);
        expect(cache.oversizeCount, 0);
    });

    test('byte limit counts utf-8 bytes, not code units', () {
        final cache = RemoteClipboardCache();
        final multibyte = '日' * (RemoteClipboardCache.maxUtf8Bytes ~/ 3);
        expect(utf8.encode(multibyte).length, lessThan(RemoteClipboardCache.maxUtf8Bytes));
        final crossing = '$multibyte日日';
        expect(utf8.encode(crossing).length, greaterThan(RemoteClipboardCache.maxUtf8Bytes));
        expect(cache.store(crossing), isFalse);
        expect(cache.oversizeCount, 1);
    });

    test('oversize discard keeps the previous value', () {
        final cache = RemoteClipboardCache();
        cache.store('kept');
        final oversize = 'b' * (RemoteClipboardCache.maxUtf8Bytes + 1);
        cache.store(oversize);
        expect(cache.latest, 'kept');
    });

    test('clear removes the value and availability', () {
        final cache = RemoteClipboardCache();
        cache.store('value');
        cache.clear();
        expect(cache.hasText, isFalse);
        expect(cache.latest, isNull);
    });

    test('clear resets the oversize counter', () {
        final cache = RemoteClipboardCache();
        cache.store('c' * (RemoteClipboardCache.maxUtf8Bytes + 1));
        expect(cache.oversizeCount, 1);
        cache.clear();
        expect(cache.oversizeCount, 0);
    });
}
