import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../input/ime_bridge.dart';
import '../input/input_controller.dart';
import '../session/session_coordinator.dart';
import '../session/session_models.dart';
import '../video/video_statistics.dart';
import 'components.dart';
import 'localization.dart';

/// Live remote session view: video texture, safety code, clipboard actions,
/// the local IME composition area, and release-all wired disconnect. Input
/// events flow to the host through [onInputEvents]; the page holds no
/// transport or platform logic.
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

    @override
    State<SessionPage> createState() => _SessionPageState();
}

typedef VideoStatisticsReader = VideoStatistics Function();

final class _SessionPageState extends State<SessionPage> {
    final _imeText = TextEditingController();

    @override
    void dispose() {
        _imeText.dispose();
        super.dispose();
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
            appBar: AppBar(
                title: Text(strings.sessionTitle),
                actions: [
                    IconButton(
                        key: const Key('session.diagnostics'),
                        tooltip: strings.diagnostics,
                        onPressed: widget.onOpenDiagnostics,
                        icon: const Icon(Icons.insights),
                    ),
                    IconButton(
                        key: const Key('session.logout'),
                        tooltip: strings.logout,
                        onPressed: widget.onLogout,
                        icon: const Icon(Icons.logout),
                    ),
                ],
            ),
            body: SafeArea(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                        StreamBuilder<SessionViewState>(
                            stream: widget.coordinator.states,
                            initialData:
                                widget.coordinator.currentState ?? const SessionIdle(),
                            builder: (context, snapshot) {
                                final state = snapshot.data ?? const SessionIdle();
                                if (state is SessionReconnecting) {
                                    return StatusBanner(
                                        key: const Key('session.reconnecting'),
                                        text: strings.reconnecting(
                                            state.attempt,
                                            state.delay.inSeconds,
                                        ),
                                        semanticsLabel: strings.reconnecting(
                                            state.attempt,
                                            state.delay.inSeconds,
                                        ),
                                    );
                                }
                                if (state is SessionWaitingForHost) {
                                    return StatusBanner(
                                        text: strings.waitingForHost,
                                        semanticsLabel: strings.waitingForHost,
                                    );
                                }
                                return const SizedBox.shrink();
                            },
                        ),
                        if (decoderFailed)
                            StatusBanner(
                                key: const Key('session.decoderFailed'),
                                text:
                                    '${strings.decoderFailedTitle}: ${strings.decoderFailedBody}',
                                semanticsLabel: strings.decoderFailedTitle,
                                error: true,
                            ),
                        Expanded(child: _videoArea()),
                        _safetyCard(),
                        _clipboardRow(),
                        _imeArea(),
                        Padding(
                            padding: const EdgeInsets.all(12),
                            child: FilledButton.tonal(
                                key: const Key('session.disconnect'),
                                onPressed: widget.onDisconnect,
                                child: Text(strings.disconnect),
                            ),
                        ),
                    ],
                ),
            ),
        );
    }

    Widget _videoArea() {
        final textureId = widget.textureId;
        if (textureId == null) {
            return Container(
                margin: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(16),
                ),
                alignment: Alignment.center,
                child: Text(widget.strings.sessionTitle),
            );
        }
        return Padding(
            padding: const EdgeInsets.all(12),
            child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Texture(textureId: textureId),
            ),
        );
    }

    Widget _safetyCard() {
        final state = widget.coordinator.currentState;
        final safety = state is SessionConnected ? state.info.safety : null;
        if (safety == null || safety.isEmpty) {
            return const SizedBox.shrink();
        }
        return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: InfoCard(
                title: widget.strings.safetyCodeLabel,
                children: [Text(safety)],
            ),
        );
    }

    Widget _clipboardRow() {
        final strings = widget.strings;
        return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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
            padding: const EdgeInsets.symmetric(horizontal: 12),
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
