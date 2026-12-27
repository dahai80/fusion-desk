import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'coordinates.dart';
import 'gesture_state.dart';
import 'ime_bridge.dart';
import 'key_mapper.dart';

sealed class InputEvent {
    const InputEvent();

    Map<String, Object> toJson();
}

final class MouseMoveInput extends InputEvent {
    const MouseMoveInput({required this.x, required this.y});

    final double x;
    final double y;

    @override
    Map<String, Object> toJson() {
        return <String, Object>{'type': 'mouseMove', 'x': x, 'y': y};
    }
}

final class MouseButtonInput extends InputEvent {
    const MouseButtonInput({required this.button, required this.down});

    final String button;
    final bool down;

    @override
    Map<String, Object> toJson() {
        return <String, Object>{'type': 'mouseButton', 'button': button, 'down': down};
    }
}

final class WheelInput extends InputEvent {
    const WheelInput({required this.dx, required this.dy});

    final double dx;
    final double dy;

    @override
    Map<String, Object> toJson() {
        // airhand-proto deserializes Wheel as i16. Even 0.0 fails the
        // integer JSON contract and drops the entire input batch.
        return <String, Object>{
            'type': 'wheel',
            'dx': dx.clamp(-32768, 32767).round(),
            'dy': dy.clamp(-32768, 32767).round(),
        };
    }
}

final class KeyInput extends InputEvent {
    const KeyInput({required this.code, required this.down});

    final String code;
    final bool down;

    @override
    Map<String, Object> toJson() {
        return <String, Object>{'type': 'key', 'code': code, 'down': down};
    }
}

final class TextInput extends InputEvent {
    const TextInput({required this.text});

    final String text;

    @override
    Map<String, Object> toJson() {
        return <String, Object>{'type': 'text', 'text': text};
    }
}

final class SystemInput extends InputEvent {
    const SystemInput({required this.action});

    final String action;

    @override
    Map<String, Object> toJson() {
        return <String, Object>{'type': 'system', 'action': action};
    }
}

final class ReleaseAllInput extends InputEvent {
    const ReleaseAllInput();

    @override
    Map<String, Object> toJson() {
        return <String, Object>{'type': 'releaseAll'};
    }
}

/// Owns remote input state: viewport mapping, gestures, keyboard, and IME
/// routing. Handlers return the protocol events to send; local-only
/// transforms (pinch/pan) go through the onViewportTransform callback.
final class InputController extends ChangeNotifier {
    InputController({
        ViewportMapper? mapper,
        GestureEngine? gestures,
        ImeBridge? ime,
        this.wheelScale = 0.2,
        this.onViewportTransform,
    }) : _mapper = mapper ?? ViewportMapper(videoWidth: 1920, videoHeight: 1080),
         _gestures = gestures ?? GestureEngine() {
        // Body assignment keeps the public parameter name off the field.
        _ime = ime;
    }

    static const Set<String> systemActions = <String>{
        'back', 'home', 'recents', 'notifications', 'quickSettings',
        'screenshot', 'lockScreen', 'powerMenu', 'volumeUp', 'volumeDown',
    };

    final ViewportMapper _mapper;
    Size _viewSize = Size.zero;
    double _zoom = 1;
    RemotePoint _focus = const RemotePoint(0.5, 0.5);
    bool _selecting = false;
    final GestureEngine _gestures;
    ImeBridge? _ime;
    final double wheelScale;
    final void Function(double scaleDelta, Offset panDelta)? onViewportTransform;

    int _generation = 0;
    final Set<String> _pressed = <String>{};

    VideoRect get videoRect => _mapper.videoRect;
    Size get videoSize => _mapper.videoSize;
    bool get selecting => _selecting;
    RemotePoint? _selectionAnchor;
    RemotePoint? get selectionAnchor => _selectionAnchor;
    bool get zoomed => _zoom > 1;
    Duration get longPressDelay => Duration(milliseconds: _gestures.longPressMs);
    List<InputEvent> startWordSelection(int pointer) => _translate(_gestures.startWordSelection(pointer));

    int get generation => _generation;

    Set<String> get pressedCodes => Set.unmodifiable(_pressed);

