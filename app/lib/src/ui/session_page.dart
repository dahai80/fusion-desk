import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../input/ime_bridge.dart';
import '../input/input_controller.dart';
import '../input/system_ime_client.dart';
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
    this.onSelectDisplay,
    this.onToggleFullscreen,
    this.onToggleLandscape,
    super.key,
  });

  final UiStrings strings;
  final SessionCoordinator coordinator;
  final InputController input;
  final ImeBridge ime;
  final ValueListenable<int?> textureId;
  final VideoStatisticsReader readStatistics;
  final void Function(List<InputEvent> events) onInputEvents;
  final void Function() onDisconnect;
  final void Function() onLogout;
  final void Function() onOpenDiagnostics;
  final void Function(int index)? onSelectDisplay;
  final VoidCallback? onToggleFullscreen;
  final VoidCallback? onToggleLandscape;

  @override
  State<SessionPage> createState() => _SessionPageState();
}

typedef VideoStatisticsReader = VideoStatistics Function();

final class _SessionPageState extends State<SessionPage> with WidgetsBindingObserver {
  final _hardwareFocus = FocusNode(skipTraversal: true);
  late final SystemImeClient _imeClient;
  Timer? _chromeTimer;
  bool _chromeVisible = true;
  bool _keyboardVisible = false;
  bool _systemImeHidden = false;
  double _lastKeyboardInset = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _imeClient = SystemImeClient(
      ime: widget.ime,
      input: widget.input,
      onInputEvents: widget.onInputEvents,
      onClosed: _handleKeyboardClosed,
    );
    _armChromeTimer();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _chromeTimer?.cancel();
    _imeClient.close();
    _hardwareFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    final inset = View.of(context).viewInsets.bottom;
    if (_keyboardVisible && _lastKeyboardInset > 0 && inset == 0) {
      debugPrint('session: system IME hidden; restoring compact chrome');
      _systemImeHidden = true;
      _handleKeyboardClosed();
    }
    _lastKeyboardInset = inset;
  }

  void _armChromeTimer() {
    _chromeTimer?.cancel();
    if (_keyboardVisible) {
      return;
    }
    _chromeTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) {
        return;
      }
      setState(() => _chromeVisible = false);
    });
  }

  void _toggleKeyboard() {
    if (_keyboardVisible) {
      _hideKeyboard();
      return;
    }
    _chromeTimer?.cancel();
    _systemImeHidden = false;
    setState(() {
      _keyboardVisible = true;
      _chromeVisible = true;
    });
    _imeClient.show();
    setState(() {});
  }

  void _hideKeyboard() {
    _chromeTimer?.cancel();
    _imeClient.close();
    setState(() {
      _keyboardVisible = false;
      _chromeVisible = false;
    });
    _send(widget.input.releaseAll());
  }

  void _handleKeyboardClosed() {
    if (!mounted || !_keyboardVisible) {
      return;
    }
    _imeClient.close();
    _chromeTimer?.cancel();
    _send(widget.input.releaseAll());
    setState(() {
      _keyboardVisible = false;
      _chromeVisible = true;
    });
    _armChromeTimer();
  }

  void _handleKeyEvent(KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      _send(widget.input.keyDown(event.logicalKey, repeat: event is KeyRepeatEvent));
    } else if (event is KeyUpEvent) {
      _send(widget.input.keyUp(event.logicalKey));
    }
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
    final stats = widget.readStatistics();
    final decoderFailed = stats.status == DecoderStatus.failed || stats.terminal;
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: true,
      body: Focus(
        focusNode: _hardwareFocus,
        autofocus: true,
        onKeyEvent: (node, event) {
          if (_keyboardVisible) {
            return KeyEventResult.ignored;
          }
          _handleKeyEvent(event);
          return KeyEventResult.handled;
        },
        child: SizedBox.expand(
          child: _keyboardVisible
              ? Column(
                  children: [
                    _toolbar(stats, decoderFailed),
                    _chrome(),
                    Expanded(child: _videoArea()),
                  ],
                )
              : Stack(
                  children: [
                    _videoArea(),
                    Positioned(top: 0, left: 0, right: 0, child: _toolbar(stats, decoderFailed)),
                    if (_chromeVisible) _chrome(),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _toolbar(VideoStatistics stats, bool decoderFailed) {
    if (_keyboardVisible) {
      return const SizedBox.shrink();
    }
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                return Row(
                  children: [
                    const Spacer(),
                    Expanded(child: _statsPill(stats, compact: constraints.maxWidth < 520)),
                    const SizedBox(width: 12),
                    GlassButton(
                      buttonKey: const Key('session.diagnostics'),
                      semanticsLabel: widget.strings.diagnostics,
                      onPressed: widget.onOpenDiagnostics,
                      child: const Icon(Icons.insights),
                    ),
                    const SizedBox(width: 12),
                    GlassButton(
                      buttonKey: const Key('session.logout'),
                      semanticsLabel: widget.strings.logout,
                      onPressed: widget.onLogout,
                      child: const Icon(Icons.logout),
                    ),
                  ],
                );
              },
            ),
            _statusBanners(decoderFailed),
          ],
        ),
      ),
    );
  }

  Widget _statusBanners(bool decoderFailed) {
    return StreamBuilder<SessionViewState>(
      stream: widget.coordinator.states,
      initialData: widget.coordinator.currentState ?? const SessionIdle(),
      builder: (context, snapshot) {
        final state = snapshot.data ?? const SessionIdle();
        final children = <Widget>[];
        if (state is SessionReconnecting) {
          children.add(
            StatusBanner(
              key: const Key('session.reconnecting'),
              text: widget.strings.reconnecting(state.attempt, state.delay.inSeconds),
              semanticsLabel: widget.strings.reconnecting(state.attempt, state.delay.inSeconds),
            ),
          );
        }
        if (state is SessionWaitingForHost) {
          children.add(
            StatusBanner(
              text: widget.strings.waitingForHost,
              semanticsLabel: widget.strings.waitingForHost,
            ),
          );
        }
        if (decoderFailed) {
          children.add(
            StatusBanner(
              key: const Key('session.decoderFailed'),
              text:
                  '${widget.strings.decoderFailedTitle}: '
                  '${widget.strings.decoderFailedBody}',
              semanticsLabel: widget.strings.decoderFailedTitle,
              error: true,
            ),
          );
        }
        if (children.isEmpty) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        );
      },
    );
  }

  Widget _chrome() {
    final content = SizedBox(
      height: 28,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            const SizedBox(width: 8),
            _displaySelector(),
            _compactAction(
              const Key('session.keyboard'),
              widget.strings.sessionKeyboard,
              _toggleKeyboard,
              Icons.keyboard,
            ),
            const SizedBox(width: 8),
            if (_keyboardVisible || _systemImeHidden || widget.onToggleLandscape != null) ...[
              _compactAction(
                const Key('clipboard.copy'),
                widget.strings.clipboardCopy,
                () => unawaited(_copyRemote()),
                Icons.content_copy,
              ),
              const SizedBox(width: 8),
              _compactAction(
                const Key('clipboard.paste'),
                widget.strings.clipboardPaste,
                () => unawaited(_pasteLocal()),
                Icons.content_paste,
              ),
              const SizedBox(width: 8),
              _compactAction(
                const Key('session.disconnect'),
                widget.strings.disconnect,
                () {
                  _send(widget.input.releaseAll());
                  widget.onDisconnect();
                },
                Icons.link_off,
              ),
              const SizedBox(width: 8),
            ],
            if (!_keyboardVisible && widget.onToggleLandscape != null) ...[
              _compactAction(
                const Key('session.landscape'),
                widget.strings.sessionLandscape,
                widget.onToggleLandscape!,
                Icons.screen_rotation,
              ),
              const SizedBox(width: 8),
            ],
            if (!_keyboardVisible && widget.onToggleFullscreen != null) ...[
              _compactAction(
                const Key('session.fullscreen'),
                widget.strings.sessionFullscreen,
                widget.onToggleFullscreen!,
                Icons.fullscreen,
              ),
              const SizedBox(width: 8),
            ],
          ],
        ),
      ),
    );
    if (_keyboardVisible) {
      return KeyedSubtree(
        key: const Key('session.chrome'),
        child: SafeArea(top: true, bottom: false, child: content),
      );
    }
    return Positioned(
      key: const Key('session.chrome'),
      bottom: 0,
      left: 0,
      right: 0,
      child: SafeArea(child: content),
    );
  }

  Widget _displaySelector() {
    final onSelectDisplay = widget.onSelectDisplay;
    if (onSelectDisplay == null) {
      return const SizedBox.shrink();
    }
    return StreamBuilder<RemoteDisplays?>(
      stream: widget.coordinator.displays,
      initialData: widget.coordinator.currentDisplays,
      builder: (context, snapshot) {
        final displays = snapshot.data;
        if (displays == null || displays.displays.length < 2) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(right: 8),
          child: SizedBox(
            width: 28,
            height: 28,
            child: Material(
              color: FusionColors.glassFill(Theme.of(context).brightness),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              child: PopupMenuButton<int>(
                key: const Key('session.displays'),
                tooltip: widget.strings.sessionDisplays,
                icon: const Icon(Icons.monitor, size: 20),
                padding: EdgeInsets.zero,
                onSelected: onSelectDisplay,
                itemBuilder: (context) => displays.displays.map((display) {
                  return PopupMenuItem<int>(
                    key: Key('session.display.${display.index}'),
                    value: display.index,
                    child: Row(
                      children: [
                        if (display.index == displays.current)
                          const Icon(Icons.check, size: 16)
                        else
                          const SizedBox(width: 16),
                        const SizedBox(width: 8),
                        Text(widget.strings.displayName(display.index + 1)),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _compactAction(Key key, String label, VoidCallback onPressed, IconData icon) {
    return Semantics(
      label: label,
      button: true,
      child: SizedBox(
        key: key,
        width: 28,
        height: 28,
        child: Material(
          color: FusionColors.glassFill(Theme.of(context).brightness),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(8),
            child: Icon(icon, size: 20),
          ),
        ),
      ),
    );
  }

  Widget _statsPill(VideoStatistics stats, {bool compact = false}) {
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
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
                  ? FusionColors.success(Theme.of(context).brightness)
                  : FusionColors.destructive(Theme.of(context).brightness),
            ),
            if (!compact) ...[
              const SizedBox(width: 8),
              Text('$status ${stats.decoded}', style: Theme.of(context).textTheme.labelSmall),
            ],
          ],
        ),
      ),
    );
  }

  Widget _videoArea() {
    return LayoutBuilder(
      builder: (context, constraints) {
        widget.input.layout(constraints.biggest);
        return Semantics(
          container: true,
          label: 'Remote desktop video',
          child: Listener(
            key: const Key('session.videoTap'),
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) {
              _chromeTimer?.cancel();
              setState(() {
                _chromeVisible = true;
                _armChromeTimer();
              });
              _send(
                widget.input.pointerDown(
                  event.pointer,
                  event.localPosition,
                  event.timeStamp.inMilliseconds,
                ),
              );
            },
            onPointerMove: (event) {
              _send(
                widget.input.pointerMove(
                  event.pointer,
                  event.localPosition,
                  event.timeStamp.inMilliseconds,
                ),
              );
            },
            onPointerUp: (event) {
              _send(
                widget.input.pointerUp(
                  event.pointer,
                  event.localPosition,
                  event.timeStamp.inMilliseconds,
                ),
              );
              _armChromeTimer();
            },
            onPointerCancel: (event) {
              _send(widget.input.pointerCancel(event.pointer));
              _armChromeTimer();
            },
            child: ValueListenableBuilder<int?>(
              valueListenable: widget.textureId,
              builder: (context, textureId, child) {
                if (textureId == null) {
                  return Container(
                    color: Colors.black,
                    alignment: Alignment.center,
                    child: Text(
                      widget.strings.sessionTitle,
                      style: const TextStyle(color: Colors.white),
                    ),
                  );
                }
                final rect = widget.input.videoRect;
                return Stack(
                  clipBehavior: Clip.hardEdge,
                  children: [
                    Positioned(
                      left: rect.left,
                      top: rect.top,
                      width: rect.width,
                      height: rect.height,
                      child: Texture(key: const Key('session.texture'), textureId: textureId),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  void _send(List<InputEvent> events) {
    if (events.isNotEmpty) {
      widget.onInputEvents(events);
    }
    if (mounted) {
      setState(() {});
    }
  }

}
