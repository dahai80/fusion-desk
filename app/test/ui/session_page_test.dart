import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/input/coordinates.dart';
import 'package:fusion_desk/src/input/ime_bridge.dart';
import 'package:fusion_desk/src/input/input_controller.dart';
import 'package:fusion_desk/src/session/host_identity_store.dart';
import 'package:fusion_desk/src/session/session_coordinator.dart';
import 'package:fusion_desk/src/ui/localization.dart';
import 'package:fusion_desk/src/ui/session_page.dart';
import 'package:fusion_desk/src/ui/theme.dart';
import 'package:fusion_desk/src/video/video_statistics.dart';

import '../support/session_fakes.dart';

// testWidgets bodies run in FakeAsync: plain Future.delayed never elapses
// there, so the connect flow is drained with tester.pump() microtask runs.
Future<SessionCoordinator> buildConnectedCoordinator(
  WidgetTester tester,
  FakeLink link, {
  String hostOs = 'macOS',
  bool requireRenderedVideo = false,
}) async {
  final identity = HostIdentityStore(FakeStore());
  final coordinator = SessionCoordinator(
    linkFactory: () async => link,
    identity: identity,
    requireRenderedVideo: requireRenderedVideo,
    timerFactory: (delay, action) => FakeTimer(delay, action),
  );
  unawaited(coordinator.connect('123456'));
  await tester.pump();
  link.succeed({...sessionInfo(), 'hostOs': hostOs});
  await tester.pump();
  await tester.pump();
  return coordinator;
}

final class MockClipboard {
  String? text = 'pasted-text';
}

MockClipboard mockClipboard() {
  final state = MockClipboard();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        state.text = (call.arguments as Map<Object, Object?>)['text'] as String?;
        return null;
      }
      if (call.method == 'Clipboard.getData') {
        return {'text': state.text};
      }
      return null;
    },
  );
  return state;
}

