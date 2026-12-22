import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../input/ime_bridge.dart';
import '../input/input_controller.dart';
import '../session/session_coordinator.dart';
import '../session/session_models.dart';
import '../video/video_statistics.dart';
import 'components.dart';
import 'localization.dart';
import 'theme.dart';

/// Live remote session view: fullscreen video texture with iOS-style overlay
/// chrome (safety code, clipboard, IME, disconnect) that auto-hides after 3 s
/// idle and toggles on tap. Glass keyboard/fullscreen buttons float over the
/// video; a stats micro-pill shows decoder status. Input events flow to the
/// host through [onInputEvents]; the page holds no transport logic.
final class SessionPage extends StatefulWidget {
    const SessionPage({
        required this.strings,
        required this.coordinator,
        required this.input,
        required this.ime,
        required this.textureId,
        required this.readStatistics,
        required this.onInputEvents,
        required this.onDisconnect,
        required this.onLogout,
        required this.onOpenDiagnostics,
        this.onToggleFullscreen,
        super.key,
    });

    final UiStrings strings;
    final SessionCoordinator coordinator;
    final InputController input;
    final ImeBridge ime;
    final int? textureId;
    final VideoStatisticsReader readStatistics;
    final void Function(List<InputEvent> events) onInputEvents;
    final void Function() onDisconnect;
    final void Function() onLogout;
    final void Function() onOpenDiagnostics;
    final VoidCallback? onToggleFullscreen;

    @override
    State<SessionPage> createState() => _SessionPageState();
}

typedef VideoStatisticsReader = VideoStatistics Function();

final class _SessionPageState extends State<SessionPage> {
    final _imeText = TextEditingController();
    Timer? _chromeTimer;
    bool _chromeVisible = true;
    bool _keyboardVisible = true;

    @override
    void initState() {
        super.initState();
        _armChromeTimer();
    }

    @override
    void dispose() {
        _chromeTimer?.cancel();
        _imeText.dispose();
        super.dispose();
    }

    void _armChromeTimer() {
        _chromeTimer?.cancel();
        _chromeTimer = Timer(const Duration(seconds: 3), () {
            if (!mounted) {
                return;
            }
            setState(() => _chromeVisible = false);
        });
    }

    void _toggleChrome() {
        setState(() => _chromeVisible = !_chromeVisible);
        if (_chromeVisible) {
            _armChromeTimer();
        } else {
            _chromeTimer?.cancel();
        }
    }

    void _commitIme() {
        final committed = widget.ime.commit(_imeText.text);
        if (committed.isEmpty) {
            return;
        }
        widget.input.applyComposition(widget.ime);
        widget.onInputEvents(widget.input.flushCommittedText(widget.ime));
        _imeText.clear();
        setState(() {});
    }

    Future<void> _copyRemote() async {
        final text = widget.coordinator.receiveRemoteText();
        if (text == null || text.isEmpty) {
            return;
        }
        await Clipboard.setData(ClipboardData(text: text));
    }

    Future<void> _pasteLocal() async {
        final data = await Clipboard.getData('text/plain');
        final text = data?.text;
        if (text == null || text.isEmpty) {
            return;
        }
        await widget.coordinator.sendLocalText(text);
    }

