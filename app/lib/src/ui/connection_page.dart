import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../auth/native_auth_models.dart';
import '../session/session_coordinator.dart';
import '../session/session_models.dart';
import 'components.dart';
import 'localization.dart';

/// Login and connect flow: password sign-in against the web gateway, then
/// session-code connect with pairing, host-key-change recovery, and
/// actionable terminal errors. The page observes the shared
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
        this.onHostKeyRecovery,
        this.onConnected,
        this.onOpenSettings,
        DateTime Function()? now,
        super.key,
    }) : _now = now ?? DateTime.now;

    final UiStrings strings;
    final SessionCoordinator coordinator;
    final Uri endpoint;
    final AuthSession? session;
    final Future<AuthSession> Function(String password) onLogin;
    final void Function()? onHostKeyRecovery;
    final void Function(SessionConnected state)? onConnected;
    final void Function()? onOpenSettings;
    final DateTime Function() _now;

    @override
    State<ConnectionPage> createState() => _ConnectionPageState();
}

final class _ConnectionPageState extends State<ConnectionPage> {
    final _password = TextEditingController();
    final _code = TextEditingController();
    final _pairing = TextEditingController();
    AuthSession? _session;
    String? _loginError;
    String? _connectCode;

    bool get _needsLogin {
        final session = _session ?? widget.session;
        return session == null || session.isExpired(widget._now());
    }

    @override
    void dispose() {
        _password.dispose();
        _code.dispose();
        _pairing.dispose();
        super.dispose();
    }

    Future<void> _login() async {
        try {
            final session = await widget.onLogin(_password.text);
            if (!mounted) {
                return;
            }
            setState(() {
                _session = session;
                _loginError = null;
            });
        } on AuthFailure {
            if (!mounted) {
                return;
            }
            setState(() {
                _loginError = widget.strings.loginError;
            });
        }
    }

    void _connect() {
        _connectCode = _code.text;
        unawaited(widget.coordinator.connect(_connectCode!));
    }

    void _pair() {
        unawaited(
            widget.coordinator.connect(_connectCode ?? _code.text, pairing: _pairing.text),
        );
    }

    void _retry() {
        if (_connectCode != null) {
            unawaited(widget.coordinator.connect(_connectCode!));
        }
    }

    @override
    Widget build(BuildContext context) {
        final strings = widget.strings;
        return Scaffold(
            appBar: AppBar(
                title: Text(strings.appTitle),
                actions: [
                    IconButton(
                        key: const Key('connection.settings'),
                        icon: const Icon(Icons.settings_outlined),
                        onPressed: widget.onOpenSettings,
                    ),
                ],
            ),
            body: SafeArea(
                child: Center(
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 480),
                        child: SingleChildScrollView(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                    if (_needsLogin) ..._loginSection(),
                                    if (!_needsLogin) ..._connectSection(),
                                ],
                            ),
                        ),
                    ),
                ),
            ),
        );
    }

    List<Widget> _loginSection() {
        final strings = widget.strings;
        final provided = widget.session;
        final expired = provided != null && provided.isExpired(widget._now());
        return [
            if (expired)
                StatusBanner(
                    key: const Key('login.expiredBanner'),
                    text: '${strings.expiredTitle}: ${strings.expiredBody}',
                    semanticsLabel: strings.expiredTitle,
                ),
            InfoCard(
                title: strings.loginTitle,
                children: [
                    LabeledField(
                        key: const Key('login.password'),
                        controller: _password,
                        label: strings.passwordLabel,
                        semanticsLabel: strings.passwordLabel,
                        obscure: true,
                        onSubmitted: (_) => _login(),
                    ),
                    const SizedBox(height: 12),
                    if (_loginError != null)
                        Padding(
                            key: const Key('login.error'),
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                                _loginError!,
                                style: TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                ),
                            ),
                        ),
                    FilledButton(
                        key: const Key('login.submit'),
                        onPressed: _login,
                        child: Text(strings.loginButton),
                    ),
                ],
            ),
        ];
    }

    List<Widget> _connectSection() {
        final strings = widget.strings;
        return [
            InfoCard(
                title: strings.connectTitle,
                cardKey: const Key('connect.endpoint'),
                children: [
                    Text(widget.endpoint.host),
                    const SizedBox(height: 4),
                    Text(
                        strings.trustLabel,
                        key: const Key('connect.trust'),
                        style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
                    LabeledField(
                        key: const Key('connect.code'),
                        controller: _code,
                        label: strings.codeLabel,
                        semanticsLabel: strings.codeLabel,
                        onSubmitted: (_) => _connect(),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                        key: const Key('connect.submit'),
                        onPressed: _connect,
                        child: Text(strings.connectButton),
                    ),
                ],
            ),
            const SizedBox(height: 12),
            StreamBuilder<SessionViewState>(
                stream: widget.coordinator.states,
                initialData:
                    widget.coordinator.currentState ?? const SessionIdle(),
                builder: (context, snapshot) {
                    return _stateView(snapshot.data ?? const SessionIdle());
                },
            ),
        ];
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
            return InfoCard(
                title: strings.pairingTitle,
                children: [
                    Text(strings.pairingPrompt),
                    const SizedBox(height: 12),
                    LabeledField(
                        key: const Key('pairing.code'),
                        controller: _pairing,
                        label: strings.pairingTitle,
                        semanticsLabel: strings.pairingTitle,
                        onSubmitted: (_) => _pair(),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                        key: const Key('pairing.submit'),
                        onPressed: _pair,
                        child: Text(strings.pairingSubmit),
                    ),
                ],
            );
        }
        if (state is SessionHostKeyChanged) {
            return InfoCard(
                title: strings.hostKeyChangedTitle,
                children: [
                    Text(strings.hostKeyChangedBody),
                    const SizedBox(height: 12),
                    FilledButton(
                        key: const Key('hostkey.recover'),
                        onPressed: () => widget.onHostKeyRecovery?.call(),
                        child: Text(strings.hostKeyRecoverButton),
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
                    const SizedBox(height: 12),
                    FilledButton(
                        key: const Key('failed.retry'),
                        onPressed: _retry,
                        child: Text(strings.retry),
                    ),
                ],
            );
        }
        if (state is SessionConnected) {
            final callback = widget.onConnected;
            if (callback != null) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                    callback(state);
                });
            }
            return StatusBanner(
                text: strings.connecting,
                semanticsLabel: strings.connecting,
            );
        }
        return const SizedBox.shrink();
    }
}
