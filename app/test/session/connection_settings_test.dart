import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/session/connection_settings.dart';

import '../support/session_fakes.dart';

void main() {
    group('ConnectionSettingsStore', () {
        test('load returns defaults when nothing is stored', () async {
            final store = ConnectionSettingsStore(FakeStore());
            final settings = await store.load();
            expect(settings.endpoint, isNull);
            expect(settings.certSha256, isEmpty);
            expect(settings.defaultCode, isEmpty);
            expect(settings.defaultPairing, isEmpty);
        });

        test('save and load round-trips all fields', () async {
            final store = ConnectionSettingsStore(FakeStore());
            await store.save(ConnectionSettings(
                endpoint: Uri.parse('https://100.64.0.2:8443'),
                certSha256: 'a' * 64,
                defaultCode: '342666',
                defaultPairing: '591973',
            ));
            final loaded = await store.load();
            expect(loaded.endpoint, Uri.parse('https://100.64.0.2:8443'));
            expect(loaded.certSha256, 'a' * 64);
            expect(loaded.defaultCode, '342666');
            expect(loaded.defaultPairing, '591973');
        });

        test('cert is normalized to lowercase', () async {
            final store = ConnectionSettingsStore(FakeStore());
            await store.save(ConnectionSettings(
                endpoint: Uri.parse('https://host:8443'),
                certSha256: 'AB' * 32,
                defaultCode: '',
                defaultPairing: '',
            ));
            final loaded = await store.load();
            expect(loaded.certSha256, 'ab' * 32);
        });

        test('password autofill is restricted to the enrolled HTTPS origin and pin', () async {
            final backing = FakeStore();
            final store = ConnectionSettingsStore(backing);
            final endpoint = Uri.parse('https://desk.example:18443');
            final pin = 'ab' * 32;
            await store.rememberPassword(endpoint, pin, 'example');
            expect(await store.readPassword(endpoint, pin.toUpperCase()), 'example');
            expect(await store.readPassword(endpoint, 'cd' * 32), isNull);
            expect(await store.readPassword(Uri.parse('https://desk.example'), pin), isNull);
            expect(await store.readPassword(Uri.parse('https://elsewhere.example:18443'), pin), isNull);
            expect(await store.readPassword(Uri.parse('http://localhost:18443'), pin), isNull);
            expect(backing.values.keys.single, isNot(contains('example')));
            await store.forgetPassword();
            expect(backing.values, isEmpty);
        });

        test('empty code and pairing are deleted, never written empty', () async {
            final backing = FakeStore();
            backing.values['settings.default_code'] = 'stale';
            final store = ConnectionSettingsStore(backing);
            await store.save(ConnectionSettings(
                endpoint: Uri.parse('https://host:8443'),
                certSha256: 'a' * 64,
                defaultCode: '',
                defaultPairing: '',
            ));
            // Some platforms reject empty secrets outright (the OHOS asset
            // store rejects a zero-length SECRET tag), so an empty value
            // must clear the key instead of writing ''.
            expect(backing.values.containsKey('settings.default_code'), isFalse);
            expect(backing.values.containsKey('settings.default_pairing'), isFalse);
        });

        test('reset deletes connection settings and the saved password', () async {
            final backing = FakeStore();
            final store = ConnectionSettingsStore(backing);
            await store.save(ConnectionSettings(
                endpoint: Uri.parse('https://host:8443'),
                certSha256: 'a' * 64,
                defaultCode: '1',
                defaultPairing: '2',
            ));
            await store.rememberPassword(Uri.parse('https://host:8443'), 'a' * 64, 'example');
            expect(backing.values, isNotEmpty);
            await store.reset();
            expect(backing.values, isEmpty);
        });

        test('corrupt stored endpoint is ignored on load', () async {
            final backing = FakeStore();
            backing.values['settings.endpoint'] = 'not a uri :::';
            final store = ConnectionSettingsStore(backing);
            final settings = await store.load();
            expect(settings.endpoint, isNull);
        });

        test('malformed stored cert is ignored on load', () async {
            final backing = FakeStore();
            backing.values['settings.web_cert_sha256'] = 'not-hex';
            final store = ConnectionSettingsStore(backing);
            final settings = await store.load();
            expect(settings.certSha256, isEmpty);
        });
    });

    group('validation', () {
        test('https endpoints are accepted', () {
            expect(validateEndpoint('https://100.64.0.2:8443'), isNull);
            expect(validateEndpoint('https://mac.local'), isNull);
        });

        test('http is allowed for loopback only', () {
            expect(validateEndpoint('http://127.0.0.1:8443'), isNull);
            expect(validateEndpoint('http://localhost'), isNull);
            expect(validateEndpoint('http://[::1]:8443'), isNull);
            expect(validateEndpoint('http://100.64.0.2:8443'), isNotNull);
        });

        test('garbage and empty endpoints are rejected', () {
            expect(validateEndpoint(''), isNotNull);
            expect(validateEndpoint('ftp://host'), isNotNull);
            expect(validateEndpoint('https://'), isNotNull);
        });

        test('cert must be 64 hex or empty', () {
            expect(validateCertSha256(''), isNull);
            expect(validateCertSha256('a' * 64), isNull);
            expect(validateCertSha256('ABCDEF' * 10 + 'ABCD'), isNull);
            expect(validateCertSha256('a' * 63), isNotNull);
            expect(validateCertSha256('g' * 64), isNotNull);
            expect(validateCertSha256('a' * 65), isNotNull);
        });
    });
}
