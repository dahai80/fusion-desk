import 'dart:async';

import 'package:flutter/material.dart';

import '../auth/native_auth_models.dart';
import '../session/connection_settings.dart';
import '../session/paste_code.dart';
import '../session/session_coordinator.dart';
import '../platform/paste_text.dart';
import '../platform/update_bridge.dart';
import '../session/session_models.dart';
import '../update/mobile_updates.dart';
import 'components.dart';
import 'localization.dart';
import 'theme.dart';
import 'update_dialog.dart';

/// Login and connect flow in an iOS grouped-list layout: SERVER card with
/// gateway and trust, SESSION card with password/code, IMPORT card with the
/// one-tap QR and paste entry points. The page observes the shared
/// [SessionCoordinator] and never talks to the transport itself.
final class ConnectionPage extends StatefulWidget {
    // Not const: the injectable clock initializer is not potentially constant.
    // ignore: prefer_const_constructors_in_immutables
    ConnectionPage({
        required this.strings,
        required this.coordinator,
        required this.endpoint,
        required this.onLogin,
        this.session,
        this.settings,
        this.settingsStore,
        this.onHostKeyRecovery,
        this.onConnected,
        this.onReopenSession,
        this.onOpenSettings,
        this.onScanQr,
        this.onImportText,
        this.updates,
        DateTime Function()? now,
        super.key,
    }) : _now = now ?? DateTime.now;

    final UiStrings strings;
    final SessionCoordinator coordinator;
    final Uri endpoint;
    final AuthSession? session;
    final ConnectionSettings? settings;
    final ConnectionSettingsStore? settingsStore;
    final Future<AuthSession> Function(String password) onLogin;
    final void Function()? onHostKeyRecovery;
    final void Function(SessionConnected state)? onConnected;
    final void Function()? onReopenSession;
    final void Function()? onOpenSettings;
    final void Function()? onScanQr;
    final Future<void> Function(String text)? onImportText;

    /// Injectable update checks for tests; null resolves the real device
    /// bridge (null itself on desktop platforms, which never auto-check).
    final UpdateBridge? updates;
    final DateTime Function() _now;

    @override
    State<ConnectionPage> createState() => _ConnectionPageState();
}

final class _ConnectionPageState extends State<ConnectionPage> {
    final _password = TextEditingController();
    final _code = TextEditingController();
    final _pairing = TextEditingController();
    final _import = TextEditingController();
    AuthSession? _session;
    String? _loginError;
    String? _connectCode;
    String? _pasteError;
    bool _pasting = false;
    String? _importError;
    bool _connecting = false;
    bool _loggingIn = false;
    bool _rememberPassword = false;
    bool _forgettingPassword = false;
    int _passwordRevision = 0;
    bool _connectedHandedOff = false;
    bool _updatePrompted = false;
    StreamSubscription<SessionViewState>? _stateSubscription;

    String get _pin => widget.settings?.certSha256 ?? '';
    bool get _canRemember => widget.settingsStore != null && widget.endpoint.scheme == 'https';

    bool get _needsLogin {
        final session = _session ?? widget.session;
        return session == null || session.isExpired(widget._now());
    }

    bool get _endpointConfigured =>
        (widget.settings?.endpoint ?? widget.endpoint).host.isNotEmpty &&
        widget.settings?.endpoint != null;

    bool _showImportedToast = false;

    @override
    void initState() {
        super.initState();
        _code.text = widget.settings?.defaultCode ?? '';
        _pairing.text = widget.settings?.defaultPairing ?? '';
        _password.addListener(() => _passwordRevision++);
        _code.addListener(_refresh);
        _subscribeToStates();
        unawaited(_restorePassword());
        unawaited(_autoCheckUpdate());
    }

    /// One quiet release check per launch, after the page settles. A newer
    /// release opens the same dialog as the Settings check; anything else —
    /// up to date, desktop platform, no bridge, any failure — stays silent so
    /// the check can never block or scare a sign-in.
    Future<void> _autoCheckUpdate() async {
        final updates = widget.updates ?? UpdateBridge.forDevice();
        if (updates == null) return;
        await Future<void>.delayed(const Duration(seconds: 4));
        if (!mounted || _updatePrompted) return;
        _updatePrompted = true;
        try {
            final installed = await updates.installed();
            final result = await updates.releases.check(installed);
            if (!mounted || !result.hasNewerRelease) return;
            await showDialog<void>(
                context: context,
                builder: (_) => UpdateDialog(
                    strings: widget.strings,
                    updates: updates,
                    prechecked: result,
                ),
            );
        } on UpdateError catch (error) {
            debugPrint('update: automatic check skipped ($error)');
        } on Object catch (error) {
            debugPrint('update: automatic check failed ($error)');
        }
    }

