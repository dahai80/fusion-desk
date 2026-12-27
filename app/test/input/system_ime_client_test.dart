import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/input/coordinates.dart';
import 'package:fusion_desk/src/input/ime_bridge.dart';
import 'package:fusion_desk/src/input/input_controller.dart';
import 'package:fusion_desk/src/input/system_ime_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ImeBridge ime;
  late InputController input;
  late List<Map<String, Object>> sent;
  late List<MethodCall> calls;
  var closeNotifications = 0;

  SystemImeClient createClient() {
    return SystemImeClient(
      ime: ime,
      input: input,
      onInputEvents: (events) {
        for (final event in events) {
          sent.add(event.toJson());
        }
      },
      onClosed: () => closeNotifications++,
    );
  }

  Future<void> sendDelta(Map<String, Object?> delta) async {
    final message = const JSONMessageCodec().encodeMessage(<String, Object?>{
      'method': 'TextInputClient.updateEditingStateWithDeltas',
      'args': <Object?>[
        -1,
        <String, Object?>{
          'deltas': <Object?>[delta],
        },
      ],
    });
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.textInput.name,
      message,
      (_) {},
    );
  }

  Map<String, Object?> insertion(
    String oldText,
    int start,
    String text, {
    int composingBase = -1,
    int composingExtent = -1,
  }) {
    return <String, Object?>{
      'oldText': oldText,
      'deltaText': text,
      'deltaStart': start,
      'deltaEnd': start,
      'selectionBase': start + text.length,
      'selectionExtent': start + text.length,
      'selectionAffinity': 'TextAffinity.downstream',
      'selectionIsDirectional': false,
      'composingBase': composingBase,
      'composingExtent': composingExtent,
    };
  }

  setUp(() {
    ime = ImeBridge();
    input = InputController(mapper: ViewportMapper(videoWidth: 1920, videoHeight: 1080), ime: ime);
    sent = <Map<String, Object>>[];
    calls = <MethodCall>[];
    closeNotifications = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.textInput,
      (call) async {
        calls.add(call);
        return null;
      },
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.textInput,
      null,
    );
  });

  test('show attaches a delta client, initializes state, then shows the IME', () {
    final client = createClient();
    client.show();
    addTearDown(client.close);

    expect(calls.map((call) => call.method).toList(), <String>[
      'TextInput.setClient',
      'TextInput.setEditingState',
      'TextInput.show',
    ]);
    final arguments = calls.first.arguments as List<Object?>;
    expect(arguments[1], isA<Map<Object?, Object?>>());
    final configuration = arguments[1]! as Map<Object?, Object?>;
    expect(configuration['enableDeltaModel'], isTrue);
    final inputType = configuration['inputType']! as Map<Object?, Object?>;
    expect(inputType['name'], 'TextInputType.text');
    expect(configuration['autocorrect'], isFalse);
    expect(configuration['enableSuggestions'], isFalse);
    expect(client.isOpen, isTrue);
  });

  test('composing replacements stay local and committed text sends once', () async {
    final client = createClient();
    client.show();
    addTearDown(client.close);

    await sendDelta(insertion('', 0, 'n', composingBase: 0, composingExtent: 1));
    await sendDelta(<String, Object?>{
      'oldText': 'n',
      'deltaText': 'ni',
      'deltaStart': 0,
      'deltaEnd': 1,
      'selectionBase': 2,
      'selectionExtent': 2,
      'selectionAffinity': 'TextAffinity.downstream',
      'selectionIsDirectional': false,
      'composingBase': 0,
      'composingExtent': 2,
    });
    expect(ime.composing, isTrue);
    expect(sent, isEmpty);

    await sendDelta(<String, Object?>{
      'oldText': 'ni',
      'deltaText': '你好',
      'deltaStart': 0,
      'deltaEnd': 2,
      'selectionBase': 2,
      'selectionExtent': 2,
      'selectionAffinity': 'TextAffinity.downstream',
      'selectionIsDirectional': false,
      'composingBase': -1,
      'composingExtent': -1,
    });
    await sendDelta(insertion('你好', 2, '!'));

    expect(sent.where((event) => event['type'] == 'text').toList(), <Map<String, Object>>[
      <String, Object>{'type': 'text', 'text': '你好'},
      <String, Object>{'type': 'text', 'text': '!'},
    ]);
  });

  test('nontext composition completion commits previous composition once', () async {
    final client = createClient();
    client.show();
    addTearDown(client.close);

    await sendDelta(insertion('', 0, 'ni', composingBase: 0, composingExtent: 2));
    await sendDelta(<String, Object?>{
      'oldText': 'ni',
      'deltaText': '你好',
      'deltaStart': 0,
      'deltaEnd': 2,
      'selectionBase': 2,
      'selectionExtent': 2,
      'selectionAffinity': 'TextAffinity.downstream',
      'selectionIsDirectional': false,
      'composingBase': 0,
      'composingExtent': 2,
    });
    expect(sent, isEmpty);

    await sendDelta(<String, Object?>{
      'oldText': '你好',
      'deltaText': '',
      'deltaStart': -1,
      'deltaEnd': -1,
      'selectionBase': 2,
      'selectionExtent': 2,
      'selectionAffinity': 'TextAffinity.downstream',
      'selectionIsDirectional': false,
      'composingBase': -1,
      'composingExtent': -1,
    });

    expect(sent.where((event) => event['type'] == 'text').toList(), <Map<String, Object>>[
      <String, Object>{'type': 'text', 'text': '你好'},
    ]);
    expect(ime.composing, isFalse);

    await sendDelta(<String, Object?>{
      'oldText': '你好',
      'deltaText': '',
      'deltaStart': -1,
      'deltaEnd': -1,
      'selectionBase': 2,
      'selectionExtent': 2,
      'selectionAffinity': 'TextAffinity.downstream',
      'selectionIsDirectional': false,
      'composingBase': -1,
      'composingExtent': -1,
    });
    expect(sent.where((event) => event['type'] == 'text'), hasLength(1));
  });

  test('nontext completion commits only the previous composition', () async {
    final client = createClient();
    client.show();
    addTearDown(client.close);
    await sendDelta(insertion('', 0, 'a'));
    await sendDelta(insertion('a', 1, 'ni', composingBase: 1, composingExtent: 3));
    sent.clear();

    await sendDelta(<String, Object?>{
      'oldText': 'ani',
      'deltaText': '',
      'deltaStart': -1,
      'deltaEnd': -1,
      'selectionBase': 3,
      'selectionExtent': 3,
      'selectionAffinity': 'TextAffinity.downstream',
      'selectionIsDirectional': false,
      'composingBase': -1,
      'composingExtent': -1,
    });

    expect(sent.where((event) => event['type'] == 'text').toList(), <Map<String, Object>>[
      <String, Object>{'type': 'text', 'text': 'ni'},
    ]);
  });

  Map<String, Object?> deletion(String oldText, int start, int end) {
    return <String, Object?>{
      ...insertion(oldText, start, ''),
      'deltaEnd': end,
    };
  }

  test('the native keyboard can delete on a fresh connection and after every refill', () async {
    final client = createClient()..show();
    addTearDown(client.close);
    for (var i = 0; i < 32; i++) {
      final value = client.currentTextEditingValue!;
      expect(value.text, isNotEmpty);
      expect(value.selection, TextSelection.collapsed(offset: value.text.length));
      expect(calls.lastWhere((call) => call.method == 'TextInput.setEditingState').arguments,
          value.toJSON());
      await sendDelta(deletion(value.text, value.text.length - 1, value.text.length));
    }
    expect(sent, [
      for (var i = 0; i < 32; i++) ...[
        {'type': 'key', 'code': 'Backspace', 'down': true},
        {'type': 'key', 'code': 'Backspace', 'down': false},
      ],
    ]);
    expect(input.pressedCodes, isEmpty);
  });

  test('a long IME paste is sent once and never becomes the keyboard shadow buffer', () async {
    final client = createClient()..show();
    addTearDown(client.close);
    final original = client.currentTextEditingValue!.text;
    final text = '中文👩🏽‍💻\n' * 10000;
    await sendDelta(insertion(original, original.length, text));
    expect(sent.single, {'type': 'text', 'text': text});
    final after = client.currentTextEditingValue!;
    expect(after.text.length, inInclusiveRange(1, 64));
    await sendDelta(deletion(after.text, after.text.length - 1, after.text.length));
    expect(sent.skip(1), [
      {'type': 'key', 'code': 'Backspace', 'down': true},
      {'type': 'key', 'code': 'Backspace', 'down': false},
    ]);
  });

  test('one backspace per grapheme including emoji, flags and combining marks', () async {
    final client = createClient()..show();
    addTearDown(client.close);
    for (final text in ['中', '👩🏽‍💻', '🇨🇳', 'e\u0301']) {
      await sendDelta(insertion('', 0, text));
      sent.clear();
      await sendDelta(deletion(text, 0, text.length));
      expect(sent, [
        {'type': 'key', 'code': 'Backspace', 'down': true},
        {'type': 'key', 'code': 'Backspace', 'down': false},
      ]);
    }
  });

  test('full editing states and platform delete actions work without delta callbacks', () {
    final client = createClient()..show();
    addTearDown(client.close);
    final prefix = client.currentTextEditingValue!.text;
    client.updateEditingValue(TextEditingValue(
      text: '$prefix' '好',
      selection: TextSelection.collapsed(offset: prefix.length + 1),
    ));
    client.updateEditingValue(TextEditingValue(
      text: prefix,
      selection: TextSelection.collapsed(offset: prefix.length),
    ));
    client.performSelector('deleteBackward:');
    client.performSelector('deleteForward:');
    expect(sent, [
      {'type': 'text', 'text': '好'},
      for (final code in ['Backspace', 'Backspace', 'Delete']) ...[
        {'type': 'key', 'code': code, 'down': true},
        {'type': 'key', 'code': code, 'down': false},
      ],
    ]);
  });

  test('snapshot replacement keeps graphemes and previously marked prefixes intact', () {
    final client = createClient()..show();
    addTearDown(client.close);
    final prefix = client.currentTextEditingValue!.text;
    void update(String text, {bool marked = false}) {
      client.updateEditingValue(TextEditingValue(
        text: prefix + text,
        selection: TextSelection.collapsed(offset: prefix.length + text.length),
        composing: marked
            ? TextRange(start: prefix.length, end: prefix.length + text.length)
            : TextRange.empty,
      ));
    }

    update('👩🏽‍💻');
    update('👩🏽‍🔧');
    expect(sent, [
      {'type': 'text', 'text': '👩🏽‍💻'},
      {'type': 'key', 'code': 'Backspace', 'down': true},
      {'type': 'key', 'code': 'Backspace', 'down': false},
      {'type': 'text', 'text': '👩🏽‍🔧'},
    ]);
    client.resetEditingContext();
    sent.clear();
    update('hel', marked: true);
    update('hello');
    expect(sent.single, {'type': 'text', 'text': 'hello'});
  });

  test('late delete of an obsolete long keyboard shadow cannot flood the remote', () async {
    final client = createClient()..show();
    addTearDown(client.close);
    final text = '临时长段落' * 10000;
    await sendDelta(insertion('', 0, text));
    sent.clear();
    await sendDelta(deletion(text, 0, text.length));
    expect(sent, [
      {'type': 'key', 'code': 'Backspace', 'down': true},
      {'type': 'key', 'code': 'Backspace', 'down': false},
    ]);
  });

  test('replacing marked text keeps the guard local and preserves intentional spaces', () async {
    final client = createClient()..show();
    addTearDown(client.close);
    final prefix = client.currentTextEditingValue!.text;
    await sendDelta(insertion(prefix, 1, 'ni', composingBase: 1, composingExtent: 3));
    const text = '你\u200b好';
    client.updateEditingValueWithDeltas([
      TextEditingDeltaReplacement(
        oldText: prefix + 'ni',
        replacementText: prefix + text,
        replacedRange: const TextRange(start: 0, end: 3),
        selection: const TextSelection.collapsed(offset: 4),
        composing: TextRange.empty,
      ),
    ]);
    expect(sent.single, {'type': 'text', 'text': text});
  });

  test('cancelling Chinese composition does not erase the remote character', () async {
    final client = createClient()..show();
    addTearDown(client.close);
    final prefix = client.currentTextEditingValue!.text;
    final n = prefix.length;
    await sendDelta(insertion(prefix, n, 'ni', composingBase: n, composingExtent: n + 2));
    await sendDelta(deletion('${prefix}ni', n, n + 2));
    expect(sent, isEmpty);
    expect(ime.composing, isFalse);
    expect(client.currentTextEditingValue!.text, isNotEmpty);
  });

  test('deleting committed text sends Backspace down and up', () async {
    final client = createClient();
    client.show();
    addTearDown(client.close);
    await sendDelta(insertion('', 0, 'a'));
    sent.clear();

    await sendDelta(<String, Object?>{
      'oldText': 'a',
      'deltaText': '',
      'deltaStart': 0,
      'deltaEnd': 1,
      'selectionBase': 0,
      'selectionExtent': 0,
      'selectionAffinity': 'TextAffinity.downstream',
      'selectionIsDirectional': false,
      'composingBase': -1,
      'composingExtent': -1,
    });

    expect(sent, <Map<String, Object>>[
      <String, Object>{'type': 'key', 'code': 'Backspace', 'down': true},
      <String, Object>{'type': 'key', 'code': 'Backspace', 'down': false},
    ]);
  });

  test('deleting multiple committed characters sends a Backspace per character', () async {
    final client = createClient();
    client.show();
    addTearDown(client.close);
    await sendDelta(insertion('', 0, 'abc'));
    sent.clear();

    await sendDelta(<String, Object?>{
      'oldText': 'abc',
      'deltaText': '',
      'deltaStart': 0,
      'deltaEnd': 3,
      'selectionBase': 0,
      'selectionExtent': 0,
      'selectionAffinity': 'TextAffinity.downstream',
      'selectionIsDirectional': false,
      'composingBase': -1,
      'composingExtent': -1,
    });

    expect(sent, <Map<String, Object>>[
      <String, Object>{'type': 'key', 'code': 'Backspace', 'down': true},
      <String, Object>{'type': 'key', 'code': 'Backspace', 'down': false},
      <String, Object>{'type': 'key', 'code': 'Backspace', 'down': true},
      <String, Object>{'type': 'key', 'code': 'Backspace', 'down': false},
      <String, Object>{'type': 'key', 'code': 'Backspace', 'down': true},
      <String, Object>{'type': 'key', 'code': 'Backspace', 'down': false},
    ]);
  });

  test('replacing committed text deletes the replaced range and commits the text', () async {
    final client = createClient();
    client.show();
    addTearDown(client.close);
    await sendDelta(insertion('', 0, 'hello'));
    sent.clear();

    // The IME replaces the committed 'hell' (0..4) with 'help'.
    await sendDelta(<String, Object?>{
      'oldText': 'hello',
      'deltaText': 'help',
      'deltaStart': 0,
      'deltaEnd': 4,
      'selectionBase': 4,
      'selectionExtent': 4,
      'selectionAffinity': 'TextAffinity.downstream',
      'selectionIsDirectional': false,
      'composingBase': -1,
      'composingExtent': -1,
    });

    expect(sent.where((event) => event['type'] == 'key').toList(), <Map<String, Object>>[
      <String, Object>{'type': 'key', 'code': 'Backspace', 'down': true},
      <String, Object>{'type': 'key', 'code': 'Backspace', 'down': false},
      <String, Object>{'type': 'key', 'code': 'Backspace', 'down': true},
      <String, Object>{'type': 'key', 'code': 'Backspace', 'down': false},
      <String, Object>{'type': 'key', 'code': 'Backspace', 'down': true},
      <String, Object>{'type': 'key', 'code': 'Backspace', 'down': false},
      <String, Object>{'type': 'key', 'code': 'Backspace', 'down': true},
      <String, Object>{'type': 'key', 'code': 'Backspace', 'down': false},
    ]);
    expect(sent.where((event) => event['type'] == 'text').toList(), <Map<String, Object>>[
      <String, Object>{'type': 'text', 'text': 'help'},
    ]);
  });

  test('IME action sends Enter down and up', () async {
    final client = createClient();
    client.show();
    addTearDown(client.close);
    final message = const JSONMessageCodec().encodeMessage(<String, Object?>{
      'method': 'TextInputClient.performAction',
      'args': <Object?>[-1, 'TextInputAction.done'],
    });
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.textInput.name,
      message,
      (_) {},
    );

    expect(sent, <Map<String, Object>>[
      <String, Object>{'type': 'key', 'code': 'Enter', 'down': true},
      <String, Object>{'type': 'key', 'code': 'Enter', 'down': false},
    ]);
  });

  test('close discards local composition and clears the platform client', () async {
    final client = createClient();
    client.show();
    await sendDelta(insertion('', 0, 'ni', composingBase: 0, composingExtent: 2));
    client.close();
    await TestWidgetsFlutterBinding.ensureInitialized().runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );

    expect(client.isOpen, isFalse);
    expect(ime.composing, isFalse);
    expect(calls.any((call) => call.method == 'TextInput.clearClient'), isTrue);
    final methods = calls.map((call) => call.method).toList();
    expect(methods.indexOf('TextInput.hide'), greaterThanOrEqualTo(0));
    expect(methods.indexOf('TextInput.hide'), lessThan(methods.indexOf('TextInput.clearClient')));
    expect(sent, isEmpty);
  });

  test('system dismissal clears composition and notifies the owner', () async {
    final client = createClient();
    client.show();
    await sendDelta(insertion('', 0, 'ni', composingBase: 0, composingExtent: 2));
    final message = const JSONMessageCodec().encodeMessage(<String, Object?>{
      'method': 'TextInputClient.onConnectionClosed',
      'args': <Object?>[-1],
    });
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.textInput.name,
      message,
      (_) {},
    );

    expect(client.isOpen, isFalse);
    expect(ime.composing, isFalse);
    expect(closeNotifications, 1);
    expect(sent, isEmpty);
  });

  test('backspace during composition updates only the local candidate', () async {
    final client = createClient();
    client.show();
    addTearDown(client.close);
    await sendDelta(insertion('', 0, 'ni', composingBase: 0, composingExtent: 2));
    sent.clear();

    await sendDelta(<String, Object?>{
      'oldText': 'ni',
      'deltaText': '',
      'deltaStart': 1,
      'deltaEnd': 2,
      'selectionBase': 1,
      'selectionExtent': 1,
      'selectionAffinity': 'TextAffinity.downstream',
      'selectionIsDirectional': false,
      'composingBase': 0,
      'composingExtent': 1,
    });

    expect(sent, isEmpty);
    expect(ime.composition, 'n');
  });
}
