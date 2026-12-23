import 'dart:async';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' as services;

import 'ime_bridge.dart';
import 'input_controller.dart';

final class SystemImeClient implements services.DeltaTextInputClient {
  SystemImeClient({
    required this._ime,
    required this._input,
    required this._onInputEvents,
    required this.onClosed,
  });

  final ImeBridge _ime;
  final InputController _input;
  final void Function(List<InputEvent> events) _onInputEvents;
  final void Function() onClosed;
  services.TextInputConnection? _connection;
  services.TextEditingValue _value = services.TextEditingValue.empty;

  bool get isOpen => _connection?.attached ?? false;

  @override
  services.TextEditingValue? get currentTextEditingValue => _value;

  @override
  services.AutofillScope? get currentAutofillScope => null;

  void show() {
    if (isOpen) {
      _connection?.show();
      return;
    }
    _value = services.TextEditingValue.empty;
    _ime.cancelComposition();
    debugPrint('ime: attaching delta text input client');
    final connection = services.TextInput.attach(
      this,
      const services.TextInputConfiguration(
        inputType: services.TextInputType.text,
        enableDeltaModel: true,
        autocorrect: false,
        enableSuggestions: false,
        enableInlinePrediction: false,
      ),
    );
    _connection = connection;
    connection.setEditingState(_value);
    connection.show();
    debugPrint('ime: system keyboard requested; attached=$isOpen');
  }

  void close() {
    final connection = _connection;
    if (connection == null) {
      return;
    }
    debugPrint('ime: closing system keyboard client');
    _connection = null;
    _value = services.TextEditingValue.empty;
    _ime.cancelComposition();
    if (connection.attached) {
      // Hide while this client still owns the iOS keyboard. A stale client
      // must never dismiss a field opened by a different route.
      unawaited(services.SystemChannels.textInput.invokeMethod<void>('TextInput.hide'));
      connection.close();
    }
  }

  @override
  void updateEditingValueWithDeltas(List<services.TextEditingDelta> textEditingDeltas) {
    debugPrint('ime: received deltas=${textEditingDeltas.length}; attached=$isOpen');
    var value = _value;
    for (final delta in textEditingDeltas) {
      final wasComposing = _compositionOf(value).isNotEmpty;
      final next = delta.apply(value);
      final isComposing = _compositionOf(next).isNotEmpty;
      debugPrint(
        'ime: delta type=${delta.runtimeType}; '
        'wasComposing=$wasComposing; isComposing=$isComposing; '
        'compositionLength=${_compositionOf(next).length}',
      );
      if (!isComposing) {
        switch (delta) {
          case services.TextEditingDeltaInsertion(:final textInserted):
            _commit(textInserted);
          case services.TextEditingDeltaReplacement(:final replacementText, :final replacedRange):
            if (wasComposing || replacedRange.isCollapsed) {
              _commit(replacementText);
            } else {
              // Committed text is being replaced: remove the replaced range
              // remotely before committing the new text.
              for (var i = 0; i < replacedRange.end - replacedRange.start; i++) {
                _key(services.LogicalKeyboardKey.backspace);
              }
              _commit(replacementText);
            }
          case services.TextEditingDeltaDeletion(:final deletedRange):
            if (!wasComposing && !deletedRange.isCollapsed) {
              for (var i = 0; i < deletedRange.end - deletedRange.start; i++) {
                _key(services.LogicalKeyboardKey.backspace);
              }
            }
          case services.TextEditingDeltaNonTextUpdate():
            if (wasComposing) {
              _commit(_compositionOf(value));
            }
        }
      }
      value = next;
    }
    _value = value;
    _ime.updateComposition(_compositionOf(value));
  }

  String _compositionOf(services.TextEditingValue value) {
    final range = value.composing;
    if (!range.isValid || range.isCollapsed) {
      return '';
    }
    return range.textInside(value.text);
  }

  void _commit(String text) {
    _ime.commit(text);
    _input.applyComposition(_ime);
    final events = _input.flushCommittedText(_ime);
    debugPrint('ime: committing text emittedEvents=${events.length}');
    _onInputEvents(events);
  }

  void _key(services.LogicalKeyboardKey key) {
    _onInputEvents(<InputEvent>[..._input.keyDown(key), ..._input.keyUp(key)]);
  }

  @override
  void performAction(services.TextInputAction action) {
    _key(services.LogicalKeyboardKey.enter);
  }

  @override
  void connectionClosed() {
    _connection = null;
    _value = services.TextEditingValue.empty;
    _ime.cancelComposition();
    debugPrint('ime: system keyboard connection closed');
    onClosed();
  }

  @override
  void updateEditingValue(services.TextEditingValue value) {}

  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}

  @override
  void insertContent(services.KeyboardInsertedContent content) {}

  @override
  void updateFloatingCursor(services.RawFloatingCursorPoint point) {}

  @override
  void showAutocorrectionPromptRect(int start, int end) {}

  @override
  void showToolbar() {}

  @override
  void insertTextPlaceholder(Size size) {}

  @override
  void removeTextPlaceholder() {}

  @override
  void performSelector(String selectorName) {}

  @override
  bool onFocusReceived() {
    debugPrint('ime: native focus received; attached=$isOpen');
    return true;
  }

  @override
  void didChangeInputControl(
    services.TextInputControl? oldControl,
    services.TextInputControl? newControl,
  ) {}
}
