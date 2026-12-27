import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/platform/update_bridge.dart';
import 'package:fusion_desk/src/session/connection_settings.dart';
import 'package:fusion_desk/src/ui/localization.dart';
import 'package:fusion_desk/src/ui/settings_page.dart';
import 'package:fusion_desk/src/ui/theme.dart';
import 'package:fusion_desk/src/update/mobile_updates.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/release_fixtures.dart';
import '../support/session_fakes.dart';

void main() {
  const channel = MethodChannel('fusion.desk/lifecycle');
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final check = find.byKey(const Key('settings.checkUpdates'));
  final install = find.byKey(const Key('update.install'));
  final calls = <MethodCall>[];
  var checks = 0;

  setUp(() {
    calls.clear();
    checks = 0;
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> settings(
    WidgetTester tester,
    MobilePlatform platform, {
    UiLocale locale = UiLocale.en,
    String version = '0.4.5',
    Future<http.Response> Function()? reply,
    Future<bool> Function(MethodCall call)? open,
    List<dynamic>? catalog,
  }) async {
    final app = installed(platform, version: version);
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'appVersion') {
        return {'version': version, 'build': app.build, 'bundle': app.bundle};
      }
      if (call.method != 'openUpdate') throw MissingPluginException();
      return open == null ? true : await open(call);
    });
    final updates = MobileUpdates(
        client: () => MockClient((_) async {
              checks++;
              if (reply != null) return reply();
              return http.Response(
                  jsonEncode(catalog ??
                      [
                        release('v0.5.0', [apk]),
                        release('v0.4.6', [ipa, hap]),
                      ]),
                  200);
            }));
    await tester.pumpWidget(MaterialApp(
      theme: fusionTheme(Brightness.light),
      home: SettingsPage(
        store: ConnectionSettingsStore(FakeStore()),
        strings: UiStrings(locale),
        onVerifyFingerprint: (_) async => null,
        updates: UpdateBridge(platform, releases: updates),
      ),
    ));
    await tester.pumpAndSettle();
    expect(check, findsOneWidget);
    expect(checks, 0);
    expect(calls, isEmpty);
  }

  Future<void> start(WidgetTester tester) async {
    await tester.tap(check);
    await tester.pumpAndSettle();
    expect(calls.single.method, 'appVersion');
  }

  testWidgets('Android check and download are separate and leave unsaved edits alone',
      (tester) async {
    await settings(tester, MobilePlatform.android);
    await tester.enterText(find.byKey(const Key('settings.endpoint')), 'https://example.org');
    await start(tester);
    expect(checks, 1);
    expect(find.text('Installed 0.4.5 (405)'), findsOneWidget);
    expect(find.text('Update to v0.5.0 · 20.0 MB'), findsOneWidget);
    expect(find.text('Download APK'), findsOneWidget);
    await tester.tap(install);
    await tester.pumpAndSettle();
    expect(calls.last.method, 'openUpdate');
    expect(calls.last.arguments, {
      'url': 'https://github.com/dahai80/fusion-desk/releases/download/v0.5.0/$apk',
      'sideStore': false,
    });
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('https://example.org'), findsOneWidget);
  });

  testWidgets('SideStore failure offers a separate IPA download without automatic fallback',
      (tester) async {
    await settings(tester, MobilePlatform.ios,
        locale: UiLocale.zh, open: (call) async => call.arguments['sideStore'] != true);
    expect(find.text('检查更新'), findsOneWidget);
    await start(tester);
    await tester.tap(install);
    await tester.pumpAndSettle();
    expect(calls, hasLength(2));
    const url = 'https://github.com/dahai80/fusion-desk/releases/download/v0.4.6/$ipa';
    expect(calls.last.arguments, {'url': url, 'sideStore': true});
    expect(find.textContaining('无法打开 SideStore'), findsOneWidget);
    expect(find.text('下载 IPA'), findsOneWidget);
    await tester.tap(install);
    await tester.pumpAndSettle();
    expect(calls.last.arguments, {'url': url, 'sideStore': false});
    await tester.tap(find.text('查看发布说明'));
    await tester.pumpAndSettle();
    expect(
        calls.last.arguments['url'], 'https://github.com/dahai80/fusion-desk/releases/tag/v0.4.6');
  });

  testWidgets('HarmonyOS opens only the selected signed HAP', (tester) async {
    await settings(tester, MobilePlatform.ohos);
    await start(tester);
    expect(find.text('Download signed HAP'), findsOneWidget);
    await tester.tap(install);
    await tester.pumpAndSettle();
    expect(calls.last.arguments['url'],
        'https://github.com/dahai80/fusion-desk/releases/download/v0.4.6/$hap');
  });

  testWidgets('a desktop-only release does not get an install button', (tester) async {
    await settings(tester, MobilePlatform.ios, version: '0.4.6');
    await start(tester);
    expect(find.textContaining('No compatible update'), findsOneWidget);
    expect(install, findsNothing);
  });

  testWidgets('a newer local version is never offered a downgrade', (tester) async {
    await settings(tester, MobilePlatform.android, version: '0.6.0');
    await start(tester);
    expect(find.text('No newer stable version.'), findsOneWidget);
    expect(install, findsNothing);
  });

  testWidgets('missing installed metadata fails closed before the HTTP request', (tester) async {
    await settings(tester, MobilePlatform.ios, version: '');
    await start(tester);
    expect(checks, 0);
    expect(find.text('Could not read the installed version.'), findsOneWidget);
    expect(install, findsNothing);
  });

  testWidgets('rate-limited request can retry and browser failure leaves a copyable link',
      (tester) async {
    await settings(tester, MobilePlatform.android,
        reply: () async => checks == 1
            ? http.Response('', 429)
            : http.Response(
                jsonEncode([
                  release('v0.5.0', [apk])
                ]),
                200),
        open: (_) async => false);
    await start(tester);
    expect(find.textContaining('limited requests'), findsOneWidget);
    await tester.tap(find.text('GitHub releases'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsOneWidget);
    expect(calls.last.arguments['url'], UpdateResult.releases.toString());
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(checks, 2);
    expect(find.byType(SelectableText), findsNothing);
    expect(install, findsOneWidget);
  });

  testWidgets('dismissal during a pending check never opens another app', (tester) async {
    final pending = Completer<http.Response>();
    await settings(tester, MobilePlatform.android, reply: () => pending.future);
    await tester.tap(check);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    pending.complete(http.Response(
        jsonEncode([
          release('v0.5.0', [apk])
        ]),
        200));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(calls.single.method, 'appVersion');
  });

  testWidgets('rapid taps open just one package even on a small screen', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final opening = Completer<bool>();
    await settings(tester, MobilePlatform.ios, open: (_) => opening.future);
    await start(tester);
    await tester.ensureVisible(install);
    await tester.pumpAndSettle();
    await tester.tap(install);
    await tester.tap(install);
    expect(calls, hasLength(2));
    opening.complete(true);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
