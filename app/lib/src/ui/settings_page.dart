import 'package:flutter/material.dart';

import '../platform/update_bridge.dart';
import '../session/connection_settings.dart';
import 'components.dart';
import 'localization.dart';
import 'theme.dart';
import 'update_dialog.dart';

/// Result of a live TLS probe against the edited endpoint: the leaf
/// digest shown to the operator plus the DER bytes enrolled for strict
/// pinning.
final class CertProbe {
    const CertProbe({required this.digest, this.derB64 = ''});

    final String digest;
    final String derB64;
}

final class SettingsPage extends StatefulWidget {
    const SettingsPage({
        required this.store,
        required this.strings,
        required this.onVerifyFingerprint,
        this.updates,
        super.key,
    });

    final ConnectionSettingsStore store;
    final UiStrings strings;
    final UpdateBridge? updates;
    final Future<CertProbe?> Function(Uri endpoint) onVerifyFingerprint;

    @override
    State<SettingsPage> createState() => _SettingsPageState();
}

final class _SettingsPageState extends State<SettingsPage> {
    late final _updates = widget.updates ?? UpdateBridge.forDevice();
    final _endpoint = TextEditingController();
    final _cert = TextEditingController();
    final _code = TextEditingController();
    final _pairing = TextEditingController();
    String? _error;
    bool _saved = false;
    bool _loaded = false;
    String _probedDer = '';
    String _probedDigest = '';

    @override
    void initState() {
        super.initState();
        _load();
    }

    Future<void> _load() async {
        final settings = await widget.store.load();
        if (!mounted) {
            return;
        }
        setState(() {
            _endpoint.text = settings.endpoint?.toString() ?? '';
            _cert.text = settings.certSha256;
            _code.text = settings.defaultCode;
            _pairing.text = settings.defaultPairing;
            _loaded = true;
        });
    }

    @override
    void dispose() {
        _endpoint.dispose();
        _cert.dispose();
        _code.dispose();
        _pairing.dispose();
        super.dispose();
    }

    Future<void> _save() async {
        final endpointError = _endpoint.text.trim().isEmpty
            ? null
            : validateEndpoint(_endpoint.text.trim());
        final certError = validateCertSha256(_cert.text.trim());
        if (endpointError != null || certError != null) {
            setState(() {
                _error = widget.strings.settingsInvalid;
                _saved = false;
            });
            return;
        }
        await widget.store.save(ConnectionSettings(
            endpoint: _endpoint.text.trim().isEmpty
                ? null
                : Uri.parse(_endpoint.text.trim()),
            certSha256: _cert.text.trim(),
            defaultCode: _code.text.trim(),
            defaultPairing: _pairing.text.trim(),
            // The probed DER enrolls only when the digest field still shows
            // the probed fingerprint; a hand-edited digest would make the
            // DER describe the wrong certificate.
            certDerB64:
                _cert.text.trim().toLowerCase() == _probedDigest
                    ? _probedDer
                    : '',
        ));
        if (!mounted) {
            return;
        }
        setState(() {
            _error = null;
            _saved = true;
        });
    }

    Future<void> _verify() async {
        final endpoint = Uri.tryParse(_endpoint.text.trim());
        if (endpoint == null) {
            return;
        }
        final probe = await widget.onVerifyFingerprint(endpoint);
        if (!mounted || probe == null) {
            return;
        }
        setState(() {
            _cert.text = probe.digest;
            _probedDer = probe.derB64;
            _probedDigest = probe.digest.toLowerCase();
        });
    }