    void layout(Size viewSize) {
        if (_viewSize == viewSize) return;
        _viewSize = viewSize;
        _layoutMapper();
    }

    /// Updates the remote video size the coordinate mapper maps into.
    void updateVideoSize(double width, double height) {
        if (_mapper.updateVideoSize(width, height)) {
            notifyListeners();
        }
    }

    void applyViewportTransform(double scaleDelta, Offset panDelta, {Offset? focalPoint}) {
        final rect = videoRect;
        if (rect.width <= 0 || rect.height <= 0) return;
        final center = _viewSize.center(Offset.zero);
        final focal = focalPoint ?? center;
        final nextZoom = (_zoom * scaleDelta).clamp(1.0, 8.0);
        final ratio = nextZoom / _zoom;
        // Keep the same remote point under the fingers. Use the actual,
        // clamped rectangle so a drag reverses immediately at an edge.
        final previous = focal - panDelta;
        _focus = RemotePoint(
            (previous.dx - rect.left + (center.dx - focal.dx) / ratio) / rect.width,
            (previous.dy - rect.top + (center.dy - focal.dy) / ratio) / rect.height,
        );
        _zoom = nextZoom;
        _layoutMapper();
        _focus = _mapper.toRemoteClamped(center);
        notifyListeners();
    }

    void _layoutMapper() {
        _mapper.layout(
            viewWidth: _viewSize.width,
            viewHeight: _viewSize.height,
            zoom: _zoom,
            focus: _focus,
        );
    }

    List<InputEvent> pointerDown(int pointer, Offset position, int timeMs) {
        return _translate(_gestures.down(pointer, position.dx, position.dy, timeMs, zoomed: _zoom > 1));
    }

    List<InputEvent> pointerMove(int pointer, Offset position, int timeMs) {
        return _translate(_gestures.move(pointer, position.dx, position.dy, timeMs));
    }

    List<InputEvent> pointerUp(int pointer, Offset position, int timeMs) {
        final outputs = _gestures.up(pointer, position.dx, position.dy, timeMs);
        _selectionAnchor = null;
        for (final output in outputs) {
            if (output is GestureSelectWord) {
                _selectionAnchor = _mapper.toRemote(output.position);
            } else if (output is GestureSelectionEnd && _selecting) {
                _selectionAnchor = _mapper.toRemoteClamped(position);
            }
        }
        return _translate(outputs);
    }

    /// The menu can outlive a keyboard resize. Use the original normalized
    /// click position even if the video has since moved on the phone.
    static List<InputEvent> selectWord(MouseMoveInput at) => <InputEvent>[
        at,
        for (var i = 0; i < 2; i++) ...[
            const MouseButtonInput(button: 'left', down: true),
            const MouseButtonInput(button: 'left', down: false),
        ],
    ];

    List<InputEvent> pointerCancel(int pointer) {
        return _translate(_gestures.cancel(pointer));
    }

    List<InputEvent> keyDown(LogicalKeyboardKey key, {bool repeat = false}) {
        final code = KeyMapper.webCode(key);
        if (code == null) {
            return const [];
        }
        final ime = _ime;
        if (ime != null && ime.composing) {
            // The IME owns text while composing: printable keys are swallowed
            // so committed text is never duplicated by physical key events.
            // Modifiers stay tracked locally but are not sent either.
            if (KeyMapper.modifierCodes.contains(code)) {
                _pressed.add(code);
            }
            return const [];
        }
        if (!repeat) {
            _pressed.add(code);
        }
        if (KeyMapper.modifierCodes.contains(code)) {
            return <InputEvent>[KeyInput(code: code, down: true)];
        }
        return <InputEvent>[KeyInput(code: code, down: true)];
    }

    List<InputEvent> keyUp(LogicalKeyboardKey key) {
        final code = KeyMapper.webCode(key);
        if (code == null) {
            return const [];
        }
        final ime = _ime;
        if (ime != null && ime.composing) {
            _pressed.remove(code);
            return const [];
        }
        if (!_pressed.remove(code)) {
            return const [];
        }
        return <InputEvent>[KeyInput(code: code, down: false)];
    }

    List<InputEvent> systemAction(String action) {
        if (!systemActions.contains(action)) {
            return const [];
        }
        return <InputEvent>[SystemInput(action: action)];
    }

