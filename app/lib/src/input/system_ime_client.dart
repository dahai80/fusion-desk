import 'dart:async';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' as services;
import 'package:flutter/widgets.dart' show StringCharacters;

import 'ime_bridge.dart';
import 'input_controller.dart';

final class SystemImeClient implements services.DeltaTextInputClient {
  SystemImeClient({
    required this.ime,
    required this.input,
    required this.onInputEvents,
    required this.onClosed,
  });

  final ImeBridge ime;
  final InputController input;
  final void Function(List<InputEvent> events) onInputEvents;
  final void Function() onClosed;
  services.TextInputConnection? _connection;
  services.TextEditingValue _value = services.TextEditingValue.empty;

  // An empty field makes some soft keyboards stop reporting Backspace.
  // The guard belongs to this client only. Never mirror the remote document.
  static const _guard = services.TextEditingValue(
    text: '\u200b',
    selection: services.TextSelection.collapsed(offset: 1),
  );
  static const _maxContext = 64;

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
    _value = _guard;
    ime.cancelComposition();
    debugPrint('ime: attaching delta text input client');
    final connection = services.TextInput.attach(
      this,
      const services.TextInputConfiguration(
        inputType: services.TextInputType.text,
        enableDeltaModel: true,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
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
    ime.cancelComposition();
    if (connection.attached) {
      // Hide while this client still owns the iOS keyboard. A stale client
      // must never dismiss a field opened by a different route.
      unawaited(services.SystemChannels.textInput.invokeMethod<void>('TextInput.hide'));
      connection.close();
    }
  }

  void resetEditingContext() {
    if (!isOpen) return;
    ime.cancelComposition();
    _value = _guard;
    _connection!.setEditingState(_value);
  }

  @override
  void updateEditingValueWithDeltas(List<services.TextEditingDelta> textEditingDeltas) {
    if (!isOpen) return;
    var value = _value;
    for (final delta in textEditingDeltas) {
      final next = delta.apply(value);
      if (_compositionOf(next).isEmpty) {
        final composing = _compositionOf(value);
        switch (delta) {
          case services.TextEditingDeltaInsertion(:final textInserted):
            _commit(textInserted);
          case services.TextEditingDeltaReplacement(:final replacementText, :final replacedRange):
            if (composing.isEmpty) {
              _erase(delta.oldText, replacedRange, replacing: replacementText.isNotEmpty);
            }
            // A full marked-range replacement may include our sentinel.
            // A zero-width space deliberately pasted within text is data.
            final includesGuard = replacedRange.start == 0 &&
                replacedRange.end > 0 &&
                delta.oldText.startsWith(_guard.text) &&
                replacementText.startsWith(_guard.text);
            final committed = includesGuard ? replacementText.substring(1) : replacementText;
            if (committed.isNotEmpty) _commit(committed);
          case services.TextEditingDeltaDeletion(:final deletedRange):
            if (composing.isEmpty) _erase(delta.oldText, deletedRange);
          case services.TextEditingDeltaNonTextUpdate():
            if (composing.isNotEmpty) _commit(composing);
        }
      }
      value = next;
      ime.updateComposition(_compositionOf(value));
    }
    _value = value;
    // Resync once per batch. Rewriting marked text disrupts Chinese candidates.
    if (!ime.composing &&
        (value.text.isEmpty ||
            value.text.length > _maxContext ||
            value.selection.extentOffset == 0)) {
      resetEditingContext();
    }
  }

  void _erase(String oldText, services.TextRange range, {bool replacing = false}) {
    if (range.isCollapsed) return;
    // An old snapshot from before a context reset can still be in flight.
    // It must not turn a single delete into thousands of remote key presses.
    if (range.end - range.start > _maxContext) {
      if (!replacing) _key(services.LogicalKeyboardKey.backspace);
      return;
    }
    var deleted = range.textInside(oldText);
    if (range.start == 0 && deleted.startsWith(_guard.text)) {
      deleted = deleted.substring(_guard.text.length);
      // Only the guard was erased. This is the next remote Backspace, unless
      // the keyboard replaced the entire shadow with new text.
      if (deleted.isEmpty && !replacing) {
        _key(services.LogicalKeyboardKey.backspace);
        return;
      }
    }
    // UIKit and Flutter offsets count UTF-16 units, the remote editor deletes
    // grapheme clusters. A family emoji must not erase its neighbours.
    for (final _ in deleted.characters) {
      _key(services.LogicalKeyboardKey.backspace);
    }
  }

  String _compositionOf(services.TextEditingValue value) {
    final range = value.composing;
    if (!range.isValid || range.isCollapsed || range.end > value.text.length) {
      return '';
    }
    return range.textInside(value.text);
  }

  void _commit(String text) {
    ime.commit(text);
    input.applyComposition(ime);
    final events = input.flushCommittedText(ime);
    debugPrint('ime: committing text emittedEvents=${events.length}');
    onInputEvents(events);
  }

  void _key(services.LogicalKeyboardKey key) {
    onInputEvents(<InputEvent>[...input.keyDown(key), ...input.keyUp(key)]);
  }

  @override
  void performAction(services.TextInputAction action) {
    _key(services.LogicalKeyboardKey.enter);
  }

  @override
  void connectionClosed() {
    _connection = null;
    _value = services.TextEditingValue.empty;
    ime.cancelComposition();
    debugPrint('ime: system keyboard connection closed');
    onClosed();
  }

  @override
  void updateEditingValue(services.TextEditingValue value) {
    // Some platform keyboards send a full snapshot despite enableDeltaModel.
    if (!isOpen || value == _value) return;
    final old = _value.text;
    final text = value.text;
    // Compare complete characters. Two different emoji can start with the
    // same UTF-16 surrogate, and a marked prefix has never reached the host.
    final marked = _compositionOf(_value).isNotEmpty;
    final before = marked ? _value.composing.start : old.length;
    var start = 0;
    final leading = text.characters.iterator;
    for (final char in old.characters) {
      if (start + char.length > before || !leading.moveNext() || leading.current != char) break;
      start += char.length;
    }
    var end = old.length;
    var tail = text.length;
    final after = marked ? _value.composing.end : start;
    final left = old.characters.iteratorAtEnd;
    final right = text.characters.iteratorAtEnd;
    while (end > after &&
        tail > start &&
        left.moveBack() &&
        right.moveBack() &&
        left.current == right.current) {
      if (end - left.current.length < after || tail - right.current.length < start) break;
      end -= left.current.length;
      tail -= right.current.length;
    }
    updateEditingValueWithDeltas([
      if (old == text)
        services.TextEditingDeltaNonTextUpdate(
          oldText: old,
          selection: value.selection,
          composing: value.composing,
        )
      else
        services.TextEditingDeltaReplacement(
          oldText: old,
          replacementText: text.substring(start, tail),
          replacedRange: services.TextRange(start: start, end: end),
          selection: value.selection,
          composing: value.composing,
        ),
    ]);
  }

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
  void performSelector(String selectorName) {
    if (!isOpen || ime.composing) return;
    switch (selectorName) {
      case 'deleteBackward:':
        _key(services.LogicalKeyboardKey.backspace);
      case 'deleteForward:':
        _key(services.LogicalKeyboardKey.delete);
    }
  }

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