    Future<void> _reset() async {
        final confirmed = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
                title: Text(widget.strings.settingsResetTitle),
                content: Text(widget.strings.settingsResetBody),
                actions: [
                    TextButton(
                        onPressed: () => Navigator.of(dialogContext).pop(false),
                        child: Text(widget.strings.closeLabel),
                    ),
                    TextButton(
                        key: const Key('settings.resetConfirm'),
                        onPressed: () => Navigator.of(dialogContext).pop(true),
                        child: Text(
                            widget.strings.settingsResetTitle,
                            style: TextStyle(
                                color: FusionColors.destructive(
                                    Theme.of(dialogContext).brightness,
                                ),
                            ),
                        ),
                    ),
                ],
            ),
        );
        if (confirmed != true) {
            return;
        }
        await widget.store.reset();
        if (!mounted) {
            return;
        }
        setState(() {
            _endpoint.clear();
            _cert.clear();
            _code.clear();
            _pairing.clear();
            _saved = false;
            _error = null;
        });
    }

    @override
    Widget build(BuildContext context) {
        final strings = widget.strings;
        return Scaffold(
            appBar: AppBar(title: Text(strings.settingsTitle)),
            body: SafeArea(
                child: _loaded
                    ? ListView(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        children: [
                            if (_updates case final updates?) ...[
                                GroupedCard(children: [
                                    SettingsRow(
                                        rowKey: const Key('settings.checkUpdates'),
                                        label: strings.checkUpdates,
                                        leading: Icon(Icons.system_update_alt,
                                            color: Theme.of(context).colorScheme.primary),
                                        onTap: () => showDialog<void>(
                                            context: context,
                                            builder: (_) => UpdateDialog(
                                                strings: strings, updates: updates,
                                            ),
                                        ),
                                    ),
                                ]),
                                const SizedBox(height: 16),
                            ],
                            GroupedCard(
                                title: strings.settingsServerGroup,
                                children: [
                                    FieldRow(
                                        fieldKey: const Key('settings.endpoint'),
                                        controller: _endpoint,
                                        label: strings.settingsEndpoint,
                                        semanticsLabel: strings.settingsEndpoint,
                                        keyboardType: TextInputType.url,
                                    ),
                                    FieldRow(
                                        fieldKey: const Key('settings.cert'),
                                        controller: _cert,
                                        label: strings.settingsCert,
                                        semanticsLabel: strings.settingsCert,
                                    ),
                                ],
                            ),
                            PrimaryButton(
                                buttonKey: const Key('settings.verify'),
                                label: strings.settingsVerify,
                                onPressed: _verify,
                            ),
                            const SizedBox(height: 16),
                            GroupedCard(
                                title: strings.settingsSessionGroup,
                                children: [
                                    FieldRow(
                                        fieldKey: const Key('settings.code'),
                                        controller: _code,
                                        label: strings.settingsDefaultCode,
                                        semanticsLabel: strings.settingsDefaultCode,
                                        keyboardType: TextInputType.number,
                                    ),
                                    FieldRow(
                                        fieldKey: const Key('settings.pairing'),
                                        controller: _pairing,
                                        label: strings.settingsDefaultPairing,
                                        semanticsLabel: strings.settingsDefaultPairing,
                                        keyboardType: TextInputType.number,
                                    ),
                                ],
                            ),
                            if (_error != null)
                                Padding(
                                    key: const Key('settings.error'),
                                    padding: const EdgeInsets.all(16),
                                    child: Text(
                                        _error!,
                                        style: TextStyle(
                                            color: FusionColors.destructive(
                                                Theme.of(context).brightness,
                                            ),
                                        ),
                                    ),
                                ),
                            if (_saved)
                                Padding(
                                    key: const Key('settings.saved'),
                                    padding: const EdgeInsets.all(16),
                                    child: StatusPill(
                                        text: strings.settingsSaved,
                                        semanticsLabel: strings.settingsSaved,
                                    ),
                                ),
                            PrimaryButton(
                                buttonKey: const Key('settings.save'),
                                label: strings.settingsSave,
                                onPressed: _save,
                            ),
                            const SizedBox(height: 16),
                            GroupedCard(
                                children: [
                                    InkWell(
                                        key: const Key('settings.reset'),
                                        onTap: _reset,
                                        child: ConstrainedBox(
                                            constraints: const BoxConstraints(minHeight: 44),
                                            child: Center(
                                                child: Text(
                                                    strings.settingsResetTitle,
                                                    style: TextStyle(
                                                        color: FusionColors.destructive(
                                                            Theme.of(context).brightness,
                                                        ),
                                                    ),
                                                ),
                                            ),
                                        ),
                                    ),
                                ],
                            ),
                        ],
                    )
                    : const Center(child: CircularProgressIndicator()),
            ),
        );
    }
}
