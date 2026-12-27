import 'package:fusion_desk/src/update/mobile_updates.dart';

InstalledApp installed(MobilePlatform platform, {String version = '0.4.5', String? bundle}) =>
    InstalledApp(
      platform: platform,
      version: version,
      build: '405',
      bundle: bundle ?? (platform == MobilePlatform.ohos ? 'com.fusion.app' : 'com.fusion.desk'),
    );

Map<String, Object> release(String tag, [List<String> files = const []]) => {
      'tag_name': tag,
      'draft': false,
      'prerelease': false,
      'assets': files.map((name) => asset(tag, name)).toList(),
    };

Map<String, Object> asset(String tag, String name) => {
      'name': name,
      'state': 'uploaded',
      'size': 20000000,
      'browser_download_url': 'https://github.com/dahai80/fusion-desk/releases/download/$tag/$name',
    };

const apk = 'fusion-desk-0.5.0-2a37b93-android.apk';
const ipa = 'fusion-desk-v0.4.6-ios-arm64-unsigned.ipa';
const hap = 'fusion-desk-v0.4.6-harmonyos-arm64-signed.hap';
