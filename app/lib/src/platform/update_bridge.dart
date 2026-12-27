import 'dart:io';

import 'package:flutter/services.dart';

import '../update/mobile_updates.dart';

/// Version metadata comes from the installed bundle, including builds
/// re-signed or versioned independently of pubspec.yaml.
final class UpdateBridge {
  UpdateBridge(this.platform, {MobileUpdates? releases}) : releases = releases ?? MobileUpdates();

  final MobilePlatform platform;
  final MobileUpdates releases;
  static const _channel = MethodChannel('fusion.desk/lifecycle');

  static UpdateBridge? forDevice() => switch (Platform.operatingSystem) {
        'android' => UpdateBridge(MobilePlatform.android),
        'ios' => UpdateBridge(MobilePlatform.ios),
        'ohos' => UpdateBridge(MobilePlatform.ohos),
        _ => null,
      };

  Future<InstalledApp> installed() async {
    try {
      final info = await _channel
          .invokeMapMethod<String, String>('appVersion')
          .timeout(const Duration(seconds: 3));
      final version = info?['version'];
      final build = info?['build'];
      final bundle = info?['bundle'];
      if (version == null ||
          version.isEmpty ||
          build == null ||
          build.isEmpty ||
          bundle == null ||
          bundle.isEmpty) {
        throw UpdateError.unknownVersion;
      }
      return InstalledApp(platform: platform, version: version, build: build, bundle: bundle);
    } on Object {
      throw UpdateError.unknownVersion;
    }
  }

  Future<bool> openReleases(UpdateResult? result) => _open(result?.notes ?? UpdateResult.releases);

  Future<bool> openPackage(UpdatePackage package, {bool sideStore = false}) =>
      _open(package.download, sideStore: sideStore);

  // Accept only URIs built by the release selector. The native side also
  // restricts the destination before handing it to the operating system.
  Future<bool> _open(Uri uri, {bool sideStore = false}) async {
    if (sideStore && (platform != MobilePlatform.ios || !uri.path.endsWith('.ipa'))) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('openUpdate', {
            'url': uri.toString(),
            'sideStore': sideStore,
          }).timeout(const Duration(seconds: 10)) ??
          false;
    } on Object {
      return false;
    }
  }
}
