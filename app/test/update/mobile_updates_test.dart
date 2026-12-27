import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/update/mobile_updates.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/release_fixtures.dart';

void main() {
  final android = installed(MobilePlatform.android);
  final ios = installed(MobilePlatform.ios);
  final ohos = installed(MobilePlatform.ohos);
  final catalog = [
    release('v0.4.6', [
      'fusion-desk-v0.4.6-android-arm64-dev-signed.apk',
      'fusion-desk-v0.4.6-ios-arm64-personal-signed.ipa',
      'fusion-desk-v0.4.6-harmonyos-arm64-unsigned.hap',
      ipa,
    ]),
    release('v0.5.0', [apk]),
  ];

  test('uses the newest available package per OS, even after a desktop-only release', () {
    final releases = [...catalog, release('v0.10.0'), release('v0.9.1')];
    final result = MobileUpdates.select(android, releases);
    expect(result.latest, 'v0.10.0');
    expect(result.package?.name, apk);
    expect(result.notes.path, '/dahai80/fusion-desk/releases/tag/v0.5.0');
    final apple = MobileUpdates.select(ios, releases);
    expect(apple.package?.name, ipa);
    expect(apple.notes.path, '/dahai80/fusion-desk/releases/tag/v0.4.6');
    final harmony = MobileUpdates.select(ohos, releases);
    expect(harmony.package, isNull);
    expect(harmony.hasNewerRelease, isTrue);
    expect(harmony.notes.path.endsWith('/v0.10.0'), isTrue);
  });

  test('does not offer a reinstall, downgrade, draft or preview', () {
    final releases = [
      ...catalog,
      {...release('v10.0.0'), 'draft': true},
      {...release('v1.1.0'), 'prerelease': true},
      release('v1.0.0-rc.1'),
      release('v1.0.0+200'),
      release('latest'),
      null,
    ];
    for (final version in ['0.5.0', 'v0.5.1', '0.12.0']) {
      final result =
          MobileUpdates.select(installed(MobilePlatform.android, version: version), releases);
      expect(result.latest, 'v0.5.0');
      expect(result.hasNewerRelease, isFalse);
      expect(result.package, isNull);
    }
    final apple = MobileUpdates.select(installed(MobilePlatform.ios, version: '0.4.6'), releases);
    expect(apple.hasNewerRelease, isTrue);
    expect(apple.package, isNull);
  });

  test('matches the installed app ID and the signed HarmonyOS variant', () {
    const pr = 'fusion-desk-v0.4.6-harmonyos-arm64-pr30-signed.hap';
    final releases = [
      release('v0.4.6', [pr, hap])
    ];
    expect(MobileUpdates.select(ohos, releases).package?.name, hap);
    final preview = installed(MobilePlatform.ohos, bundle: 'com.fusion.app.pr30');
    expect(MobileUpdates.select(preview, releases).package?.name, pr);
    expect(
        MobileUpdates.select(preview, [
          release('v0.4.6', [hap])
        ]).package,
        isNull);
    final testHost = installed(MobilePlatform.android, bundle: 'com.fusion.desk.testhost');
    expect(MobileUpdates.select(testHost, catalog).package, isNull);
    final other = installed(MobilePlatform.ohos, bundle: 'unrelated');
    expect(MobileUpdates.select(other, releases).package, isNull);
  });

  test('rejects mismatched tags, foreign URLs, unrelated and unfinished packages', () {
    final good = asset('v0.5.0', apk);
    final url = good['browser_download_url'] as String;
    final invalid = [
      {...good, 'browser_download_url': url.replaceFirst('github.com', 'github.com.example.org')},
      {...good, 'browser_download_url': url.replaceFirst('dahai80', 'other')},
      {...good, 'browser_download_url': 'http://github.com/other/download'},
      {...good, 'browser_download_url': '$url?target=foreign'},
      {...good, 'state': 'starter'},
      {...good, 'size': 0},
      asset('v0.5.0', 'fusion-desk-0.4.9-android.apk'),
      asset('v0.5.0', 'fusion-desk-0.5.0-android-unsigned.apk'),
      asset('v0.5.0', '../$apk'),
      asset('v0.5.0', 'test.apk'),
      null,
    ];
    expect(
        MobileUpdates.select(android, [
          {...release('v0.5.0'), 'assets': invalid},
        ]).package,
        isNull);
    expect(
        MobileUpdates.select(ios, [
          release('v0.5.0', ['fusion-desk-v0.5.0-ios-arm64-personal-signed.ipa']),
        ]).package,
        isNull);
  });

  test('uses only the public GitHub endpoint with no auth or gateway headers', () async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.toString(),
          'https://api.github.com/repos/dahai80/fusion-desk/releases?per_page=30');
      expect(request.followRedirects, isFalse);
      expect(request.headers.keys.map((key) => key.toLowerCase()),
          unorderedEquals(['accept', 'user-agent']));
      expect(request.body, isEmpty);
      return http.Response(jsonEncode(catalog), 200);
    });
    final result = await MobileUpdates(client: () => client).check(android);
    expect(result.package?.name, apk);
    expect(result.package?.bytes, 20000000);
  });

  test('distinguishes unavailable, rate limited, invalid and oversize feeds', () async {
    Future<UpdateResult> check(http.Response response) =>
        MobileUpdates(client: () => MockClient((_) async => response)).check(android);
    for (final code in [302, 403, 500]) {
      await expectLater(check(http.Response('', code)), throwsA(UpdateError.unavailable));
    }
    await expectLater(check(http.Response('', 429)), throwsA(UpdateError.rateLimited));
    await expectLater(check(http.Response('', 403, headers: {'x-ratelimit-remaining': '0'})),
        throwsA(UpdateError.rateLimited));
    for (final response in ['{', '{}', '[]', '[null]', ' ' * (2 * 1024 * 1024 + 1)]) {
      await expectLater(check(http.Response(response, 200)), throwsA(UpdateError.invalidResponse));
    }
    final offline = MobileUpdates(
        client: () => MockClient((_) async => throw const SocketException('offline')));
    await expectLater(offline.check(ios), throwsA(UpdateError.unavailable));
  });

  test('a client initialization failure is retryable', () async {
    final updates = MobileUpdates(client: () => throw const SocketException('offline'));
    await expectLater(updates.check(android), throwsA(UpdateError.unavailable));
  });

  test('missing version never starts an update request', () async {
    final updates = MobileUpdates(client: () => throw StateError('unexpected request'));
    await expectLater(updates.check(installed(MobilePlatform.ios, version: 'dev')),
        throwsA(UpdateError.unknownVersion));
  });

  testWidgets('a stalled connection stops waiting after twelve seconds', (tester) async {
    final pending = Completer<http.Response>();
    final updates = MobileUpdates(client: () => MockClient((_) => pending.future));
    final done = expectLater(updates.check(android), throwsA(UpdateError.unavailable));
    await tester.pump(const Duration(seconds: 12));
    await done;
    pending.complete(http.Response('[]', 200));
    await tester.pump();
  });
}