    @override
    Widget build(BuildContext context) {
        final strings = widget.strings;
        final stats = widget.readStatistics();
        final decoderFailed =
            stats.status == DecoderStatus.failed || stats.terminal;
        return Scaffold(
            backgroundColor: Colors.black,
            body: Stack(
                children: [
                    Positioned.fill(child: _videoArea()),
                    // Single top stack: toolbar row, then status banners below
                    // it. The stats pill lives inside the toolbar row so no two
                    // overlays share the same top band or intercept each other.
                    Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: SafeArea(
                            child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                        Row(
                                            children: [
                                                GlassButton(
                                                    buttonKey:
                                                        const Key('session.keyboard'),
                                                    onPressed: () {
                                                        setState(() =>
                                                            _keyboardVisible =
                                                                !_keyboardVisible);
                                                    },
                                                    child: const Icon(Icons.keyboard),
                                                ),
                                                const SizedBox(width: 12),
                                                GlassButton(
                                                    buttonKey:
                                                        const Key('session.fullscreen'),
                                                    onPressed: () =>
                                                        widget.onToggleFullscreen?.call(),
                                                    child: const Icon(Icons.fullscreen),
                                                ),
                                                const SizedBox(width: 12),
                                                _statsPill(stats),
                                                const Spacer(),
                                                GlassButton(
                                                    buttonKey:
                                                        const Key('session.diagnostics'),
                                                    onPressed: widget.onOpenDiagnostics,
                                                    child: const Icon(Icons.insights),
                                                ),
                                                const SizedBox(width: 12),
                                                GlassButton(
                                                    buttonKey:
                                                        const Key('session.logout'),
                                                    onPressed: widget.onLogout,
                                                    child: const Icon(Icons.logout),
                                                ),
                                            ],
                                        ),
                                        StreamBuilder<SessionViewState>(
                                            stream: widget.coordinator.states,
                                            initialData: widget.coordinator.currentState ??
                                                const SessionIdle(),
                                            builder: (context, snapshot) {
                                                final state =
                                                    snapshot.data ?? const SessionIdle();
                                                final children = <Widget>[];
                                                if (state is SessionReconnecting) {
                                                    children.add(StatusBanner(
                                                        key: const Key('session.reconnecting'),
                                                        text: strings.reconnecting(
                                                            state.attempt,
                                                            state.delay.inSeconds,
                                                        ),
                                                        semanticsLabel: strings.reconnecting(
                                                            state.attempt,
                                                            state.delay.inSeconds,
                                                        ),
                                                    ));
                                                }
                                                if (state is SessionWaitingForHost) {
                                                    children.add(StatusBanner(
                                                        text: strings.waitingForHost,
                                                        semanticsLabel: strings.waitingForHost,
                                                    ));
                                                }
                                                if (decoderFailed) {
                                                    children.add(StatusBanner(
                                                        key: const Key('session.decoderFailed'),
                                                        text:
                                                            '${strings.decoderFailedTitle}: ${strings.decoderFailedBody}',
                                                        semanticsLabel:
                                                            strings.decoderFailedTitle,
                                                        error: true,
                                                    ));
                                                }
                                                if (children.isEmpty) {
                                                    return const SizedBox.shrink();
                                                }
                                                return Padding(
                                                    padding: const EdgeInsets.only(top: 12),
                                                    child: Column(
                                                        mainAxisSize: MainAxisSize.min,
                                                        children: children,
                                                    ),
                                                );
                                            },
                                        ),
                                    ],
                                ),
                            ),
                        ),
                    ),
                    if (_chromeVisible)
                        Positioned(
                            key: const Key('session.chrome'),
                            bottom: 0,
                            left: 0,
                            right: 0,
                            child: SafeArea(
                                child: Container(
                                    decoration: BoxDecoration(
                                        color: FusionColors.glassFill(
                                            Theme.of(context).brightness,
                                        ),
                                        borderRadius:
                                            const BorderRadius.vertical(
                                                top: Radius.circular(20),
                                            ),
                                    ),
                                    padding: const EdgeInsets.all(12),
                                    child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                            _safetyCard(),
                                            _clipboardRow(),
                                            if (_keyboardVisible) _imeArea(),
                                            Padding(
                                                padding:
                                                    const EdgeInsets.only(top: 8),
                                                child: FilledButton.tonal(
                                                    key: const Key(
                                                        'session.disconnect',
                                                    ),
                                                    onPressed:
                                                        widget.onDisconnect,
                                                    child: Text(
                                                        strings.disconnect,
                                                    ),
                                                ),
                                            ),
                                        ],
                                    ),
                                ),
                            ),
                        ),
                ],
            ),
        );
    }

    Widget _statsPill(VideoStatistics stats) {
        final status = switch (stats.status) {
            DecoderStatus.idle => 'idle',
            DecoderStatus.hardware => 'HW',
            DecoderStatus.software => 'SW',
            DecoderStatus.failed => 'failed',
        };
        final ok = stats.status != DecoderStatus.failed;
        return KeyedSubtree(
            key: const Key('session.stats'),
            child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                    color: FusionColors.glassFill(Theme.of(context).brightness),
                    borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                        Icon(
                            ok ? Icons.videocam : Icons.videocam_off,
                            size: 16,
                            color: ok
                                ? FusionColors.success(
                                    Theme.of(context).brightness,
                                )
                                : FusionColors.destructive(
                                    Theme.of(context).brightness,
                                ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                            '$status ${stats.decoded}',
                            style: Theme.of(context).textTheme.labelSmall,
                        ),
                    ],
                ),
            ),
        );
    }

    Widget _videoArea() {
        final textureId = widget.textureId;
        final child = textureId == null
            ? Container(
                  color: Colors.black,
                  alignment: Alignment.center,
                  child: Text(
                      widget.strings.sessionTitle,
                      style: const TextStyle(color: Colors.white),
                  ),
              )
            : Texture(textureId: textureId);
        return GestureDetector(
            key: const Key('session.videoTap'),
            behavior: HitTestBehavior.opaque,
            onTap: _toggleChrome,
            child: child,
        );
    }

    Widget _safetyCard() {
        final state = widget.coordinator.currentState;
        final safety = state is SessionConnected ? state.info.safety : null;
        if (safety == null || safety.isEmpty) {
            return const SizedBox.shrink();
        }
        return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                    Text(
                        '${widget.strings.safetyCodeLabel}: $safety',
                        style: Theme.of(context).textTheme.bodyMedium,
                    ),
                ],
            ),
        );
    }

    Widget _clipboardRow() {
        final strings = widget.strings;
        return Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
                children: [
                    Expanded(
                        child: OutlinedButton(
                            key: const Key('clipboard.copy'),
                            onPressed: _copyRemote,
                            child: Text(strings.clipboardCopy),
                        ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                        child: OutlinedButton(
                            key: const Key('clipboard.paste'),
                            onPressed: _pasteLocal,
                            child: Text(strings.clipboardPaste),
                        ),
                    ),
                ],
            ),
        );
    }

    Widget _imeArea() {
        final strings = widget.strings;
        return Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
                children: [
                    Expanded(
                        child: TextField(
                            key: const Key('session.ime'),
                            controller: _imeText,
                            decoration: InputDecoration(hintText: strings.imeHint),
                            onChanged: (text) {
                                widget.ime.updateComposition(text);
                            },
                        ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton(
                        key: const Key('session.imeCommit'),
                        onPressed: _commitIme,
                        child: Text(strings.imeCommit),
                    ),
                ],
            ),
        );
    }
}