    /// Composition updates are local-only and never produce remote events.
    List<InputEvent> applyComposition(ImeBridge ime) {
        _ime = ime;
        ime.attachGeneration(_generation);
        return const [];
    }

    /// Sends committed text exactly once, and only if it was produced under
    /// the current generation. A stale composition cannot target a new
    /// session.
    List<InputEvent> flushCommittedText(ImeBridge ime) {
        if (ime.generation != _generation) {
            ime.discard();
            return const [];
        }
        final text = ime.takeCommitted();
        if (text == null || text.isEmpty) {
            return const [];
        }
        return <InputEvent>[TextInput(text: text)];
    }

    /// Releases every held key and gesture state. Used when opening the
    /// menu, disconnecting, backgrounding, or changing generations.
    List<InputEvent> releaseAll() {
        _ime?.cancelComposition();
        _pressed.clear();
        _selecting = false;
        _selectionAnchor = null;
        _gestures.reset();
        return const <InputEvent>[ReleaseAllInput()];
    }

    List<InputEvent> openMenu() {
        return releaseAll();
    }

    List<InputEvent> onAppBackground() {
        return releaseAll();
    }

    List<InputEvent> newGeneration() {
        _generation++;
        _ime?.cancelComposition();
        return releaseAll();
    }

    void resetViewport() {
        _zoom = 1;
        _focus = const RemotePoint(0.5, 0.5);
        _layoutMapper();
        notifyListeners();
    }

    List<InputEvent> _translate(List<GestureOutput> outputs) {
        final events = <InputEvent>[];
        for (final output in outputs) {
            switch (output) {
                case GestureTap(:final position):
                    final remote = _mapper.toRemote(position);
                    if (remote == null) {
                        // Clicks outside the video are dropped entirely.
                        break;
                    }
                    // One button pair per tap; a double tap arrives as two
                    // taps, matching the web client's raw click stream. The
                    // gesture's clicks field is informational only.
                    events.add(MouseMoveInput(x: remote.x, y: remote.y));
                    events
                      ..add(const MouseButtonInput(button: 'left', down: true))
                      ..add(const MouseButtonInput(button: 'left', down: false));
                case GestureRightTap(:final position):
                    final remote = _mapper.toRemote(position);
                    if (remote == null) {
                        break;
                    }
                    events
                      ..add(MouseMoveInput(x: remote.x, y: remote.y))
                      ..add(const MouseButtonInput(button: 'right', down: true))
                      ..add(const MouseButtonInput(button: 'right', down: false));
                case GestureSelectWord(:final position):
                    final remote = _mapper.toRemote(position);
                    if (remote == null) break;
                    events.addAll(selectWord(MouseMoveInput(x: remote.x, y: remote.y)));
                case GestureSelectionStart(:final position, :final word):
                    final remote = _mapper.toRemote(position);
                    if (remote == null) break;
                    _selecting = true;
                    events.add(MouseMoveInput(x: remote.x, y: remote.y));
                    // Hold the second click so dragging extends the word selection.
                    if (word) {
                        events
                          ..add(const MouseButtonInput(button: 'left', down: true))
                          ..add(const MouseButtonInput(button: 'left', down: false));
                    }
                    events.add(const MouseButtonInput(button: 'left', down: true));
                case GestureSelectionEnd():
                    if (_selecting) {
                        _selecting = false;
                        events.add(const MouseButtonInput(button: 'left', down: false));
                    }
                case GestureMove(:final position, :final delta):
                    if (_zoom > 1 && !_selecting) {
                        applyViewportTransform(1, delta);
                        onViewportTransform?.call(1, delta);
                        break;
                    }
                    final remote = _mapper.toRemoteClamped(position);
                    events.add(MouseMoveInput(x: remote.x, y: remote.y));
                case GestureScroll(:final dx, :final dy):
                    events.add(WheelInput(dx: dx * wheelScale, dy: dy * wheelScale));
                case GesturePinch(:final scaleDelta, :final panDelta, :final focalPoint):
                    applyViewportTransform(scaleDelta, panDelta, focalPoint: focalPoint);
                    onViewportTransform?.call(scaleDelta, panDelta);
            }
        }
        return events;
    }
}
