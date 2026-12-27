import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

enum MobilePlatform { android, ios, ohos }

/// The OS reports the installed build. Locally signed versions may differ
/// from the version in the source tree.
final class InstalledApp {
  const InstalledApp({
    required this.platform,
    required this.version,
    required this.build,
    required this.bundle,
  });

  final MobilePlatform platform;
  final String version;
  final String build;
  final String bundle;
}

enum UpdateError { unavailable, rateLimited, invalidResponse, unknownVersion }

final class UpdatePackage {
  const UpdatePackage._(this.tag, this.name, this.bytes);

  final String tag;
  final String name;
  final int bytes;

  Uri get download => Uri.https('github.com', '/dahai80/fusion-desk/releases/download/$tag/$name');
}

final class UpdateResult {
  const UpdateResult._(this.installed, this.latest, this.hasNewerRelease, this.package);

  final InstalledApp installed;
  final String latest;
  final bool hasNewerRelease;
  final UpdatePackage? package;

  static final releases = Uri.https('github.com', '/dahai80/fusion-desk/releases');
  Uri get notes =>
      Uri.https('github.com', '/dahai80/fusion-desk/releases/tag/${package?.tag ?? latest}');
}

final class _Version implements Comparable<_Version> {
  const _Version(this.parts);

  final List<int> parts;
  static final _format = RegExp(r'^v?(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})$');

  static _Version? parse(String value) {
    final match = _format.firstMatch(value);
    if (match == null) return null;
    return _Version([for (var i = 1; i <= 3; i++) int.parse(match[i]!)]);
  }

  @override
  int compareTo(_Version other) {
    for (var i = 0; i < parts.length; i++) {
      final order = parts[i].compareTo(other.parts[i]);
      if (order != 0) return order;
    }
    return 0;
  }
}

/// Authenticate GitHub with the platform's public roots. The app's global
/// HttpOverrides can trust only a private remote desktop certificate.
/// Never mutate that policy, share a client or send controller credentials.
final class _PublicNetwork extends HttpOverrides {}

final class MobileUpdates {
  MobileUpdates({http.Client Function()? client}) : _client = client ?? _newClient;

  static final feed =
      Uri.https('api.github.com', '/repos/dahai80/fusion-desk/releases', {'per_page': '30'});
  static const _maxBytes = 2 * 1024 * 1024;
  final http.Client Function() _client;

  static http.Client _newClient() => IOClient(
      _PublicNetwork().createHttpClient(null)..connectionTimeout = const Duration(seconds: 6));

  Future<UpdateResult> check(InstalledApp installed) async {
    if (_Version.parse(installed.version) == null) throw UpdateError.unknownVersion;
    http.Client? client;
    try {
      client = _client();
      final data = await _read(client).timeout(const Duration(seconds: 12));
      return select(installed, data);
    } on UpdateError {
      rethrow;
    } on FormatException {
      throw UpdateError.invalidResponse;
    } on Object {
      throw UpdateError.unavailable;
    } finally {
      client?.close();
    }
  }

  Future<List<dynamic>> _read(http.Client client) async {
    final request = http.Request('GET', feed)
      ..followRedirects = false
      ..headers.addAll({
        HttpHeaders.userAgentHeader: 'Fusion-Desk-Mobile',
        HttpHeaders.acceptHeader: 'application/vnd.github+json',
      });
    final response = await client.send(request);
    if (response.statusCode == 429 ||
        (response.statusCode == 403 && response.headers['x-ratelimit-remaining'] == '0')) {
      throw UpdateError.rateLimited;
    }
    if (response.statusCode != 200) throw UpdateError.unavailable;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > _maxBytes) throw UpdateError.invalidResponse;
      bytes.add(chunk);
    }
    final json = jsonDecode(utf8.decode(bytes.takeBytes()));
    if (json is! List) throw UpdateError.invalidResponse;
    return json;
  }

  static UpdateResult select(InstalledApp installed, List<dynamic> releases) {
    final current = _Version.parse(installed.version);
    if (current == null) throw UpdateError.unknownVersion;
    // Release dates are not version order. Desktop-only releases must not
    // hide a compatible mobile build newer than the installed one.
    final stable = <({String tag, _Version version, List<dynamic> assets})>[];
    for (final r in releases) {
      if (r is! Map || r['draft'] != false || r['prerelease'] != false) continue;
      final tag = r['tag_name'];
      final assets = r['assets'];
      if (tag is! String || assets is! List) continue;
      final version = _Version.parse(tag);
      if (version != null) stable.add((tag: tag, version: version, assets: assets));
    }
    if (stable.isEmpty) throw UpdateError.invalidResponse;
    stable.sort((a, b) => b.version.compareTo(a.version));
    final latest = stable.first;
    for (final release in stable) {
      if (release.version.compareTo(current) <= 0) break;
      final package = _package(installed, release.tag, release.assets);
      if (package != null) return UpdateResult._(installed, latest.tag, true, package);
    }
    return UpdateResult._(installed, latest.tag, latest.version.compareTo(current) > 0, null);
  }

  static UpdatePackage? _package(InstalledApp installed, String tag, List<dynamic> assets) {
    // Accept only repository package names for this exact release and OS.
    // iOS personal signatures are device-specific. SideStore re-signs the
    // unsigned IPA. HarmonyOS requires an already signed HAP.
    // Never offer a production package as an in-place update for another
    // application ID. SideStore assigns device-specific iOS identifiers.
    if (installed.platform == MobilePlatform.android && installed.bundle != 'com.fusion.desk') {
      return null;
    }
    if (installed.platform == MobilePlatform.ohos &&
        !const {'com.fusion.app', 'com.fusion.app.pr30'}.contains(installed.bundle)) {
      return null;
    }
    final version = RegExp.escape(tag.replaceFirst(RegExp(r'^v'), ''));
    final suffix = switch (installed.platform) {
      MobilePlatform.android => r'android(?:-arm64)?(?:-(?:dev-)?signed)?\.apk',
      MobilePlatform.ios => r'ios(?:-arm64)?(?:-unsigned)?\.ipa',
      MobilePlatform.ohos => installed.bundle == 'com.fusion.app.pr30'
          ? r'harmonyos(?:-arm64)?-pr30-signed\.hap'
          : r'harmonyos(?:-arm64)?-signed\.hap',
    };
    final pattern = RegExp('^fusion-desk-v?$version(?:-[0-9a-f]{7,40})?-$suffix' r'$');
    for (final asset in assets) {
      if (asset is! Map || asset['state'] != 'uploaded') continue;
      final name = asset['name'];
      final size = asset['size'];
      if (name is! String || !pattern.hasMatch(name) || size is! int || size <= 0) continue;
      final package = UpdatePackage._(tag, name, size);
      if (asset['browser_download_url'] == package.download.toString()) return package;
    }
    return null;
  }
}