void main() {
  late FakeLink link;
  late SessionCoordinator coordinator;
  late ImeBridge ime;
  late InputController input;
  late ValueNotifier<int?> textureId;
  final sent = <Map<String, Object>>[];
  int batches = 0;
  var statistics = VideoStatistics(status: DecoderStatus.hardware);

  Future<void> pumpPage(
    WidgetTester tester, {
    void Function()? onDisconnect,
    void Function()? onLogout,
    void Function()? onOpenDiagnostics,
    void Function(int index)? onSelectDisplay,
    void Function()? onToggleLandscape,
    void Function()? onToggleFullscreen,
    Future<bool?> Function(MouseMoveInput? point)? onProbeTextTarget,
    bool asRoute = false,
  }) async {
    final sessionPage = SessionPage(
      strings: UiStrings(UiLocale.en),
      coordinator: coordinator,
      input: input,
      ime: ime,
      textureId: textureId,
      readStatistics: () => statistics,
      onInputEvents: (events) {
        batches++;
        for (final event in events) {
          sent.add(event.toJson());
        }
      },
      onSelectDisplay: onSelectDisplay,
      onProbeTextTarget: onProbeTextTarget,
      onDisconnect: onDisconnect ?? () {},
      onLogout: onLogout ?? () {},
      onOpenDiagnostics: onOpenDiagnostics ?? () {},
      onToggleLandscape: onToggleLandscape,
      onToggleFullscreen: onToggleFullscreen,
    );
    if (asRoute) {
      // The root route cannot pop; tests that exercise pop paths push the
      // session page onto a navigator instead of mounting it as home.
      await tester.pumpWidget(
        MaterialApp(
          theme: fusionTheme(Brightness.light),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => sessionPage),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return;
    }
    await tester.pumpWidget(
      MaterialApp(
        theme: fusionTheme(Brightness.light),
        home: sessionPage,
      ),
    );
    await tester.pump();
  }

  setUp(() {
    link = FakeLink();
    ime = ImeBridge();
    sent.clear();
    batches = 0;
    statistics = VideoStatistics(status: DecoderStatus.hardware);
    textureId = ValueNotifier<int?>(3);
    input = InputController(mapper: ViewportMapper(videoWidth: 1920, videoHeight: 1080), ime: ime);
  });

  testWidgets('phone portrait and unfolded layouts preserve remote aspect ratio', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    for (final viewSize in <Size>[const Size(400, 800), const Size(800, 500)]) {
      await tester.binding.setSurfaceSize(viewSize);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pumpPage(tester);
      final texture = tester.getRect(find.byKey(const Key('session.texture')));
      expect(
        texture.width / texture.height,
        closeTo(16 / 9, 0.001),
        reason: 'stretched texture for $viewSize: $texture',
      );
      expect(texture.width, lessThanOrEqualTo(viewSize.width));
      expect(texture.height, lessThanOrEqualTo(viewSize.height));
    }
  });

  testWidgets('pinch zooms the video and preserves remote coordinate mapping', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpPage(tester);
    const start1 = Offset(180, 400);
    const start2 = Offset(220, 400);
    final gesture1 = await tester.startGesture(start1);
    final gesture2 = await tester.startGesture(start2);
    await gesture1.moveTo(const Offset(100, 400));
    await gesture2.moveTo(const Offset(300, 400));
    await tester.pump();
    final texture = tester.getRect(find.byKey(const Key('session.texture')));
    expect(texture.width, greaterThan(400), reason: 'pinch did not zoom the viewport');
    sent.clear();
    await gesture1.up();
    await gesture2.up();
    final tap = await tester.startGesture(texture.center);
    await tap.up();
    await tester.pump();
    final move = sent.where((event) => event['type'] == 'mouseMove').single;
    expect(move['x'], closeTo(0.5, 0.001));
    expect(move['y'], closeTo(0.5, 0.001));
  });

  testWidgets('zoom survives lift, one-finger pan, keyboard relayout and toolbar timeout', (
    tester,
  ) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpPage(tester);
    final video = find.byKey(const Key('session.texture'));
    final first = await tester.startGesture(const Offset(150, 400));
    final second = await tester.startGesture(const Offset(250, 400));
    await first.moveTo(const Offset(100, 400));
    await second.moveTo(const Offset(300, 400));
    await first.up();
    await second.moveBy(const Offset(3, 0));
    await second.up();
    await tester.pump();
    expect(tester.getSize(video).width, closeTo(800, 0.001));
    await tester.dragFrom(const Offset(150, 400), const Offset(60, 0));
    await tester.pump();
    final zoomed = tester.getRect(video);
    expect(zoomed.left, closeTo(-140, 0.001));
    expect(sent, isEmpty);
    await tester.tapAt(const Offset(260, 400));
    await tester.pump();
    expect(sent.first['x'], closeTo(0.5, 0.001));
    expect(sent.map((event) => event['type']), ['mouseMove', 'mouseButton', 'mouseButton']);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 230);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    final hide = find.byKey(const Key('session.hideKeyboard'));
    final beforeScroll = tester.getRect(hide);
    await tester.drag(find.byKey(const Key('session.keybar.escape')), const Offset(-180, 0));
    await tester.pumpAndSettle();
    expect(tester.getRect(hide), beforeScroll);
    await tester.tap(hide);
    await tester.pump();
    tester.view.resetViewInsets();
    await tester.pump(const Duration(seconds: 4));
    expect(find.byKey(const Key('session.keybar')), findsNothing);
    expect(sent.where((e) => e['type'] == 'releaseAll'), hasLength(1));
    expect(tester.getRect(video).left, closeTo(zoomed.left, 0.001));
    expect(tester.getRect(video).width, closeTo(zoomed.width, 0.001));
  });

  testWidgets('expanded wheel scrolls without clicks and preserves hold selection', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    final wheel = find.byKey(const Key('session.wheel'));
    final panel = find.byKey(const Key('wheel.panel'));
    expect(panel, findsNothing);
    await tester.tap(wheel);
    await tester.pump(const Duration(seconds: 4));
    expect(tester.getSize(panel), const Size(44, 144));
    await tester.tap(find.byKey(const Key('wheel.up')));
    await tester.tap(find.byKey(const Key('wheel.down')));
    expect(sent.map((e) => e['dy']), [144, -144]);
    sent.clear();
    final finger = await tester.startGesture(tester.getCenter(panel));
    await finger.moveBy(const Offset(0, -36));
    await finger.moveBy(const Offset(0, -24));
    await finger.moveBy(const Offset(0, 30));
    await finger.up();
    expect(sent.map((e) => e['type']), everyElement('wheel'));
    expect(sent.map((e) => e['dy']), everyElement(isA<int>()));
    expect(sent.first['dy'], lessThan(0));
    expect(sent.last['dy'], greaterThan(0));
    sent.clear();
    await tester.longPressAt(tester.getCenter(find.byKey(const Key('session.texture'))));
    expect(sent.skip(1).map((e) => e['down']), [true, false, true, false]);
    await tester.tap(wheel);
    await tester.pump();
    expect(panel, findsNothing);
  }, variant: const TargetPlatformVariant(<TargetPlatform>{TargetPlatform.iOS, TargetPlatform.android}));

  testWidgets('half-size wheel avoids desktop, shortcut bar and keyboard', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpPage(tester);
    final panel = find.byKey(const Key('wheel.panel'));
    final texture = find.byKey(const Key('session.texture'));
    final before = tester.getRect(texture);
    await tester.tap(find.byKey(const Key('session.wheel')));
    await tester.pump();
    expect(tester.getRect(texture), before);
    expect(tester.getRect(panel).top, greaterThan(before.bottom));
    expect(tester.getRect(panel).bottom, lessThan(tester.getRect(find.byKey(const Key('session.chrome'))).top));
    expect(tester.widget<Opacity>(find.byKey(const Key('wheel.opacity'))).opacity, 0.5);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    await tester.binding.setSurfaceSize(const Size(400, 390));
    await tester.pump();
    expect(tester.getRect(panel).bottom, lessThan(tester.getRect(find.byKey(const Key('session.keybar'))).top));
    expect(tester.getRect(panel).overlaps(tester.getRect(texture)), isFalse);
    await tester.binding.setSurfaceSize(const Size(720, 390));
    await tester.pump();
    expect(tester.getRect(panel).overlaps(tester.getRect(texture)), isFalse);
  }, variant: const TargetPlatformVariant(<TargetPlatform>{TargetPlatform.iOS, TargetPlatform.android}));

  testWidgets('holding the wheel moves it without injecting any Mac input', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('session.wheel')));
    await tester.pump();
    final panel = find.byKey(const Key('wheel.panel'));
    final start = tester.getCenter(panel);
    final finger = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 600));
    const delta = Offset(-134, -30);
    await finger.moveBy(delta);
    await tester.pump();
    expect(tester.getCenter(panel), start + delta);
    await finger.moveBy(const Offset(-1000, 2000));
    await tester.pump();
    await finger.up();
    expect(tester.getTopLeft(panel).dx, 10);
    expect(tester.getCenter(panel).dy, start.dy);
    expect(sent, isEmpty);
    await tester.tap(find.byKey(const Key('wheel.down')));
    expect(sent.single['dy'], -144);
  }, variant: const TargetPlatformVariant(<TargetPlatform>{TargetPlatform.iOS, TargetPlatform.android}));

  testWidgets('a stationary hold selects a word and a held drag releases on cancellation', (
    tester,
  ) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    final at = tester.getCenter(find.byKey(const Key('session.texture')));
    await tester.longPressAt(at);
    await tester.pump();
    expect(sent.map((e) => e['type']), [
      'mouseMove',
      'mouseButton',
      'mouseButton',
      'mouseButton',
      'mouseButton',
    ]);
    expect(sent.skip(1).map((e) => e['down']), [true, false, true, false]);
    sent.clear();
    final finger = await tester.startGesture(at);
    await tester.pump(const Duration(milliseconds: 550));
    expect(sent.skip(1).map((e) => e['down']), [true, false, true]);
    await finger.moveBy(const Offset(70, 0));
    expect(sent.last['type'], 'mouseMove');
    expect(input.selecting, isTrue);
    expect(sent[1]['down'], isTrue);
    await finger.cancel();
    expect(sent.last, {'type': 'mouseButton', 'button': 'left', 'down': false});
  }, variant: const TargetPlatformVariant(<TargetPlatform>{TargetPlatform.iOS, TargetPlatform.android}));

  const mobile = TargetPlatformVariant(<TargetPlatform>{TargetPlatform.iOS, TargetPlatform.android});

  void sessionEvent(Map<String, dynamic> event, {int channel = 0}) {
    link.emit({'type': 'event', 'ch': channel, 'event': event});
  }

  Future<void> announcePasteAck(WidgetTester tester) async {
    sessionEvent({'type': 'hello', 'pasteAck': true});
    await tester.pump();
  }

  final macFullscreen = find.byKey(const Key('session.macAppFullscreen'));
  const fullscreenChord = [
    {'type': 'key', 'code': 'ControlLeft', 'down': true},
    {'type': 'key', 'code': 'MetaLeft', 'down': true},
    {'type': 'key', 'code': 'KeyF', 'down': true},
    {'type': 'key', 'code': 'KeyF', 'down': false},
    {'type': 'key', 'code': 'MetaLeft', 'down': false},
    {'type': 'key', 'code': 'ControlLeft', 'down': false},
  ];

  void expectBesidePaste(WidgetTester tester) {
    final paste = tester.getRect(find.byKey(const Key('clipboard.paste')));
    final toggle = tester.getRect(macFullscreen);
    expect(toggle.size, paste.size);
    expect(toggle.top, paste.top);
    expect(toggle.left - paste.right, 8);
    expect(find.byIcon(Icons.open_in_full), findsOneWidget);
    expect(find.descendant(of: macFullscreen, matching: find.byType(Text)), findsNothing);
    expect(find.descendant(of: macFullscreen, matching: find.byType(Tooltip)), findsNothing);
  }

  testWidgets('all visible session actions are centered and evenly spaced on narrow and wide screens', (
    tester,
  ) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(390, 844));
    await pumpPage(tester, onToggleLandscape: () {}, onToggleFullscreen: () {}, onSelectDisplay: (_) {});

    void checkRow({bool multiple = false, bool keyboard = false}) {
      final keys = [
        if (multiple) 'session.displays',
        'session.quality', 'session.wheel', 'session.keyboard',
        'clipboard.copy', 'clipboard.paste', 'session.macAppFullscreen', 'session.disconnect',
        if (!keyboard) ...['session.landscape', 'session.fullscreen'],
      ];
      final row = tester.getRect(find.byKey(const Key('session.chrome')));
      final buttons = keys.map((key) => tester.getRect(find.byKey(Key(key)))).toList();
      final gap = buttons[1].left - buttons[0].right;
      expect(gap, inInclusiveRange(4.0, 8.0));
      expect(buttons.first.left - row.left, closeTo(row.right - buttons.last.right, 0.01));
      for (var i = 0; i < buttons.length; i++) {
        final rect = buttons[i];
        expect(rect.size, const Size.square(28));
        expect(rect.top, buttons.first.top);
        expect(rect.left, greaterThanOrEqualTo(row.left));
        expect(rect.right, lessThanOrEqualTo(row.right));
        if (i > 0) expect(rect.left - buttons[i - 1].right, closeTo(gap, 0.01), reason: keys[i]);
      }
    }

    checkRow();
    await tester.binding.setSurfaceSize(const Size(320, 640));
    await tester.pump();
    checkRow();
    sessionEvent({
      'type': 'displays',
      'displays': [
        {'index': 0, 'name': 'Main', 'width': 1920, 'height': 1080},
        {'index': 1, 'name': 'Second', 'width': 1920, 'height': 1080},
      ],
      'current': 0,
      'shown': [0],
    });
    await tester.pump();
    checkRow(multiple: true);
    await tester.binding.setSurfaceSize(const Size(844, 390));
    await tester.pump();
    checkRow(multiple: true);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    checkRow(multiple: true, keyboard: true);
  }, variant: mobile);

  testWidgets('Mac app full screen follows Paste and sends the same chord to exit', (
    tester,
  ) async {
    coordinator = await buildConnectedCoordinator(tester, link, hostOs: 'macOS 27.2');
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(320, 640));
    await pumpPage(tester, onToggleLandscape: () {});
    expectBesidePaste(tester);
    await tester.pump(const Duration(seconds: 4));
    expect(macFullscreen, findsNothing);
    await tester.tapAt(const Offset(40, 110));
    await tester.pump();
    input.applyViewportTransform(2, Offset.zero);
    for (var i = 0; i < 2; i++) {
      await tester.pump(const Duration(seconds: 2));
      expectBesidePaste(tester);
      sent.clear();
      batches = 0;
      await tester.tap(macFullscreen);
      await tester.pump();
      expect(batches, 2);
      expect(sent, [
        {'type': 'releaseAll'},
        ...fullscreenChord,
      ]);
      expect(input.pressedCodes, isEmpty);
      expect(input.zoomed, isTrue);
      expect(tester.testTextInput.isVisible, isFalse);
    }
  }, variant: mobile);

  testWidgets('Mac app full screen dismisses IME and never replays a pending paste', (
    tester,
  ) async {
    mockClipboard();
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await announcePasteAck(tester);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('clipboard.paste')));
    await tester.pump();
    final id = link.commands.last['pasteId'] as int;
    await tester.tap(find.byKey(const Key('session.keybar.cmd')));
    await tester.pump();
    expect(input.pressedCodes, contains('MetaLeft'));
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    sent.clear();
    expectBesidePaste(tester);
    await tester.tap(macFullscreen);
    await tester.pump();
    sessionEvent({'type': 'pasteReady', 'id': id, 'ok': true});
    await tester.pump();
    expect(input.pressedCodes, isEmpty);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(sent.first, {'type': 'releaseAll'});
    expect(sent.skip(1), fullscreenChord);
  }, variant: mobile);

  testWidgets('Mac app full screen is absent on other hosts', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link, hostOs: 'Windows 11');
    await pumpPage(tester);
    expect(macFullscreen, findsNothing);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    expect(macFullscreen, findsNothing);
  });

  testWidgets('Mac app full screen waits for the current picture and disappears on link loss', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link, requireRenderedVideo: true);
    await pumpPage(tester);
    expect(macFullscreen, findsNothing);
    coordinator.picturePresented(coordinator.pictureTicket);
    await tester.pump();
    expect(macFullscreen, findsOneWidget);
    link.drop();
    await tester.pump();
    await tester.pump();
    expect(macFullscreen, findsNothing);
    expect(sent, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    unawaited(coordinator.dispose());
    await tester.pump();
  });

  testWidgets('hold and drag selects without a popup and toolbar copy preserves the selection', (tester) async {
    final clipboard = mockClipboard();
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester, onToggleLandscape: () {});
    final surface = find.byKey(const Key('session.videoTap'));
    final finger = await tester.startGesture(tester.getCenter(surface));
    await tester.pump(const Duration(milliseconds: 510));
    await finger.moveBy(const Offset(95, -13));
    await tester.pump();
    expect(find.byKey(const Key('selection.copy')), findsNothing);
    await finger.up();
    await tester.pump();
    expect(sent.last, {'type': 'mouseButton', 'button': 'left', 'down': false});
    expect(find.byKey(const Key('selection.copy')), findsNothing);
    expect(find.byKey(const Key('selection.paste')), findsNothing);
    expect(find.byKey(const Key('selection.word')), findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
    sent.clear();
    await tester.tap(find.byKey(const Key('clipboard.copy')));
    await tester.pump();
    expect(sent.map((e) => e['code']), ['MetaLeft', 'KeyC', 'KeyC', 'MetaLeft']);
    expect(find.byKey(const Key('selection.copy')), findsNothing);
    link.emit({'type': 'clipboard', 'text': '远端所选文字'});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(clipboard.text, '远端所选文字');
  }, variant: mobile);

  testWidgets('holding near either edge, cancelling and pinching leave the desktop unobstructed', (
    tester,
  ) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await tester.binding.setSurfaceSize(const Size(344, 670));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpPage(tester);
    final texture = tester.getRect(find.byKey(const Key('session.texture')));
    final copy = find.byKey(const Key('selection.copy'));
    final paste = find.byKey(const Key('selection.paste'));
    await tester.longPressAt(texture.topLeft + const Offset(2, 5));
    await tester.pump();
    expect(copy, findsNothing);
    expect(paste, findsNothing);
    final first = await tester.startGesture(texture.center);
    await tester.pump();
    expect(copy, findsNothing);
    await tester.pump(const Duration(milliseconds: 510));
    await first.cancel();
    await tester.pump();
    expect(paste, findsNothing);
    expect(input.selecting, isFalse);
    final left = await tester.startGesture(texture.centerLeft + const Offset(60, 0));
    final right = await tester.startGesture(texture.centerRight - const Offset(60, 0));
    await tester.pump(const Duration(milliseconds: 600));
    await left.moveBy(const Offset(-40, 0));
    await right.up();
    await left.up();
    await tester.pump();
    expect(paste, findsNothing);
    await tester.longPressAt(texture.centerRight - const Offset(3, 0));
    await tester.pump();
    expect(copy, findsNothing);
    expect(paste, findsNothing);
    await tester.tapAt(const Offset(4, 130));
    await tester.pump();
    expect(paste, findsNothing);
  }, variant: mobile);

  testWidgets('tap Select word at the original caret after the keyboard resized the video', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester, onProbeTextTarget: (point) async => point == null ? null : true);
    final video = tester.getRect(find.byKey(const Key('session.texture')));
    await tester.tapAt(video.topLeft + Offset(video.width * .67, video.height * .35));
    await tester.pump();
    await tester.pump();
    final click = sent.first;
    sent.clear();
    await tester.tap(find.byKey(const Key('selection.word')));
    await tester.pump();
    expect(sent, [
      {'type': 'releaseAll'},
      click,
      for (var i = 0; i < 2; i++) ...[
        {'type': 'mouseButton', 'button': 'left', 'down': true},
        {'type': 'mouseButton', 'button': 'left', 'down': false},
      ],
    ]);
    expect(find.byKey(const Key('selection.copy')), findsOneWidget);
    expect(find.byKey(const Key('selection.paste')), findsOneWidget);
    expect(find.byKey(const Key('selection.word')), findsNothing);
    if (tester.testTextInput.isVisible) {
      await tester.tap(find.byKey(const Key('session.hideKeyboard')));
      await tester.pump();
    }
  }, variant: mobile);

  testWidgets('paste at a confirmed field waits for its own write reply before rapid deletes', (
    tester,
  ) async {
    final clipboard = mockClipboard();
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester, onProbeTextTarget: (point) async => point == null ? null : true);
    await announcePasteAck(tester);
    clipboard.text = '中文段落👋\n' * 20000;
    await tester.tap(find.byKey(const Key('session.videoTap')));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('selection.copy')), findsNothing);
    expect(tester.testTextInput.isVisible, defaultTargetPlatform == TargetPlatform.iOS);
    sent.clear();
    await tester.tap(find.byKey(const Key('selection.paste')));
    await tester.pump();
    final write = link.commands.last;
    expect(write['cmd'], 'preparePaste');
    expect(write.containsKey('id'), isFalse);
    expect(write['text'], clipboard.text);
    final id = write['pasteId'] as int;
    expect(find.byKey(const Key('selection.paste')), findsNothing);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    }
    await tester.pump(const Duration(milliseconds: 550));
    sessionEvent({'type': 'pasteReady', 'id': id + 1, 'ok': true});
    sessionEvent({'type': 'pasteReady', 'id': id, 'ok': true}, channel: 2);
    await tester.pump();
    expect(sent, isEmpty);
    sessionEvent({'type': 'pasteReady', 'id': id, 'ok': true});
    await tester.pump();
    expect(sent.map((e) => e['code']), [
      'MetaLeft', 'KeyV', 'KeyV', 'MetaLeft', ...List.filled(6, 'Backspace'),
    ]);
    expect(sent.map((e) => e['down']), [
      true, true, false, false, true, false, true, false, true, false,
    ]);
    sessionEvent({'type': 'pasteReady', 'id': id, 'ok': true});
    await tester.pump();
    expect(sent, hasLength(10));
    if (tester.testTextInput.isVisible) {
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      expect(sent, hasLength(12));
      expect(sent.last, {'type': 'key', 'code': 'Backspace', 'down': false});
      await tester.tap(find.byKey(const Key('session.hideKeyboard')));
      await tester.pump();
    }
  }, variant: mobile);

  testWidgets('toolbar paste after a hold preserves the selection and rejects failed writes', (
    tester,
  ) async {
    mockClipboard();
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester, onToggleLandscape: () {});
    await announcePasteAck(tester);
    await tester.longPressAt(tester.getCenter(find.byKey(const Key('session.videoTap'))));
    await tester.pump();
    sent.clear();
    expect(find.byKey(const Key('selection.paste')), findsNothing);
    await tester.tap(find.byKey(const Key('clipboard.paste')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    sessionEvent({'type': 'pasteReady', 'id': link.commands.last['pasteId'], 'ok': false});
    await tester.pump();
    expect(sent, isEmpty);
    expect(find.textContaining('Unable to send clipboard'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    expect(sent.map((e) => e['down']), [true, false]);
  }, variant: mobile);

  testWidgets('oversize multibyte paste is rejected whole and the next paste works', (tester) async {
    final clipboard = mockClipboard();
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester, onToggleLandscape: () {});
    await announcePasteAck(tester);
    clipboard.text = '字' * 350000;
    final button = find.byKey(const Key('clipboard.paste'));
    await tester.tap(button);
    await tester.pump();
    expect(find.textContaining('1 MiB'), findsOneWidget);
    expect(sent, isEmpty);
    expect(link.commands.where((c) => c['cmd'] == 'preparePaste'), isEmpty);
    clipboard.text = '字' * 349525 + 'a';
    await tester.tap(button);
    await tester.pump();
    final request = link.commands.last;
    expect(request['cmd'], 'preparePaste');
    expect(request['text'], clipboard.text);
    sessionEvent({'type': 'pasteReady', 'id': request['pasteId'], 'ok': true});
    await tester.pump();
    expect(sent.map((e) => e['code']), ['MetaLeft', 'KeyV', 'KeyV', 'MetaLeft']);
  });

  testWidgets('new pointer target invalidates a late paste including queued Backspace', (tester) async {
    mockClipboard();
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester, onToggleLandscape: () {});
    await announcePasteAck(tester);
    await tester.tap(find.byKey(const Key('clipboard.paste')));
    await tester.pump();
    final id = link.commands.last['pasteId'];
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.tap(find.byKey(const Key('session.videoTap')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('clipboard.paste')));
    await tester.pump();
    final next = link.commands.last['pasteId'];
    expect(next, isNot(id));
    sessionEvent({'type': 'pasteReady', 'id': id, 'ok': true});
    await tester.pump();
    expect(sent.map((e) => e['type']), ['mouseMove', 'mouseButton', 'mouseButton']);
    sent.clear();
    sessionEvent({'type': 'pasteReady', 'id': next, 'ok': true});
    await tester.pump();
    expect(sent.map((e) => e['code']), ['MetaLeft', 'KeyV', 'KeyV', 'MetaLeft']);
  });

  testWidgets('a slow editability probe cannot reopen the menu after typing', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    final editable = Completer<bool?>();
    await pumpPage(tester, onProbeTextTarget: (_) => editable.future);
    await tester.tap(find.byKey(const Key('session.videoTap')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    editable.complete(true);
    await tester.pump();
    expect(find.byKey(const Key('selection.paste')), findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
  }, variant: mobile);

  testWidgets('timeout never triggers a blind paste or replays deletes on a new request', (tester) async {
    mockClipboard();
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester, onToggleLandscape: () {});
    await announcePasteAck(tester);
    final paste = find.byKey(const Key('clipboard.paste'));
    await tester.tap(paste);
    await tester.pump();
    final stale = link.commands.last['pasteId'];
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump(const Duration(seconds: 9));
    expect(sent, isEmpty);
    await tester.pump(const Duration(seconds: 3));
    await tester.tapAt(const Offset(10, 90));
    await tester.pump();
    sent.clear();
    await tester.tap(paste);
    await tester.pump();
    final next = link.commands.last['pasteId'];
    expect(next, isNot(stale));
    sessionEvent({'type': 'pasteReady', 'id': stale, 'ok': true});
    await tester.pump();
    expect(sent, isEmpty);
    sessionEvent({'type': 'pasteReady', 'id': next, 'ok': true});
    await tester.pump();
    expect(sent.map((e) => e['code']), ['MetaLeft', 'KeyV', 'KeyV', 'MetaLeft']);
  });

  testWidgets('video input surface exposes its remote viewport accessibility label', (
    tester,
  ) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    final semantics = tester.ensureSemantics();
    await pumpPage(tester);
    expect(
      tester.getSemantics(find.byKey(const Key('session.videoTap'))),
      matchesSemantics(label: 'Remote desktop video'),
    );
    semantics.dispose();
  });

  testWidgets('keyboard button requests the system text input', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.textInput,
      (call) async {
        calls.add(call);
        return null;
      },
    );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.textInput,
        null,
      );
    });
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    expect(calls.map((call) => call.method).toList(), <String>[
      'TextInput.setClient',
      'TextInput.setEditingState',
      'TextInput.show',
    ]);
    final arguments = calls.first.arguments as List<Object?>;
    final configuration = arguments[1]! as Map<Object?, Object?>;
    expect(configuration['enableDeltaModel'], isTrue);
    expect(find.byKey(const Key('session.ime')), findsNothing);
    expect(find.byKey(const Key('session.imeCommit')), findsNothing);
  });

  testWidgets('portrait phone offers a landscape presentation control', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var rotations = 0;
    await pumpPage(tester, onToggleLandscape: () => rotations++);
    await tester.tap(find.byKey(const Key('session.landscape')));
    await tester.pump();
    expect(rotations, 1);
  });

  testWidgets('keyboard stays visible while focused and keeps its aspect ratio', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump(const Duration(seconds: 4));
    tester.view.viewInsets = const FakeViewPadding(bottom: 240);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    expect(find.byKey(const Key('session.ime')), findsNothing);
    expect(find.byKey(const Key('session.chrome')), findsOneWidget);
    expect(tester.view.viewInsets.bottom, greaterThan(0));
    final texture = tester.getRect(find.byKey(const Key('session.texture')));
    expect(texture.width / texture.height, closeTo(16 / 9, 0.001));
    expect(texture.bottom, lessThanOrEqualTo(800 - tester.view.viewInsets.bottom));
  });

  testWidgets('hardware keyboard reaches the remote input channel', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
    expect(sent.where((event) => event['type'] == 'key').toList(), <Map<String, Object>>[
      <String, Object>{'type': 'key', 'code': 'KeyA', 'down': true},
      <String, Object>{'type': 'key', 'code': 'KeyA', 'down': false},
    ]);
  });

  testWidgets('IME backspace and arrows reach the remote while the keyboard is open', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.backspace);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.backspace);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    expect(sent.where((event) => event['type'] == 'key').toList(), <Map<String, Object>>[
      <String, Object>{'type': 'key', 'code': 'Backspace', 'down': true},
      <String, Object>{'type': 'key', 'code': 'Backspace', 'down': false},
      <String, Object>{'type': 'key', 'code': 'ArrowDown', 'down': true},
      <String, Object>{'type': 'key', 'code': 'ArrowDown', 'down': false},
    ]);
  });

  testWidgets('explicit paste clears sticky modifiers before the next Backspace', (tester) async {
    mockClipboard();
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await announcePasteAck(tester);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('session.keybar.alt')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('session.keybar.paste')));
    await tester.pump();
    expect(sent.last, {'type': 'releaseAll'});
    expect(input.pressedCodes, isEmpty);
    sent.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    expect(sent, isEmpty);
    sessionEvent({'type': 'pasteReady', 'id': link.commands.last['pasteId'], 'ok': true});
    await tester.pump();
    expect(sent.map((e) => e['code']), [
      'MetaLeft', 'KeyV', 'KeyV', 'MetaLeft', 'Backspace', 'Backspace',
    ]);
  });

  testWidgets('key bar offers copy and paste next to the shortcut keys', (tester) async {
    mockClipboard();
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    expect(find.byKey(const Key('session.keybar.backspace')), findsNothing);
    expect(find.byIcon(Icons.backspace_outlined), findsNothing);
    expect(find.byKey(const Key('session.hideKeyboard')), findsOneWidget);
    expect(find.byKey(const Key('session.keybar.copy')), findsOneWidget);
    expect(find.byKey(const Key('session.keybar.paste')), findsOneWidget);
    await tester.tap(find.byKey(const Key('session.keybar.copy')));
    await tester.pump();
    final codes = sent
        .where((event) => event['type'] == 'key')
        .map((event) => event['code'] as String)
        .toList();
    expect(codes.first, 'MetaLeft');
    expect(codes, containsAll(<String>['MetaLeft', 'KeyC']));
    // Drain the copy adoption poll (15 x 100ms timers) before moving on.
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // The keybar paste button runs the same _pasteLocal path the chrome
    // clipboard.paste button does; that behavior is covered by the
    // "clipboard paste sends the local text and injects Cmd+V" test.
  });

  testWidgets('key bar above the system keyboard sends escape and arrows', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    expect(find.byKey(const Key('session.keybar')), findsOneWidget);
    await tester.tap(find.byKey(const Key('session.keybar.escape')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('session.keybar.arrowUp')));
    await tester.pump();
    expect(sent.where((event) => event['type'] == 'key').toList(), <Map<String, Object>>[
      <String, Object>{'type': 'key', 'code': 'Escape', 'down': true},
      <String, Object>{'type': 'key', 'code': 'Escape', 'down': false},
      <String, Object>{'type': 'key', 'code': 'ArrowUp', 'down': true},
      <String, Object>{'type': 'key', 'code': 'ArrowUp', 'down': false},
    ]);
  });

  testWidgets('key bar modifiers latch down and release on the second tap', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('session.keybar.ctrl')));
    await tester.pump();
    expect(sent.where((event) => event['type'] == 'key').toList(), <Map<String, Object>>[
      <String, Object>{'type': 'key', 'code': 'ControlLeft', 'down': true},
    ]);
    sent.clear();
    await tester.tap(find.byKey(const Key('session.keybar.arrowLeft')));
    await tester.pump();
    expect(sent.where((event) => event['type'] == 'key').toList(), <Map<String, Object>>[
      <String, Object>{'type': 'key', 'code': 'ArrowLeft', 'down': true},
      <String, Object>{'type': 'key', 'code': 'ArrowLeft', 'down': false},
    ]);
    sent.clear();
    await tester.tap(find.byKey(const Key('session.keybar.ctrl')));
    await tester.pump();
    expect(sent.where((event) => event['type'] == 'key').toList(), <Map<String, Object>>[
      <String, Object>{'type': 'key', 'code': 'ControlLeft', 'down': false},
    ]);
  });

  testWidgets('quality button opens presets and sends the chosen preset', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    expect(find.byKey(const Key('session.quality')), findsOneWidget);
    await tester.tap(find.byKey(const Key('session.quality')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('quality.preset.balanced')), findsOneWidget);
    link.commands.clear();
    await tester.tap(find.byKey(const Key('quality.preset.balanced')));
    await tester.pumpAndSettle();
    expect(link.commands.where((c) => c['cmd'] == 'settings').toList(), hasLength(1));
    final command = link.commands.single;
    expect(command['sid'], 7);
    expect(command['settings'], <String, Object>{
      'fps': 30,
      'bitrateKbps': 4000,
      'maxShort': 1080,
      'adaptive': true,
      'codec': 'h264',
    });
  });

  testWidgets('key bar shift+tab sends shift held around tab', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('session.keybar.shiftTab')));
    await tester.pump();
    expect(sent.where((event) => event['type'] == 'key').toList(), <Map<String, Object>>[
      <String, Object>{'type': 'key', 'code': 'ShiftLeft', 'down': true},
      <String, Object>{'type': 'key', 'code': 'Tab', 'down': true},
      <String, Object>{'type': 'key', 'code': 'Tab', 'down': false},
      <String, Object>{'type': 'key', 'code': 'ShiftLeft', 'down': false},
    ]);
  });

  testWidgets('key bar shift+tab arrives as one input batch', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('session.keybar.shiftTab')));
    await tester.pump();
    expect(batches, 1);
  });

  testWidgets('disconnect releases held remote input', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    sent.clear();
    await tester.tap(find.byKey(const Key('session.disconnect')));
    await tester.pump();
    expect(sent.where((event) => event['type'] == 'releaseAll'), hasLength(1));
  });

  testWidgets('pop releases held remote input but keeps the session live', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester, asRoute: true);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    sent.clear();
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(sent.where((event) => event['type'] == 'releaseAll'), hasLength(1));
    // Keep-alive semantics: the session is not torn down by the pop.
    expect(coordinator.states, isNotNull);
    expect(link.open, isTrue);
  });

  testWidgets('late texture readiness replaces the session placeholder', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    textureId.value = null;
    await pumpPage(tester);
    expect(find.text('Connected. Waiting for video…'), findsOneWidget);
    expect(find.byKey(const Key('session.texture')), findsNothing);

    textureId.value = 9;
    await tester.pump();

    expect(find.byKey(const Key('session.texture')), findsOneWidget);
    expect(tester.widget<Texture>(find.byKey(const Key('session.texture'))).textureId, 9);
    expect(find.text('Connected. Waiting for video…'), findsNothing);
  });

  testWidgets('safety code stays out of the video overlay', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    expect(find.textContaining('482'), findsNothing);
  });

  testWidgets('link loss closes the IME and prevents offline keyboard input', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    expect(find.byKey(const Key('session.keybar')), findsOneWidget);
    link.drop();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('session.keybar')), findsNothing);
    expect(find.byKey(const Key('session.keyboard')), findsNothing);
    expect(find.textContaining('Input paused'), findsOneWidget);
    final before = batches;
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    expect(batches, before);
  });

  testWidgets('reconnecting masks a stale texture and consumes taps without feedback', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    link.drop();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('session.reconnecting')), findsOneWidget);
    expect(find.byKey(const Key('session.offlineShield')), findsOneWidget);
    expect(find.textContaining('Connected. Waiting'), findsNothing);
    final before = batches;
    await tester.tapAt(tester.getCenter(find.byKey(const Key('session.texture'))));
    await tester.pump();
    expect(batches, before);
    expect(find.byKey(const Key('session.tapTarget')), findsNothing);
  });

  testWidgets('keyboard owns one compact action row with disconnect', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await tester.pump(const Duration(seconds: 4));
    expect(find.byKey(const Key('session.disconnect')), findsNothing);
    await tester.tap(find.byKey(const Key('session.videoTap')));
    await tester.pump();

    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();

    final keyboard = tester.getRect(find.byKey(const Key('session.keyboard')));
    for (final key in <String>[
      'clipboard.copy',
      'clipboard.paste',
      'session.disconnect',
    ]) {
      final action = tester.getRect(find.byKey(Key(key)));
      expect(action.top, keyboard.top);
      expect(action.height, keyboard.height);
      expect(action.width, 28);
    }
    expect(tester.getSize(find.byKey(const Key('session.chrome'))).height, 28);
  });

  testWidgets('copy remote injects Cmd+C and adopts the pushed text', (tester) async {
    final clip = mockClipboard();
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await tester.pump(const Duration(seconds: 4));
    expect(find.byKey(const Key('clipboard.copy')), findsNothing);
    await tester.tap(find.byKey(const Key('session.videoTap')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('clipboard.copy')));
    await tester.pump();
    final keys = sent.where((event) => event['type'] == 'key').toList();
    expect(keys, isNotEmpty);
    final codes = keys.map((event) => event['code']).toList();
    expect(codes.first, 'MetaLeft');
    expect(codes, containsAll(<String>['MetaLeft', 'KeyC']));
    link.emit(<String, dynamic>{'type': 'clipboard', 'text': 'selected text'});
    await tester.pump(const Duration(milliseconds: 400));
    expect(clip.text, 'selected text');
  }, variant: const TargetPlatformVariant(<TargetPlatform>{TargetPlatform.iOS, TargetPlatform.android}));

  testWidgets('clipboard paste sends the local text and injects Cmd+V', (tester) async {
    mockClipboard();
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('clipboard.paste')));
    await tester.pump();
    final clipboards = link.commands.where((command) => command['cmd'] == 'clipboard').toList();
    expect(clipboards, isNotEmpty);
    expect(clipboards.last['text'], 'pasted-text');
    await tester.pump(const Duration(milliseconds: 400));
    expect(sent.where((e) => e['code'] == 'KeyV'), isEmpty);
    link.pending.removeLast().complete(null);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final keys = sent.where((event) => event['type'] == 'key').toList();
    expect(keys, isNotEmpty);
    final codes = keys.map((event) => event['code']).toList();
    expect(codes.first, 'MetaLeft');
    expect(codes, containsAll(<String>['MetaLeft', 'KeyV']));
  }, variant: const TargetPlatformVariant(<TargetPlatform>{TargetPlatform.iOS, TargetPlatform.android}));

  testWidgets('a rejected clipboard transfer never pastes stale host text', (tester) async {
    mockClipboard();
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester, onToggleLandscape: () {});
    final paste = find.byKey(const Key('clipboard.paste'));
    await tester.tap(paste);
    await tester.pump();
    final count = link.commands.length;
    await tester.tap(paste);
    await tester.pump();
    expect(link.commands.length, count);
    link.pending.removeLast().completeError(StateError('rejected'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(sent.where((e) => e['code'] == 'KeyV'), isEmpty);
    expect(find.textContaining('Unable to send clipboard'), findsOneWidget);
  }, variant: const TargetPlatformVariant(<TargetPlatform>{TargetPlatform.iOS, TargetPlatform.android}));

  testWidgets('connect-window push is cached without writing the system clipboard', (tester) async {
    final clip = mockClipboard();
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    // The initial sync push lands right after connect; it must update the
    // Copy remote cache but never overwrite the phone clipboard the user
    // may have just pushed.
    link.emit(<String, dynamic>{'type': 'clipboard', 'text': 'stale mac text'});
    await tester.pump();
    await tester.pump();
    expect(clip.text, isNot('stale mac text'));
    expect(coordinator.receiveRemoteText(), 'stale mac text');
  });

  testWidgets('remote clipboard push writes the system clipboard', (tester) async {
    final clip = mockClipboard();
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await tester.pump(const Duration(seconds: 4));
    // The first push after our connect push is the stale pre-session text and
    // is cache-only; a later push reflects a live Mac change and auto-writes.
    link.emit(<String, dynamic>{'type': 'clipboard', 'text': 'stale pushed'});
    await tester.pump();
    await tester.pump();
    link.emit(<String, dynamic>{'type': 'clipboard', 'text': 'auto pushed'});
    await tester.pump();
    await tester.pump();
    expect(clip.text, 'auto pushed');
  });

  testWidgets('connecting pushes the local clipboard to the host', (tester) async {
    mockClipboard();
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await tester.pump(const Duration(seconds: 4));
    final clipboards = link.commands.where((command) => command['cmd'] == 'clipboard').toList();
    expect(clipboards, isNotEmpty);
    expect(clipboards.last['text'], 'pasted-text');
  });

  testWidgets('returning to the foreground pushes a changed local clipboard', (tester) async {
    final clip = mockClipboard();
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await tester.pump(const Duration(seconds: 4));
    clip.text = 'phone later';
    coordinator.onAppForeground();
    await tester.pump();
    await tester.pump();
    final clipboards = link.commands.where((command) => command['cmd'] == 'clipboard').toList();
    expect(clipboards, isNotEmpty);
    expect(clipboards.last['text'], 'phone later');
  });

  testWidgets('clipboard copy without remote text shows a hint instead of nothing', (tester) async {
    mockClipboard();
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(find.byKey(const Key('session.videoTap')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('clipboard.copy')));
    await tester.pump(const Duration(milliseconds: 1600));
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.textContaining('No remote clipboard text'), findsOneWidget);
  });

  testWidgets('reconnect banner does not overlap the toolbar', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    link.drop();
    await tester.pump();
    await tester.pump();
    final banner = tester.getRect(find.byKey(const Key('session.reconnecting')));
    final logout = tester.getRect(find.byKey(const Key('session.logout')));
    // The banner must sit below the toolbar, not underneath it.
    expect(
      banner.top >= logout.bottom,
      isTrue,
      reason: 'banner $banner overlaps toolbar button $logout',
    );
  });

  testWidgets('decoder failure surfaces an actionable banner', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    statistics = VideoStatistics(
      status: DecoderStatus.failed,
      terminal: true,
      closeReason: 'decodeFailed',
    );
    await pumpPage(tester);
    expect(find.byKey(const Key('session.decoderFailed')), findsOneWidget);
  });

  testWidgets('system IME commit sends text without a local input panel', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    expect(find.byKey(const Key('session.ime')), findsNothing);
    expect(find.byKey(const Key('session.imeCommit')), findsNothing);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    final message = const JSONMessageCodec().encodeMessage(<String, Object?>{
      'method': 'TextInputClient.updateEditingStateWithDeltas',
      'args': <Object?>[
        -1,
        <String, Object?>{
          'deltas': <Object?>[
            <String, Object?>{
              'oldText': '',
              'deltaText': 'hello',
              'deltaStart': 0,
              'deltaEnd': 0,
              'selectionBase': 5,
              'selectionExtent': 5,
              'selectionAffinity': 'TextAffinity.downstream',
              'selectionIsDirectional': false,
              'composingBase': -1,
              'composingExtent': -1,
            },
          ],
        },
      ],
    });
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.textInput.name,
      message,
      (_) {},
    );
    await tester.pump();
    expect(sent.where((event) => event['type'] == 'text').toList(), [
      <String, Object>{'type': 'text', 'text': 'hello'},
    ]);
  });

  testWidgets('tapping an editable target does not auto-open the keyboard on Android', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(
      tester,
      onProbeTextTarget: (point) async => true,
    );
    await tester.tap(find.byKey(const Key('session.videoTap')));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isFalse);
    // The keyboard button remains the only way to summon the keyboard.
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('an editable Android tap offers paste and keeps the keyboard closed', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    var probes = 0;
    await pumpPage(
      tester,
      onProbeTextTarget: (point) async {
        probes++;
        return true;
      },
    );
    await tester.tap(find.byKey(const Key('session.videoTap')));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(probes, 1);
    expect(find.byKey(const Key('selection.paste')), findsOneWidget);
    expect(find.byKey(const Key('selection.copy')), findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('session chrome auto-hides after 3s idle', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    expect(find.byKey(const Key('session.chrome')), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(find.byKey(const Key('session.chrome')), findsNothing);
  });

  testWidgets('resume reveals the keyboard button without a tap on the desktop', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    const key = Key('session.keyboard');
    await tester.pump(const Duration(seconds: 5));
    expect(find.byKey(key), findsNothing);
    final before = link.commands.length;
    for (final event in [AppLifecycleState.inactive, AppLifecycleState.hidden,
        AppLifecycleState.paused, AppLifecycleState.hidden, AppLifecycleState.inactive,
        AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(event);
      await tester.pump();
    }
    expect(find.byKey(key), findsOneWidget);
    expect(link.commands.skip(before).where((c) => c['cmd'] == 'input'), isEmpty);
    await tester.tap(find.byKey(key));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('mapper and rendered video share the fitted viewport', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpPage(tester);
    final page = tester.widget<SessionPage>(find.byType(SessionPage));
    final texture = tester.getRect(find.byKey(const Key('session.texture')));
    expect(page.input.videoRect.left, closeTo(texture.left, 0.001));
    expect(page.input.videoRect.top, closeTo(texture.top, 0.001));
    expect(page.input.videoRect.width, closeTo(texture.width, 0.001));
    expect(page.input.videoRect.height, closeTo(texture.height, 0.001));
  });

  testWidgets('tap on session toggles chrome back on', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await tester.pump(const Duration(seconds: 4));
    expect(find.byKey(const Key('session.chrome')), findsNothing);
    await tester.tap(find.byKey(const Key('session.videoTap')));
    await tester.pump();
    expect(find.byKey(const Key('session.chrome')), findsOneWidget);
  });

  testWidgets('stats micro-pill is not shown on the session overlay', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    statistics = VideoStatistics(status: DecoderStatus.hardware, decoded: 42);
    await pumpPage(tester);
    expect(find.byKey(const Key('session.stats')), findsNothing);
  });

  testWidgets('keyboard glass button opens a direct system IME connection', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    expect(find.byKey(const Key('session.keyboard')), findsOneWidget);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    expect(find.byKey(const Key('session.ime')), findsNothing);
    expect(find.byKey(const Key('session.imeCommit')), findsNothing);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    expect(find.byKey(const Key('session.chrome')), findsNothing);
  });

  testWidgets('display selector appears only for multiple remote displays', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    var selected = -1;
    await pumpPage(tester, onSelectDisplay: (index) => selected = index);
    expect(find.byKey(const Key('session.displays')), findsNothing);
    link.emit(<String, dynamic>{
      'type': 'event',
      'event': <String, dynamic>{
        'type': 'hello',
        'displays': <Object>[
          <String, Object>{'index': 0, 'name': 'Main', 'width': 1920, 'height': 1080},
        ],
        'current': 0,
        'shown': <int>[0],
      },
    });
    await tester.pump();
    expect(find.byKey(const Key('session.displays')), findsNothing);
    link.emit(<String, dynamic>{
      'type': 'event',
      'event': <String, dynamic>{
        'type': 'displays',
        'displays': <Object>[
          <String, Object>{'index': 0, 'name': 'Main', 'width': 1920, 'height': 1080},
          <String, Object>{'index': 1, 'name': 'Second', 'width': 1920, 'height': 1080},
        ],
        'current': 0,
        'shown': <int>[0],
      },
    });
    await tester.pump();
    expect(find.byKey(const Key('session.displays')), findsOneWidget);
    await tester.tap(find.byKey(const Key('session.displays')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('session.display.1')).last);
    await tester.pumpAndSettle();
    expect(selected, 1);
  });

  testWidgets('system keyboard dismissal restores session chrome', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('session.videoTap')));
    await tester.pump();
    final message = const JSONMessageCodec().encodeMessage(<String, Object?>{
      'method': 'TextInputClient.onConnectionClosed',
      'args': <Object?>[-1],
    });
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.textInput.name,
      message,
      (_) {},
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('session.videoTap')));
    await tester.pump();

    expect(find.byKey(const Key('session.keyboard')), findsOneWidget);
    expect(find.byKey(const Key('clipboard.copy')), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    expect(find.byKey(const Key('session.chrome')), findsNothing);
    expect(find.byKey(const Key('session.keyboard')), findsNothing);
  });

  testWidgets('system IME hide keeps compact session actions reachable', (tester) async {
    final clipboard = mockClipboard();
    coordinator = await buildConnectedCoordinator(tester, link);
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpPage(tester, onToggleLandscape: () {});
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 240);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    link.emit(<String, dynamic>{'type': 'clipboard', 'text': 'stale after hide'});
    await tester.pump();
    link.emit(<String, dynamic>{'type': 'clipboard', 'text': 'remote after hide'});
    await tester.pump();

    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('session.landscape')), findsOneWidget);
    expect(tester.getSize(find.byKey(const Key('session.chrome'))).height, 28);
    for (final key in <Key>[
      const Key('clipboard.copy'),
      const Key('clipboard.paste'),
      const Key('session.disconnect'),
    ]) {
      expect(tester.getRect(find.byKey(key)).height, 28);
      expect(tester.getRect(find.byKey(key)).width, 28);
    }

    await tester.tap(find.byKey(const Key('clipboard.copy')));
    await tester.pump();
    expect(clipboard.text, 'remote after hide');
    clipboard.text = 'local after hide';
    await tester.tap(find.byKey(const Key('clipboard.paste')));
    await tester.pump();
    await tester.pump();
    final clipboards = link.commands.where((command) => command['cmd'] == 'clipboard').toList();
    expect(clipboards.last['text'], 'local after hide');
    link.pending.removeLast().complete(null);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1600));

    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 240);
    await tester.pump();
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pump();
    await tester.pump();

    var disconnects = 0;
    final page = tester.widget<SessionPage>(find.byType(SessionPage));
    await tester.pumpWidget(
      MaterialApp(
        theme: fusionTheme(Brightness.light),
        home: SessionPage(
          key: const Key('replacement-session'),
          strings: page.strings,
          coordinator: page.coordinator,
          input: page.input,
          ime: page.ime,
          textureId: page.textureId,
          readStatistics: page.readStatistics,
          onInputEvents: page.onInputEvents,
          onDisconnect: () => disconnects++,
          onLogout: page.onLogout,
          onOpenDiagnostics: page.onOpenDiagnostics,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('session.disconnect')));
    await tester.pump();
    expect(disconnects, 1);
    expect(sent.where((event) => event['type'] == 'releaseAll'), isNotEmpty);
  });

  testWidgets('device and Mac app full screen controls are independent', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    var toggled = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: fusionTheme(Brightness.light),
        home: SessionPage(
          strings: UiStrings(UiLocale.en),
          coordinator: coordinator,
          input: input,
          ime: ime,
          textureId: textureId,
          readStatistics: () => statistics,
          onInputEvents: (events) => sent.addAll(events.map((event) => event.toJson())),
          onDisconnect: () {},
          onLogout: () {},
          onOpenDiagnostics: () {},
          onToggleFullscreen: () => toggled++,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('session.fullscreen')));
    await tester.pump();
    expect(toggled, 1);
    expect(sent, isEmpty);
    await tester.tap(macFullscreen);
    await tester.pump();
    expect(toggled, 1);
    expect(sent.skip(1), fullscreenChord);
  });

  testWidgets('disconnect and diagnostics buttons are wired', (tester) async {
    coordinator = await buildConnectedCoordinator(tester, link);
    var disconnected = 0;
    var opened = 0;
    await pumpPage(tester, onDisconnect: () => disconnected++, onOpenDiagnostics: () => opened++);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('session.disconnect')));
    await tester.pump();
    expect(disconnected, 1);
    await tester.tap(find.byKey(const Key('session.keyboard')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('session.diagnostics')));
    await tester.pump();
    expect(opened, 1);
  });
}
