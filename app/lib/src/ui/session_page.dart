import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' hide TextInput;

import '../input/ime_bridge.dart';
import '../input/input_controller.dart';
import '../input/system_ime_client.dart';
import '../session/first_picture.dart';
import '../session/session_coordinator.dart';
import '../platform/paste_text.dart';
import '../session/session_models.dart';
import '../video/video_statistics.dart';
import 'components.dart';
import 'localization.dart';
import 'theme.dart';
import 'scroll_wheel.dart';
import 'session_edit_menu.dart';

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
    this.onProbeTextTarget,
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
  final Future<bool?> Function(MouseMoveInput? point)? onProbeTextTarget;
  final VoidCallback? onToggleFullscreen;
  final VoidCallback? onToggleLandscape;

  @override
  State<SessionPage> createState() => _SessionPageState();
}

typedef VideoStatisticsReader = VideoStatistics Function();

final class _SessionPageState extends State<SessionPage> with WidgetsBindingObserver {
  final _hardwareFocus = FocusNode(skipTraversal: true);
  late final SystemImeClient _imeClient;
  late final StreamSubscription<SessionViewState> _sessionStates;
  bool get _online => widget.coordinator.currentState is SessionConnected;
  bool get _macDesktop {
    final state = widget.coordinator.currentState;
    return state is SessionConnected && state.info.hostOs.toLowerCase().startsWith('mac');
  }
  Timer? _chromeTimer;
  Timer? _holdTimer;
  MouseMoveInput? _tapTarget;
  bool _chromeVisible = true;
  bool _wheel = false;
  ({double x, double y, bool selected})? _editTarget;
  List<InputEvent>? _afterPaste;
  int _queuedTextLength = 0;
  bool _copying = false;
  bool _keyboardVisible = false;
  int _textRevision = 0;
  bool _autoKeyboard = false;
  Timer? _focusTimer;
  bool _systemImeHidden = false;
  double _lastKeyboardInset = 0;
  final Set<LogicalKeyboardKey> _latchedModifiers = <LogicalKeyboardKey>{};
  late QualitySettings _quality = widget.coordinator.quality;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.coordinator.pictureState.addListener(_restoreControls);
    _imeClient = SystemImeClient(
      ime: widget.ime,
      input: widget.input,
      onInputEvents: _send,
      onClosed: _handleKeyboardClosed,
    );
    _sessionStates = widget.coordinator.states.listen((state) {
      if (!mounted) return;
      if (state is! SessionConnected) {
        _holdTimer?.cancel();
        _editTarget = null;
        _cancelPaste();
        _wheel = false;
        _invalidateTextCheck();
        _hideKeyboard(releaseInput: false);
      }
      setState(() {
        _quality = widget.coordinator.quality;
      });
    });
    _armChromeTimer();
  }

  @override
  void dispose() {
    unawaited(_sessionStates.cancel());
    WidgetsBinding.instance.removeObserver(this);
    widget.coordinator.pictureState.removeListener(_restoreControls);
    _invalidateTextCheck();
    _chromeTimer?.cancel();
    _holdTimer?.cancel();
    _cancelPaste();
    _imeClient.close();
    _hardwareFocus.dispose();
    // Pop keeps the session alive (keep-alive handoff), but held keys and
    // latched modifiers must not leak to the host while the page is gone.
    widget.onInputEvents(widget.input.releaseAll());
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
    if (_keyboardVisible || _wheel) {
      return;
    }
    _chromeTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) {
        return;
      }
      setState(() => _chromeVisible = false);
    });
  }

  Future<void> _applyQuality(QualitySettings settings) async {
    final sent = await widget.coordinator.updateQuality(settings);
    if (sent && mounted) {
      setState(() => _quality = settings);
      debugPrint(
        'session: quality applied fps=${settings.fps} kbps=${settings.bitrateKbps} '
        'maxShort=${settings.maxShort} adaptive=${settings.adaptive}',
      );
    }
  }

  void _showQualitySheet() {
    _invalidateTextCheck();
    if (widget.input.selecting) _send(widget.input.releaseAll());
    debugPrint('session: opening quality sheet');
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: StatefulBuilder(
            builder: (sheetContext, setSheetState) {
              Widget choiceRow(
                List<(String?, int)> choices,
                int current,
                void Function(int) onPick,
              ) {
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (id, value) in choices)
                      ChoiceChip(
                        key: Key('quality.res.${id ?? 'native'}'),
                        label: Text(id ?? 'Native'),
                        selected: current == value,
                        onSelected: (_) {
                          setSheetState(() {});
                          unawaited(_applyQuality(_quality.copyWith(maxShort: value)));
                          Navigator.of(sheetContext).pop();
                        },
                      ),
                  ],
                );
              }

              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Picture quality', style: Theme.of(sheetContext).textTheme.titleMedium),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final preset in qualityPresets)
                          ChoiceChip(
                            key: Key('quality.preset.${preset.id}'),
                            label: Text(
                              switch (preset.id) {
                                'saver' => 'Saver',
                                'balanced' => 'Balanced',
                                'smooth' => 'Smooth',
                                'hd' => 'HD',
                                _ => 'Native',
                              },
                            ),
                            selected:
                                _quality.fps == preset.settings.fps &&
                                _quality.bitrateKbps == preset.settings.bitrateKbps &&
                                _quality.maxShort == preset.settings.maxShort,
                            onSelected: (_) {
                              unawaited(_applyQuality(preset.settings.copyWith(adaptive: _quality.adaptive)));
                              Navigator.of(sheetContext).pop();
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text('Resolution cap', style: Theme.of(sheetContext).textTheme.titleSmall),
                    const SizedBox(height: 8),
                    choiceRow(
                      <(String?, int)>[
                        ('720p', 720),
                        ('1080p', 1080),
                        ('1440p', 1440),
                        ('4K', 2160),
                        (null, 0),
                      ],
                      _quality.maxShort,
                      (_) {},
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      key: const Key('quality.adaptive'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Adaptive bitrate'),
                      value: _quality.adaptive,
                      onChanged: (value) {
                        unawaited(_applyQuality(_quality.copyWith(adaptive: value)));
                        Navigator.of(sheetContext).pop();
                      },
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  void _invalidateTextCheck() {
    _textRevision++;
    _focusTimer?.cancel();
    _focusTimer = null;
  }

  bool _returning = false;

  void _restoreControls() {
    if (!_returning || !mounted || widget.coordinator.pictureState.value != PictureState.ready) {
      return;
    }
    // A remote click must not be required just to reveal the keyboard button.
    _returning = false;
    setState(() => _chromeVisible = true);
    _armChromeTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _holdTimer?.cancel();
      _dismissEditMenu();
      if (state != AppLifecycleState.inactive) _cancelPaste();
      _invalidateTextCheck();
      _holdTimer?.cancel();
      if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
        _returning = true;
        _chromeTimer?.cancel();
        _hideKeyboard(releaseInput: false);
        _latchedModifiers.clear();
      }
    } else {
      _restoreControls();
      if (_autoKeyboard) _watchFocus();
    }
  }

  // A focus report alone can refer to the old field after tapping a button.
  // Only a hit at the actual click position can open the keyboard.
  Future<void> _followTap(MouseMoveInput point) async {
    final probe = widget.onProbeTextTarget;
    if (probe == null) return;
    final revision = _textRevision;
    final generation = widget.coordinator.generation;
    final editable = await probe(point);
    if (!mounted || revision != _textRevision || generation != widget.coordinator.generation ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (editable == true) {
      // A confirmed field offers text actions at the caret on every platform.
      // Only iOS opens the system keyboard automatically.
      if (!widget.ime.composing) {
        setState(() => _editTarget = (x: point.x, y: point.y, selected: false));
      }
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        _autoKeyboard = true;
        if (!_keyboardVisible) _showKeyboard();
      }
    } else if (editable == false && defaultTargetPlatform == TargetPlatform.iOS) {
      _handleKeyboardClosed();
      return;
    }
    _watchFocus();
  }

  // Local Mac clicks and dialogs can move focus without a phone tap. Only
  // watch an auto-opened keyboard, and tolerate a transient AX miss.
  void _watchFocus({bool missed = false}) {
    _focusTimer?.cancel();
    final probe = widget.onProbeTextTarget;
    if (!_autoKeyboard || !_keyboardVisible || probe == null) return;
    final revision = _textRevision;
    final generation = widget.coordinator.generation;
    _focusTimer = Timer(Duration(milliseconds: missed ? 350 : 1200), () async {
      if (!mounted || revision != _textRevision || generation != widget.coordinator.generation) return;
      final focused = await probe(null);
      if (!mounted || revision != _textRevision || generation != widget.coordinator.generation) return;
      if (focused == false && missed) {
        _handleKeyboardClosed();
      } else {
        _watchFocus(missed: focused == false);
      }
    });
  }

  void _toggleKeyboard() {
    _dismissEditMenu();
    _invalidateTextCheck();
    _autoKeyboard = false;
    if (_keyboardVisible) {
      _hideKeyboard();
      return;
    }
    _showKeyboard();
  }

  void _showKeyboard() {
    if (!_online || widget.coordinator.pictureState.value != PictureState.ready) return;
    _chromeTimer?.cancel();
    _systemImeHidden = false;
    setState(() {
      _keyboardVisible = true;
      _chromeVisible = true;
    });
    _hardwareFocus.requestFocus();
    _imeClient.show();
  }

  void _hideKeyboard({bool releaseInput = true}) {
    _invalidateTextCheck();
    _autoKeyboard = false;
    if (!_keyboardVisible) return;
    _chromeTimer?.cancel();
    _imeClient.close();
    _hardwareFocus.requestFocus();
    _latchedModifiers.clear();
    setState(() {
      _editTarget = null;
      _keyboardVisible = false;
      _chromeVisible = _wheel;
    });
    if (releaseInput) _send(widget.input.releaseAll());
  }

  void _handleKeyboardClosed() {
    if (!mounted || !_keyboardVisible) {
      return;
    }
    _invalidateTextCheck();
    _autoKeyboard = false;
    _imeClient.close();
    _chromeTimer?.cancel();
    _latchedModifiers.clear();
    _send(widget.input.releaseAll());
    setState(() {
      _editTarget = null;
      _keyboardVisible = false;
      _chromeVisible = true;
    });
    _armChromeTimer();
  }

  // Sticky modifier: first tap sends the key down and keeps it held, second
  // tap releases it. Keyboard close clears the set together with releaseAll.
  void _toggleLatchedModifier(LogicalKeyboardKey key) {
    final release = _latchedModifiers.contains(key);
    setState(() {
      if (release) {
        _latchedModifiers.remove(key);
      } else {
        _latchedModifiers.add(key);
      }
    });
    if (release) {
      debugPrint('session: key bar released modifier ${key.keyLabel}');
      _send(widget.input.keyUp(key));
      return;
    }
    debugPrint('session: key bar latched modifier ${key.keyLabel}');
    _send(widget.input.keyDown(key));
  }

  void _tapKey(LogicalKeyboardKey key) {
    debugPrint('session: key bar tap ${key.keyLabel}');
    _send(widget.input.keyDown(key));
    _send(widget.input.keyUp(key));
    if (_autoKeyboard && key == LogicalKeyboardKey.escape) _handleKeyboardClosed();
  }

  // Shift+Tab as one atomic chord: Claude Code's CLI cycles permission
  // modes with it, and a latched-shift + tab sequence is two taps to get
  // wrong. Shift is held only for the duration of the chord, and all four
  // events go out in one input command so the host cannot reorder them.
  void _tapShiftTab() {
    debugPrint('session: key bar chord Shift+Tab');
    _send(<InputEvent>[
      ...widget.input.keyDown(LogicalKeyboardKey.shiftLeft),
      ...widget.input.keyDown(LogicalKeyboardKey.tab),
      ...widget.input.keyUp(LogicalKeyboardKey.tab),
      ...widget.input.keyUp(LogicalKeyboardKey.shiftLeft),
    ]);
  }

  void _handleKeyEvent(KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      _send(widget.input.keyDown(event.logicalKey, repeat: event is KeyRepeatEvent));
    } else if (event is KeyUpEvent) {
      _send(widget.input.keyUp(event.logicalKey));
      if (_autoKeyboard && event.logicalKey == LogicalKeyboardKey.escape) _handleKeyboardClosed();
    }
  }

  // While the system IME is open the platform key pipeline still forwards
  // raw key events for keys the IME did not turn into text deltas (Baidu
  // and similar keyboards send Backspace this way). Forwarding the
  // non-text subset keeps delete and navigation working; text-producing
  // keys stay ignored so they cannot double-fire with IME deltas.
  // LogicalKeyboardKey overrides == without primitive equality, so the
  // passthrough set cannot be const (same constraint as KeyMapper).
  static final Set<LogicalKeyboardKey> _imePassthroughKeys = <LogicalKeyboardKey>{
    LogicalKeyboardKey.backspace,
    LogicalKeyboardKey.delete,
    LogicalKeyboardKey.escape,
    LogicalKeyboardKey.tab,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.home,
    LogicalKeyboardKey.end,
    LogicalKeyboardKey.pageUp,
    LogicalKeyboardKey.pageDown,
  };

  bool _handleImePassthroughKeyEvent(KeyEvent event) {
    if (widget.ime.composing || !_imePassthroughKeys.contains(event.logicalKey)) {
      return false;
    }
    debugPrint('session: IME passthrough key ${event.logicalKey.keyLabel}');
    _handleKeyEvent(event);
    return true;
  }

  // Keep the entire chord in one input batch, independent of IME state.
  List<InputEvent> _clipboardShortcut(String key) {
    final state = widget.coordinator.currentState;
    final os = state is SessionConnected ? state.info.hostOs.toLowerCase() : '';
    final modifier = os.startsWith('windows') || os.startsWith('linux') ? 'ControlLeft' : 'MetaLeft';
    return <InputEvent>[
      KeyInput(code: modifier, down: true),
      KeyInput(code: key, down: true),
      KeyInput(code: key, down: false),
      KeyInput(code: modifier, down: false),
    ];
  }

  void _toggleMacAppFullscreen() {
    if (!_macDesktop || widget.coordinator.pictureState.value != PictureState.ready) return;
    _holdTimer?.cancel();
    // Release sticky modifiers and cancel any pending paste. Keep this separate
    // from the chord: only the safety release may pass during a display switch.
    if (_keyboardVisible) {
      _handleKeyboardClosed();
    } else {
      _invalidateTextCheck();
      _send(widget.input.releaseAll());
      _armChromeTimer();
    }
    _send(const [
      KeyInput(code: 'ControlLeft', down: true),
      KeyInput(code: 'MetaLeft', down: true),
      KeyInput(code: 'KeyF', down: true),
      KeyInput(code: 'KeyF', down: false),
      KeyInput(code: 'MetaLeft', down: false),
      KeyInput(code: 'ControlLeft', down: false),
    ]);
  }

  void _clipboardNotice(String message, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.fromLTRB(12, 0, _wheel ? 66 : 12, 54),
        duration: Duration(milliseconds: action == null ? 1800 : 4000),
        content: Text(message),
        action: action,
      ));
  }

  Future<void> _saveCopy(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) _clipboardNotice(widget.strings.copied);
    } on PlatformException {
      if (mounted) _clipboardNotice(widget.strings.clipboardDenied);
    }
  }

  void _dismissEditMenu() {
    if (_editTarget != null && mounted) setState(() => _editTarget = null);
  }

  void _selectWord() {
    final target = _editTarget;
    if (!_online || target == null || target.selected) return;
    // Start a new click sequence. The original caret click must not turn
    // this double-click into a paragraph selection.
    _latchedModifiers.clear();
    _imeClient.resetEditingContext();
    _send([
      ...widget.input.releaseAll(),
      ...InputController.selectWord(MouseMoveInput(x: target.x, y: target.y)),
    ]);
    setState(() => _editTarget = (x: target.x, y: target.y, selected: true));
  }

  void _clearClipboardModifiers() {
    if (_latchedModifiers.isEmpty) return;
    // A held Option or Command changes the meaning of Paste and Backspace.
    setState(_latchedModifiers.clear);
    _send(widget.input.releaseAll());
  }

  Future<void> _copyRemote() async {
    if (!_online || _copying || _afterPaste != null) return;
    _dismissEditMenu();
    _clearClipboardModifiers();
    _copying = true;
    try {
      await _copySelection();
    } finally {
      _copying = false;
    }
  }

  Future<void> _copySelection() async {
    final generation = widget.coordinator.generation;
    debugPrint('session: copy tapped');
    final before = widget.coordinator.remoteClipboardRevision;
    _send(_clipboardShortcut('KeyC'));
    // A new copy can have exactly the same text as the previous selection.
    for (var i = 0; i < 15; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (!mounted || !_online || generation != widget.coordinator.generation) return;
      final text = widget.coordinator.receiveRemoteText();
      if (text != null && text.isNotEmpty && widget.coordinator.remoteClipboardRevision != before) {
        await _saveCopy(text);
        debugPrint('session: copy adopted pushed text, ${text.length} chars');
        return;
      }
    }
    // Identical content can be deduplicated by the host. Never silently
    // replace a phone clipboard with an unrelated earlier selection.
    final cached = widget.coordinator.receiveRemoteText();
    _clipboardNotice(
      widget.strings.clipboardEmpty,
      action: cached == null || cached.isEmpty ? null : SnackBarAction(
        label: widget.strings.previousCopy,
        onPressed: () {
          if (mounted && _online && generation == widget.coordinator.generation) {
            unawaited(_saveCopy(cached));
          }
        },
      ),
    );
  }

  void _cancelPaste() {
    if (_afterPaste == null) return;
    _afterPaste = null;
    widget.coordinator.cancelPaste();
  }

  Future<void> _pasteLocal() async {
    if (!_online || _afterPaste != null) return;
    _dismissEditMenu();
    _clearClipboardModifiers();
    _imeClient.resetEditingContext();
    _queuedTextLength = 0;
    final pending = _afterPaste = <InputEvent>[];
    try {
      await _sendPaste(pending);
    } finally {
      if (identical(_afterPaste, pending)) _afterPaste = null;
    }
  }

  Future<void> _sendPaste(List<InputEvent> pending) async {
    final generation = widget.coordinator.generation;
    bool current() => mounted && _online && generation == widget.coordinator.generation &&
        identical(_afterPaste, pending);
    ClipboardData? data;
    try {
      data = await readPasteText();
      if (data == null) return;
    } on Object {
      if (current()) _clipboardNotice(widget.strings.clipboardDenied);
      return;
    }
    if (!current()) return;
    final text = data.text;
    if (text == null || text.isEmpty) {
      _clipboardNotice(widget.strings.clipboardEmptyLocal);
      return;
    }
    final accepted = await widget.coordinator.preparePaste(text);
    if (!current()) return;
    if (!accepted) {
      _clipboardNotice(SessionCoordinator.exceedsClipboardLimit(text)
          ? widget.strings.pasteTooLarge
          : widget.strings.pasteFailed);
      return;
    }
    // Release Command before the first queued Backspace. A failed paste must
    // never turn a queued delete into an edit of the previously focused text.
    _afterPaste = null;
    _send([..._clipboardShortcut('KeyV'), ...pending]);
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
          if (!_online) return KeyEventResult.ignored;
          if (_keyboardVisible) {
            return _handleImePassthroughKeyEvent(event)
                ? KeyEventResult.handled
                : KeyEventResult.ignored;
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
                    Expanded(child: _desktop()),
                    _keyBar(),
                  ],
                )
              : Stack(
                  children: [
                    _desktop(),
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
                    GlassButton(
                      buttonKey: const Key('session.diagnostics'),
                      semanticsLabel: widget.strings.diagnostics,
                      onPressed: () {
                        if (widget.input.selecting) _send(widget.input.releaseAll());
                        _invalidateTextCheck();
                        widget.onOpenDiagnostics();
                      },
                      child: const Icon(Icons.insights),
                    ),
                    const SizedBox(width: 12),
                    GlassButton(
                      buttonKey: const Key('session.logout'),
                      semanticsLabel: widget.strings.logout,
                      onPressed: () {
                        _send(widget.input.releaseAll());
                        widget.onLogout();
                      },
                      child: const Icon(Icons.logout),
                    ),
                  ],
                );
              },
            ),
            IgnorePointer(child: _statusBanners(decoderFailed)),
          ],
        ),
      ),
    );
  }

  Widget _macAppFullscreen() {
    return ValueListenableBuilder<PictureState>(
      valueListenable: widget.coordinator.pictureState,
      builder: (context, picture, _) {
        if (picture != PictureState.ready) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(right: 8),
          child: _compactAction(
            const Key('session.macAppFullscreen'),
            widget.strings.macAppFullscreen,
            _toggleMacAppFullscreen,
            Icons.open_in_full,
          ),
        );
      },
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
              text: widget.strings.inputPaused,
              semanticsLabel: widget.strings.inputPaused,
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

  void _toggleWheel() {
    setState(() => _wheel = !_wheel);
    _armChromeTimer();
  }

  Widget _desktop() {
    return LayoutBuilder(builder: (context, constraints) {
      final size = constraints.biggest;
      final safe = MediaQuery.paddingOf(context);
      final bottom = _keyboardVisible ? 8.0 : safe.bottom + 40;
      final right = safe.right + 10;
      return ListenableBuilder(
        listenable: widget.input,
        child: _videoArea(),
        builder: (context, video) {
          final fitted = applyBoxFit(BoxFit.contain, widget.input.videoSize, size).destination;
          final roomBelow = (size.height - fitted.height) / 2;
          final roomBeside = (size.width - fitted.width) / 2;
          final gutter = right + ScrollWheelPanel.width + 6;
          // Prefer existing letterboxing. If the picture fills the screen,
          // lay out both the texture and touch mapper beside the wheel.
          final reserve = _wheel && (widget.input.zoomed ||
              (roomBelow < bottom + ScrollWheelPanel.height + 6 && roomBeside < gutter));
          return Stack(fit: StackFit.expand, children: [
            Padding(
              padding: EdgeInsets.only(right: reserve ? gutter : 0),
              child: video,
            ),
            Positioned.fill(
              child: ValueListenableBuilder<PictureState>(
                valueListenable: widget.coordinator.pictureState,
                builder: (context, state, _) {
                  // During transport loss the previous texture can still be
                  // marked ready. Hide it and absorb touches until reconnected.
                  if (!_online) {
                    return const ColoredBox(
                      key: Key('session.offlineShield'),
                      color: Colors.black,
                    );
                  }
                  if (state == PictureState.ready) return const SizedBox.shrink();
                  // Keep the texture mounted behind the shield. Its raster read
                  // dismisses the shield, without leaking a previous desktop.
                  final waiting = state == PictureState.waiting;
                  final text = switch (state) {
                    PictureState.noPackets => widget.strings.noScreenPackets,
                    PictureState.noOutput => widget.strings.noScreenPicture,
                    _ => widget.strings.waitingForVideo,
                  };
                  return ColoredBox(
                    color: Colors.black,
                    child: Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(text, textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white)),
                          if (!waiting)
                            TextButton(
                              key: const Key('session.retryPicture'),
                              onPressed: widget.coordinator.retryPicture,
                              child: Text(widget.strings.retry),
                            ),
                        ]),
                      ),
                    ),
                  );
                },
              ),
            ),
            if (_wheel)
              Positioned.fill(
                left: safe.left + 10,
                top: _keyboardVisible ? 8 : safe.top + 8,
                right: right,
                bottom: bottom,
                child: ScrollWheelPanel(
                  strings: widget.strings,
                  onScroll: (dy) {
                    if (_online) _send([WheelInput(dx: 0, dy: dy)]);
                  },
                ),
              ),
          ]);
        },
      );
    });
  }

  Widget _chrome() {
    final showClipboard = _keyboardVisible || _systemImeHidden || widget.onToggleLandscape != null;
    final content = SizedBox(
      height: 28,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            const SizedBox(width: 8),
            _displaySelector(),
            _compactAction(
              const Key('session.quality'),
              widget.strings.sessionQuality,
              _showQualitySheet,
              Icons.tune,
            ),
            if (_online) ...[
              _compactAction(
                const Key('session.wheel'),
                widget.strings.wheelMode,
                _toggleWheel,
                Icons.swap_vert,
                active: _wheel,
              ),
              const SizedBox(width: 8),
            ],
            if (_online) _compactAction(
              const Key('session.keyboard'),
              _keyboardVisible ? widget.strings.hideKeyboard : widget.strings.sessionKeyboard,
              _toggleKeyboard,
              _keyboardVisible ? Icons.keyboard_hide : Icons.keyboard,
            ),
            const SizedBox(width: 8),
            if (showClipboard) ...[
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
            ],
            if (_macDesktop) _macAppFullscreen(),
            if (showClipboard) ...[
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
                onSelected: (index) {
                  if (index != displays.current) {
                    _cancelPaste();
                    _dismissEditMenu();
                    _invalidateTextCheck();
                    // The display switch already releases held input.
                    if (_autoKeyboard) _hideKeyboard(releaseInput: false);
                  }
                  onSelectDisplay(index);
                },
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
                        Text(display.name.trim().isNotEmpty
                            ? display.name.trim()
                            : widget.strings.displayName(display.index + 1)),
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

  Widget _compactAction(Key key, String label, VoidCallback onPressed, IconData icon, {bool? active}) {
    return Semantics(
      label: label,
      button: true,
      toggled: active,
      child: SizedBox(
        key: key,
        width: 28,
        height: 28,
        child: Material(
          color: active == true ? const Color(0xff0969da) : FusionColors.glassFill(Theme.of(context).brightness),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(8),
            child: Icon(icon, size: 20, color: active == true ? Colors.white : null),
          ),
        ),
      ),
    );
  }

  Widget _keyBar() {
    final brightness = Theme.of(context).brightness;
    Widget keyCap(
      Key key,
      String label,
      VoidCallback onPressed, {
      bool latched = false,
    }) {
      return Padding(
        key: key,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: SizedBox(
          width: 44,
          height: 36,
          child: Material(
            color: latched
                ? FusionColors.success(brightness).withOpacity( 0.28)
                : FusionColors.glassFill(brightness),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            child: InkWell(
              onTap: onPressed,
              borderRadius: BorderRadius.circular(8),
              child: Center(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
            ),
          ),
        ),
      );
    }

    Widget iconCap(Key key, IconData icon, VoidCallback onPressed) {
      return Padding(
        key: key,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: SizedBox(
          width: 36,
          height: 36,
          child: Material(
            color: FusionColors.glassFill(brightness),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            child: InkWell(
              onTap: onPressed,
              borderRadius: BorderRadius.circular(8),
              child: Icon(icon, size: 18),
            ),
          ),
        ),
      );
    }

    final shortcuts = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          keyCap(
            const Key('session.keybar.escape'),
            'Esc',
            () => _tapKey(LogicalKeyboardKey.escape),
          ),
          keyCap(const Key('session.keybar.tab'), 'Tab', () => _tapKey(LogicalKeyboardKey.tab)),
          keyCap(const Key('session.keybar.shiftTab'), '⇧Tab', _tapShiftTab),
          keyCap(
            const Key('session.keybar.ctrl'),
            'Ctrl',
            () => _toggleLatchedModifier(LogicalKeyboardKey.controlLeft),
            latched: _latchedModifiers.contains(LogicalKeyboardKey.controlLeft),
          ),
          keyCap(
            const Key('session.keybar.alt'),
            'Alt',
            () => _toggleLatchedModifier(LogicalKeyboardKey.altLeft),
            latched: _latchedModifiers.contains(LogicalKeyboardKey.altLeft),
          ),
          keyCap(
            const Key('session.keybar.cmd'),
            'Cmd',
            () => _toggleLatchedModifier(LogicalKeyboardKey.metaLeft),
            latched: _latchedModifiers.contains(LogicalKeyboardKey.metaLeft),
          ),
          iconCap(
            const Key('session.keybar.copy'),
            Icons.content_copy,
            () => unawaited(_copyRemote()),
          ),
          iconCap(
            const Key('session.keybar.paste'),
            Icons.content_paste,
            () => unawaited(_pasteLocal()),
          ),
          const SizedBox(width: 12),
          iconCap(
            const Key('session.keybar.arrowLeft'),
            Icons.arrow_left,
            () => _tapKey(LogicalKeyboardKey.arrowLeft),
          ),
          iconCap(
            const Key('session.keybar.arrowUp'),
            Icons.arrow_drop_up,
            () => _tapKey(LogicalKeyboardKey.arrowUp),
          ),
          iconCap(
            const Key('session.keybar.arrowDown'),
            Icons.arrow_drop_down,
            () => _tapKey(LogicalKeyboardKey.arrowDown),
          ),
          iconCap(
            const Key('session.keybar.arrowRight'),
            Icons.arrow_right,
            () => _tapKey(LogicalKeyboardKey.arrowRight),
          ),
        ],
      ),
    );
    return SafeArea(
      top: false,
      child: Container(
        key: const Key('session.keybar'),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: [
            Expanded(child: shortcuts),
            IconButton(
              key: const Key('session.hideKeyboard'),
              tooltip: widget.strings.hideKeyboard,
              onPressed: _hideKeyboard,
              color: Colors.white,
              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
              icon: const Icon(Icons.keyboard_hide),
            ),
          ],
        ),
      ),
    );
  }

  Widget _videoArea() {
    return LayoutBuilder(
      builder: (context, constraints) {
        widget.input.layout(constraints.biggest);
        final surface = Semantics(
          container: true,
          label: 'Remote desktop video',
          child: Listener(
            key: const Key('session.videoTap'),
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) {
              _cancelPaste();
              _dismissEditMenu();
              _invalidateTextCheck();
              _chromeTimer?.cancel();
              _holdTimer?.cancel();
              if (widget.input.videoRect.contains(event.localPosition)) {
                _holdTimer = Timer(widget.input.longPressDelay, () {
                  if (!mounted || !_online) return;
                  final start = widget.input.startWordSelection(event.pointer);
                  if (start.isNotEmpty) {
                    _send(start);
                    unawaited(HapticFeedback.selectionClick());
                  }
                });
              }
              if (!_chromeVisible) setState(() => _chromeVisible = true);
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
              _holdTimer?.cancel();
              final events = widget.input.pointerUp(
                event.pointer,
                event.localPosition,
                event.timeStamp.inMilliseconds,
              );
              _send(events);
              if (_online && widget.input.selectionAnchor != null) {
                // A hold already selected text on the Mac. Leave the desktop
                // unobstructed and use the existing toolbar for copy/paste.
                _imeClient.resetEditingContext();
                _watchFocus();
              } else if (events case [
                final MouseMoveInput point,
                MouseButtonInput(button: 'left', down: true),
                MouseButtonInput(button: 'left', down: false),
              ]) {
                _imeClient.resetEditingContext();
                unawaited(_followTap(point));
              } else {
                _watchFocus();
              }
              if (events case [final MouseMoveInput point, MouseButtonInput(down: true), ...]) {
                setState(() => _tapTarget = point);
              }
              _armChromeTimer();
            },
            onPointerCancel: (event) {
              _holdTimer?.cancel();
              _send(widget.input.pointerCancel(event.pointer));
              _watchFocus();
              _armChromeTimer();
            },
            child: ListenableBuilder(
              listenable: Listenable.merge([widget.textureId, widget.input]),
              builder: (context, child) {
                final textureId = widget.textureId.value;
                if (textureId == null) {
                  return Container(
                    color: Colors.black,
                    alignment: Alignment.center,
                    child: Text(
                      widget.strings.waitingForVideo,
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
                    if (_tapTarget case final point?)
                      Positioned(
                        left: rect.left + point.x * rect.width - 13,
                        top: rect.top + point.y * rect.height - 13,
                        child: IgnorePointer(
                          key: const Key('session.tapTarget'),
                          child: TweenAnimationBuilder<double>(
                            key: ObjectKey(point),
                            tween: Tween(begin: 1.0, end: 0.0),
                            duration: const Duration(milliseconds: 450),
                            curve: Curves.easeIn,
                            onEnd: () {
                              if (mounted && identical(_tapTarget, point)) {
                                setState(() => _tapTarget = null);
                              }
                            },
                            builder: (context, opacity, child) =>
                                Opacity(opacity: opacity, child: child),
                            child: Container(
                              width: 26,
                              height: 26,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(color: Colors.white, width: 2),
                                boxShadow: const [
                                  BoxShadow(color: Colors.black45, blurRadius: 3),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        );
        final edit = _editTarget;
        final rect = widget.input.videoRect;
        final safe = MediaQuery.paddingOf(context);
        return Stack(fit: StackFit.expand, children: [
          surface,
          if (edit != null && _online)
            SessionEditMenu(
              anchor: Offset(rect.left + rect.width * edit.x, rect.top + rect.height * edit.y),
              insets: EdgeInsets.fromLTRB(
                safe.left + 8,
                _keyboardVisible ? 4 : safe.top + 56,
                safe.right + 8,
                _keyboardVisible ? 4 : safe.bottom + 40,
              ),
              strings: widget.strings,
              onSelectWord: _selectWord,
              onCopy: edit.selected ? () => unawaited(_copyRemote()) : null,
              onPaste: () => unawaited(_pasteLocal()),
            ),
        ]);
      },
    );
  }

  void _send(List<InputEvent> events) {
    if (events.isEmpty) return;
    _dismissEditMenu();
    if (events.first is KeyInput || events.first is TextInput) {
      _invalidateTextCheck();
      _watchFocus();
      final pending = _afterPaste;
      if (pending != null) {
        // Bound the batch below the 64 KiB control-frame limit. On overflow
        // cancel the whole edit instead of replaying only part of a chord.
        for (final event in events.whereType<TextInput>()) {
          _queuedTextLength += event.text.length;
        }
        if (pending.length + events.length > 512 || _queuedTextLength > 12 * 1024) {
          _cancelPaste();
          _latchedModifiers.clear();
          widget.onInputEvents(widget.input.releaseAll());
          _clipboardNotice(widget.strings.pasteFailed);
          return;
        }
        pending.addAll(events);
        return;
      }
    } else {
      _cancelPaste();
    }
    widget.onInputEvents(events);
  }
}