    Future<void> _restorePassword() async {
        if (!_canRemember || !_needsLogin || _password.text.isNotEmpty) return;
        final revision = _passwordRevision;
        final endpoint = widget.endpoint;
        final pin = _pin;
        try {
            final saved = await widget.settingsStore!.readPassword(endpoint, pin);
            if (!mounted || revision != _passwordRevision || saved == null ||
                endpoint != widget.endpoint || pin != _pin || !_needsLogin) {
                return;
            }
            _password.text = saved;
            setState(() => _rememberPassword = true);
        } on Object {
            // An unavailable Keychain must not prevent manual sign-in.
            debugPrint('login: saved password unavailable');
        }
    }

    void _showStorageError() {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(widget.strings.passwordStoreError)),
        );
    }

    Future<void> _toggleRemember(bool enabled) async {
        _passwordRevision++;
        setState(() {
            _rememberPassword = enabled;
            _forgettingPassword = !enabled;
        });
        if (enabled) return;
        try {
            await widget.settingsStore!.forgetPassword();
        } on Object {
            if (!mounted) return;
            setState(() => _rememberPassword = true);
            _showStorageError();
        } finally {
            if (mounted) setState(() => _forgettingPassword = false);
        }
    }

    @override
    void didUpdateWidget(covariant ConnectionPage oldWidget) {
        super.didUpdateWidget(oldWidget);
        final oldCode = oldWidget.settings?.defaultCode ?? '';
        final newCode = widget.settings?.defaultCode ?? '';
        // A fresh import changes the persisted default code. Adopt it in the
        // visible field, clear any stale password, and surface the toast so a
        // returning user knows to enter their password for the new endpoint.
        if (newCode.isNotEmpty && newCode != oldCode && _code.text != newCode) {
            _code.text = newCode;
            _password.clear();
            _showImportedToast = true;
        }
        final newPairing = widget.settings?.defaultPairing ?? '';
        if (_pairing.text.isEmpty && newPairing.isNotEmpty) {
            _pairing.text = newPairing;
        }
        if (oldWidget.coordinator != widget.coordinator) {
            unawaited(_stateSubscription?.cancel());
            _connectedHandedOff = false;
            _subscribeToStates();
        }
        // SessionIdle can arrive before the controller drops its copy of the session.
        if (oldWidget.session != null && widget.session == null && _session == null) {
            unawaited(_restorePassword());
        }
    }

    void _subscribeToStates() {
        _stateSubscription = widget.coordinator.states.listen((state) {
            final inFlight =
                state is SessionConnecting ||
                state is SessionReconnecting ||
                state is SessionWaitingForHost;
            if (_connecting && !inFlight && mounted) {
                setState(() {
                    _connecting = false;
                });
            }
            // The connection page stays mounted under the session page, so a
            // finished session must re-arm the handoff for the next connect.
            // Transient states while the session page is up must not re-arm,
            // or auto-reconnect would push a second session page.
            if (state is SessionEnded ||
                state is SessionIdle ||
                state is SessionFailed ||
                state is SessionHostKeyChanged) {
                _connectedHandedOff = false;
            }
            // The page stays mounted across logout. Sign-in cleared its
            // password field, so restore from secure storage as on startup.
            if (state is SessionIdle && mounted && _session != null) {
                setState(() {
                    _session = null;
                    _loginError = null;
                });
                unawaited(_restorePassword());
            }
            if (state is! SessionConnected || _connectedHandedOff) {
                return;
            }
            _connectedHandedOff = true;
            debugPrint('connection: handing off connected session');
            widget.onConnected?.call(state);
        });
    }

    void _refresh() {
        if (mounted) {
            setState(() {});
        }
    }

    @override
    void dispose() {
        _password.dispose();
        _code.dispose();
        _pairing.dispose();
        _import.dispose();
        unawaited(_stateSubscription?.cancel());
        super.dispose();
    }

    Future<void> _login() async {
        if (_loggingIn || _forgettingPassword) {
            return;
        }
        _passwordRevision++;
        final password = _password.text;
        final endpoint = widget.endpoint;
        final pin = _pin;
        FocusScope.of(context).unfocus();
        setState(() {
            _loggingIn = true;
            _loginError = null;
        });
        try {
            final session = await widget.onLogin(password);
            if (!mounted || endpoint != widget.endpoint || pin != _pin) {
                return;
            }
            if (_rememberPassword && _canRemember && session.endpoint.origin == endpoint.origin) {
                try {
                    await widget.settingsStore!.rememberPassword(endpoint, pin, password);
                } on Object {
                    if (mounted) _showStorageError();
                }
            }
            if (!mounted) return;
            _password.clear();
            setState(() {
                _session = session;
            });
        } on AuthFailure catch (failure) {
            if (!mounted || endpoint != widget.endpoint || pin != _pin) {
                return;
            }
            setState(() {
                _loginError = widget.strings.loginError(failure.category);
            });
        } finally {
            if (mounted) {
                setState(() {
                    _loggingIn = false;
                });
            }
        }
    }

    static final RegExp _codePattern = RegExp(r'^[1-9]\d{5}$');

    bool get _codeFormatValid => _codePattern.hasMatch(_code.text.trim());

    Future<void> _pasteCode() async {
        String? text;
        try {
            final data = await readPasteText();
            text = data?.text;
        } on Object {
            // Never log clipboard content; only record the read failure.
            debugPrint('connection: clipboard read failed');
        }
        final parsed = parsePastedCode(text ?? '');
        if (!mounted) {
            return;
        }
        if (parsed == null) {
            setState(() {
                _pasteError = widget.strings.pasteCodeInvalid;
            });
            return;
        }
        setState(() {
            _pasteError = null;
            _code.text = parsed.code;
            if (parsed.pairing != null) {
                _pairing.text = parsed.pairing!;
            }
        });
    }

    void _connect() {
        FocusScope.of(context).unfocus();
        _connectCode = _code.text.trim();
        setState(() {
            _connecting = true;
            _showImportedToast = false;
        });
        unawaited(widget.coordinator.connect(_connectCode!));
    }

    void _pair() {
        // Fall back to the persisted default pairing code when the field is
        // empty, so a one-tap import that carries a pairing code still works.
        final pairing = _pairing.text.isNotEmpty
            ? _pairing.text
            : (widget.settings?.defaultPairing ?? '');
        unawaited(
            widget.coordinator.connect(_connectCode ?? _code.text, pairing: pairing),
        );
    }

    void _retry() {
        if (_connectCode != null) {
            unawaited(widget.coordinator.connect(_connectCode!));
        }
    }

    Future<void> _submitImport() async {
        final handler = widget.onImportText;
        if (handler == null) {
            return;
        }
        final text = _import.text;
        try {
            await handler(text);
            if (!mounted) {
                return;
            }
            setState(() {
                _pasting = false;
                _import.clear();
                _importError = null;
            });
        } on FormatException {
            if (!mounted) {
                return;
            }
            setState(() {
                _importError = widget.strings.importInvalid;
            });
        }
    }

    @override
    Widget build(BuildContext context) {
        final strings = widget.strings;
        final brightness = Theme.of(context).brightness;
        final endpoint = widget.settings?.endpoint ?? widget.endpoint;
        final configured = widget.settings?.endpoint != null;
        return Scaffold(
            backgroundColor: FusionColors.background(brightness),
            appBar: AppBar(
                title: Text(strings.appTitle),
                actions: [
                    IconButton(
                        key: const Key('connection.settings'),
                        icon: const Icon(Icons.settings_outlined),
                        onPressed: _loggingIn ? null : widget.onOpenSettings,
                    ),
                ],
            ),
            body: SafeArea(
                child: Center(
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 480),
                        child: SingleChildScrollView(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                    if (_connectedHandedOff)
                                        Padding(
                                            padding: const EdgeInsets.only(
                                                bottom: 16,
                                                left: 16,
                                                right: 16,
                                            ),
                                            child: OutlinedButton.icon(
                                                key: const Key('session.reopen'),
                                                onPressed: widget.onReopenSession,
                                                icon: const Icon(Icons.desktop_windows_outlined),
                                                label: Text(strings.sessionReturn),
                                            ),
                                        ),
                                    if (_showImportedToast)
                                        Padding(
                                            padding: const EdgeInsets.only(
                                                bottom: 16,
                                                left: 16,
                                                right: 16,
                                            ),
                                            child: StatusBanner(
                                                key: const Key('import.toast'),
                                                text: strings.importedToast,
                                                semanticsLabel: strings.importedToast,
                                            ),
                                        ),
                                    _serverCard(endpoint, configured),
                                    const SizedBox(height: 24),
                                    if (_needsLogin) ..._loginSection(),
                                    if (!_needsLogin) ..._connectSection(),
                                    const SizedBox(height: 24),
                                    AbsorbPointer(absorbing: _loggingIn, child: _importCard()),
                                ],
                            ),
                        ),
                    ),
                ),
            ),
        );
    }

    Widget _serverCard(Uri endpoint, bool configured) {
        final strings = widget.strings;
        final brightness = Theme.of(context).brightness;
        final pinned = widget.settings?.certSha256.isNotEmpty ?? false;
        return GroupedCard(
            title: strings.settingsServerGroup,
            cardKey: const Key('connect.endpoint'),
            children: [
                SettingsRow(
                    label: strings.endpointLabel,
                    trailing: Text(
                        configured ? endpoint.host : strings.notConfigured,
                    ),
                ),
                SettingsRow(
                    rowKey: const Key('connect.trust'),
                    label: strings.settingsCert,
                    trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                            if (pinned)
                                Icon(
                                    Icons.check_circle,
                                    size: 16,
                                    color: FusionColors.success(brightness),
                                ),
                            if (pinned) const SizedBox(width: 4),
                            Flexible(
                                child: Text(
                                    pinned ? strings.trustLabel : strings.notConfigured,
                                    overflow: TextOverflow.ellipsis,
                                ),
                            ),
                        ],
                    ),
                ),
            ],
        );
    }

    List<Widget> _loginSection() {
        final strings = widget.strings;
        final provided = widget.session;
        final expired = provided != null && provided.isExpired(widget._now());
        return [
            if (expired)
                Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: StatusBanner(
                        key: const Key('login.expiredBanner'),
                        text: '${strings.expiredTitle}: ${strings.expiredBody}',
                        semanticsLabel: strings.expiredTitle,
                    ),
                ),
            AutofillGroup(
                child: GroupedCard(
                    title: strings.settingsSessionGroup,
                    children: [
                        FieldRow(
                            fieldKey: const Key('login.password'),
                            controller: _password,
                            label: strings.passwordLabel,
                            semanticsLabel: strings.passwordLabel,
                            obscure: true,
                            autofillHints: const [AutofillHints.password],
                            onSubmitted: (_) => _login(),
                        ),
                        if (_canRemember)
                            SettingsRow(
                                label: strings.rememberPassword,
                                trailing: Switch.adaptive(
                                    key: const Key('login.rememberPassword'),
                                    value: _rememberPassword,
                                    onChanged: _loggingIn || _forgettingPassword
                                        ? null
                                        : _toggleRemember,
                                ),
                            ),
                    ],
                ),
            ),
            if (_loginError != null)
                Padding(
                    key: const Key('login.error'),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Text(
                        _loginError!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                        ),
                    ),
                ),
            PrimaryButton(
                buttonKey: const Key('login.submit'),
                label: strings.loginButton,
                onPressed: _forgettingPassword ? null : _login,
                busy: _loggingIn,
                progressKey: const Key('login.progress'),
            ),
        ];
    }

    List<Widget> _connectSection() {
        final strings = widget.strings;
        return [
            GroupedCard(
                title: strings.settingsSessionGroup,
                children: [
                    FieldRow(
                        fieldKey: const Key('connect.code'),
                        controller: _code,
                        label: strings.codeLabel,
                        semanticsLabel: strings.codeLabel,
                        keyboardType: TextInputType.number,
                        onSubmitted: (_) => _connect(),
                    ),
                    SettingsRow(
                        rowKey: const Key('connect.paste'),
                        label: strings.pasteCode,
                        leading: const Icon(Icons.content_paste, size: 22),
                        onTap: _pasteCode,
                    ),
                ],
            ),
            PrimaryButton(
                buttonKey: const Key('connect.submit'),
                label: _connecting ? strings.connecting : strings.connectButton,
                onPressed: (_codeFormatValid && _endpointConfigured)
                    ? _connect
                    : null,
                busy: _connecting,
                progressKey: const Key('connect.progress'),
            ),
            if (_pasteError != null)
                Padding(
                    key: const Key('connect.pasteError'),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Text(
                        _pasteError!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                        ),
                    ),
                ),
            StreamBuilder<SessionViewState>(
                stream: widget.coordinator.states,
                initialData:
                    widget.coordinator.currentState ?? const SessionIdle(),
                builder: (context, snapshot) {
                    final state = snapshot.data ?? const SessionIdle();
                    return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: _stateView(state),
                    );
                },
            ),
        ];
    }

    Widget _importCard() {
        final strings = widget.strings;
        return GroupedCard(
            title: strings.importGroup,
            children: [
                SettingsRow(
                    rowKey: const Key('import.scan'),
                    label: strings.scanQr,
                    leading: const Icon(Icons.qr_code_scanner, size: 22),
                    onTap: widget.onScanQr,
                ),
                SettingsRow(
                    rowKey: const Key('import.paste'),
                    label: strings.pasteImport,
                    leading: const Icon(Icons.content_paste, size: 22),
                    onTap: () => setState(() => _pasting = !_pasting),
                ),
                if (_pasting)
                    Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                                TextField(
                                    key: const Key('import.field'),
                                    controller: _import,
                                    decoration: InputDecoration(
                                        hintText: 'fusiondesk://connect?v=1…',
                                        border: const OutlineInputBorder(),
                                    ),
                                ),
                                if (_importError != null)
                                    Padding(
                                        padding: const EdgeInsets.only(top: 8),
                                        child: Text(
                                            _importError!,
                                            style: TextStyle(
                                                color: Theme.of(context).colorScheme.error,
                                            ),
                                        ),
                                    ),
                                const SizedBox(height: 12),
                                FilledButton(
                                    key: const Key('import.confirm'),
                                    onPressed: _submitImport,
                                    child: Text(strings.importConfirm),
                                ),
                            ],
                        ),
                    ),
            ],
        );
    }

    Widget _stateView(SessionViewState state) {
        final strings = widget.strings;
        if (state is SessionConnecting) {
            return const Center(
                key: Key('state.connecting'),
                child: Padding(
                    padding: EdgeInsets.all(16),
                    child: CircularProgressIndicator(),
                ),
            );
        }
        if (state is SessionReconnecting) {
            return StatusBanner(
                key: const Key('state.reconnecting'),
                text: strings.reconnecting(state.attempt, state.delay.inSeconds),
                semanticsLabel: strings.reconnecting(state.attempt, state.delay.inSeconds),
            );
        }
        if (state is SessionWaitingForHost) {
            return StatusBanner(
                text: strings.waitingForHost,
                semanticsLabel: strings.waitingForHost,
            );
        }
        if (state is SessionPairingRequired) {
            return GroupedCard(
                title: strings.pairingTitle,
                children: [
                    FieldRow(
                        fieldKey: const Key('pairing.code'),
                        controller: _pairing,
                        label: strings.pairingTitle,
                        semanticsLabel: strings.pairingPrompt,
                        keyboardType: TextInputType.number,
                        onSubmitted: (_) => _pair(),
                    ),
                    PrimaryButton(
                        buttonKey: const Key('pairing.submit'),
                        label: strings.pairingSubmit,
                        onPressed: _pair,
                    ),
                ],
            );
        }
        if (state is SessionHostKeyChanged) {
            return GroupedCard(
                title: strings.hostKeyChangedTitle,
                children: [
                    Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(strings.hostKeyChangedBody),
                    ),
                    PrimaryButton(
                        buttonKey: const Key('hostkey.recover'),
                        label: strings.hostKeyRecoverButton,
                        onPressed: () => widget.onHostKeyRecovery?.call(),
                    ),
                ],
            );
        }
        if (state is SessionFailed) {
            return Column(
                children: [
                    StatusBanner(
                        key: const Key('failed.banner'),
                        text: '${strings.failedTitle}: ${strings.failureBody(state.kind)}',
                        semanticsLabel: strings.failedTitle,
                        error: true,
                    ),
                    PrimaryButton(
                        buttonKey: const Key('failed.retry'),
                        label: strings.retry,
                        onPressed: _retry,
                    ),
                ],
            );
        }
        if (state is SessionConnected) {
            return StatusBanner(
                text: strings.connecting,
                semanticsLabel: strings.connecting,
            );
        }
        return const SizedBox.shrink();
    }
}
