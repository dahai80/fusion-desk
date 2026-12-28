import 'package:flutter/material.dart';

import '../platform/update_bridge.dart';
import '../update/mobile_updates.dart';
import 'localization.dart';

/// Opened by an explicit tap in Settings or by the quiet startup check on the
/// connection page. Keep network and installation actions separate so a
/// version check never downloads or opens a package.
final class UpdateDialog extends StatefulWidget {
  const UpdateDialog({
    required this.strings,
    required this.updates,
    this.prechecked,
    super.key,
  });

  final UiStrings strings;
  final UpdateBridge updates;

  /// A result already fetched before opening (the startup check). When set,
  /// the dialog shows it without issuing another request.
  final UpdateResult? prechecked;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

final class _UpdateDialogState extends State<UpdateDialog> {
  InstalledApp? _installed;
  UpdateResult? _result;
  UpdateError? _error;
  bool _opening = false;
  bool _missingSideStore = false;
  Uri? _failedLink;

  @override
  void initState() {
    super.initState();
    final prechecked = widget.prechecked;
    if (prechecked == null) {
      _check();
    } else {
      _installed = prechecked.installed;
      _result = prechecked;
    }
  }

  Future<void> _check() async {
    if (_error != null) {
      setState(() {
        _error = null;
        _failedLink = null;
      });
    }
    try {
      final installed = await widget.updates.installed();
      if (!mounted) return;
      setState(() => _installed = installed);
      final result = await widget.updates.releases.check(installed);
      if (mounted) setState(() => _result = result);
    } on UpdateError catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  Future<void> _open({UpdatePackage? package, bool sideStore = false}) async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _failedLink = null;
    });
    final opened = package == null
        ? await widget.updates.openReleases(_result)
        : await widget.updates.openPackage(package, sideStore: sideStore);
    if (!mounted) return;
    setState(() {
      _opening = false;
      if (sideStore) {
        _missingSideStore = !opened;
      } else if (!opened) {
        _failedLink = package?.download ?? _result?.notes ?? UpdateResult.releases;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    final theme = Theme.of(context);
    final result = _result;
    final loading = result == null && _error == null;
    final platform = widget.updates.platform;
    final ios = platform == MobilePlatform.ios;
    final useSideStore = ios && !_missingSideStore;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      title: Row(children: [
        Expanded(child: Text(strings.updateTitle)),
        IconButton(
          tooltip: strings.closeLabel,
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
        ),
      ]),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_installed case final app?) ...[
              Text(strings.installedVersion(app.version, app.build),
                  style: theme.textTheme.bodyMedium),
              const SizedBox(height: 12),
            ],
            if (loading) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 12),
              Text(strings.checkingUpdates),
            ] else if (_error case final error?) ...[
              Text(switch (error) {
                UpdateError.unknownVersion => strings.updateVersionUnknown,
                UpdateError.invalidResponse => strings.updateInvalid,
                UpdateError.rateLimited => strings.updateRateLimited,
                UpdateError.unavailable => strings.updateUnavailable,
              }),
              const SizedBox(height: 16),
              FilledButton(onPressed: _opening ? null : _check, child: Text(strings.retry)),
            ] else if (result?.package case final package?) ...[
              Text(
                  strings.availableVersion(
                      package.tag, (package.bytes / 1000000).toStringAsFixed(1)),
                  style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(switch (platform) {
                MobilePlatform.android => strings.apkHint,
                MobilePlatform.ios =>
                  _missingSideStore ? strings.sideStoreUnavailable : strings.sideStoreHint,
                MobilePlatform.ohos => strings.hapHint,
              }),
              const SizedBox(height: 16),
              FilledButton(
                key: const Key('update.install'),
                onPressed: _opening ? null : () => _open(package: package, sideStore: useSideStore),
                child: Text(switch (platform) {
                  MobilePlatform.android => strings.downloadApk,
                  MobilePlatform.ios => useSideStore ? strings.openSideStore : strings.downloadIpa,
                  MobilePlatform.ohos => strings.downloadHap,
                }),
              ),
              if (useSideStore)
                TextButton(
                  onPressed: _opening ? null : () => _open(package: package),
                  child: Text(strings.downloadIpa),
                ),
            ] else if (result != null)
              Text(result.hasNewerRelease
                  ? strings.noUpdatePackage(result.latest)
                  : strings.upToDate),
            if (!loading)
              TextButton(
                onPressed: _opening ? null : () => _open(),
                child: Text(result == null ? strings.allReleases : strings.releaseNotes),
              ),
            if (_failedLink case final link?) ...[
              Text(strings.updateOpenFailed),
              SelectableText(link.toString(), style: theme.textTheme.bodySmall),
            ],
          ],
        ),
      ),
    );
  }
}
