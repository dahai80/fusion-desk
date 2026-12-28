import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/input/input_controller.dart';
import 'package:fusion_desk/src/session/first_picture.dart';
import 'package:fusion_desk/src/session/host_identity_store.dart';
import 'package:fusion_desk/src/session/pending_calls.dart';
import 'package:fusion_desk/src/session/session_coordinator.dart';
import 'package:fusion_desk/src/session/session_models.dart';

import 'session_coordinator_test.dart' show FakeLink, FakeStore;

class Harness {
  Harness({this.openDelay = Duration.zero, this.preference});

  final Duration openDelay;
  final QualitySettings? preference;
  DateTime time = DateTime.utc(2026, 1, 1);
  final links = <FakeLink>[];
  final shared = <bool>[];
  Future<FakeLink> open({bool single = false}) async {
    final link = FakeLink();
    time = time.add(openDelay);
    links.add(link);
    shared.add(single);
    return link;
  }

  late final SessionCoordinator session = SessionCoordinator(
    identity: HostIdentityStore(FakeStore()),
    now: () => time,
    initialQuality: preference,
    monitorLink: true,
    requireRenderedVideo: true,
    linkFactory: open,
    sharedVideoLinkFactory: () => open(single: true),
  );
  late final StreamSubscription<Uint8List> sub;

  Future<void> connect(WidgetTester tester) async {
    sub = session.media.listen((_) {});
    final connected = session.connect('123456');
    await tester.pump();
    links.single.succeed();
    await connected;
    await tester.pump();
    expect(session.currentState, isA<SessionConnected>());
  }

  Future<void> tick(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      final link = links.last;
      if (link.pending.isNotEmpty && link.commands.last['cmd'] != 'connect') {
        link.succeed();
        await tester.pump();
      }
      await tester.pump(const Duration(seconds: 1));
    }
  }

  void close() {
    // Cancel watchdogs synchronously before the binding checks its timers.
    unawaited(session.dispose());
    unawaited(sub.cancel());
  }
}

Uint8List video({int stream = 0}) {
  final b = Uint8List(33);
  b[4] = 1;
  b[5] = 1;
  b[7] = 24;
  final data = ByteData.sublistView(b);
  data.setUint32(8, 1, Endian.little);
  data.setUint16(12, 1670, Endian.little);
  data.setUint16(14, 1080, Endian.little);
  b[16] = stream;
  b.setRange(28, 33, [0, 0, 0, 1, 0x65]);
  return b;
}

void main() {
  testWidgets('long sleep replaces both lanes once without waiting for stale socket timers', (tester) async {
    final h = Harness();
    try {
      await h.connect(tester);
      final ticket = h.session.pictureTicket;
      h.session.picturePresented(ticket);
      final old = h.links.single;
      h.session.onAppBackground();
      h.time = h.time.add(const Duration(minutes: 7));
      h.session.onAppBackground();
      await tester.pump(const Duration(minutes: 7));
      expect(h.links, hasLength(1));
      h.session.onAppForeground();
      h.session.onAppForeground();
      await tester.pump();
      expect(old.open, isFalse);
      expect(h.links, hasLength(2));
      expect(h.shared.last, isFalse);
      expect(h.links.last.commands.single['cmd'], 'connect');
      h.session.picturePresented(ticket);
      await h.session.sendInput([const TextInput(text: 'dropped')]);
      h.links.last.succeed();
      await tester.pump();
      expect(h.session.pictureState.value, PictureState.waiting);
      h.session.picturePresented(h.session.pictureTicket);
      await h.session.sendInput([const TextInput(text: 'fresh')]);
      final sent = h.links.last.commands.where((e) => e['cmd'] == 'input');
      expect(sent, hasLength(1));
      expect(sent.single.toString(), contains('fresh'));
    } finally {
      h.close();
      await tester.pump();
    }
  });

  testWidgets('a silently closed socket is replaced as soon as the app resumes', (tester) async {
    final h = Harness();
    try {
      await h.connect(tester);
      final stale = h.session.pictureTicket;
      h.session.picturePresented(stale);
      h.session.onAppBackground();
      h.links.single.open = false;
      h.session.onAppForeground();
      h.session.onAppForeground();
      await tester.pump();
      expect(h.links, hasLength(2));
      expect(h.shared.last, isFalse);
      h.session.picturePresented(stale);
      expect(h.session.pictureState.value, PictureState.waiting);
      h.links.last.succeed();
      await tester.pump();
      h.session.picturePresented(h.session.pictureTicket);
      expect(h.session.pictureState.value, PictureState.ready);
    } finally {
      h.close();
      await tester.pump();
    }
  });

  testWidgets('stale control ping is ignored, current timeout repairs even with live video', (tester) async {
    final h = Harness();
    try {
      await h.connect(tester);
      h.session.picturePresented(h.session.pictureTicket);
      final previous = h.links.single.pending.removeFirst();
      h.session.onAppBackground();
      h.session.onAppForeground();
      h.session.picturePresented(h.session.pictureTicket);
      previous.completeError(const ConsoleRequestTimeout(1));
      await tester.pump();
      expect(h.links, hasLength(1));
      h.links.single.pending.removeFirst().completeError(const ConsoleRequestTimeout(2));
      await tester.pump();
      expect(h.links, hasLength(2));
      expect(h.links.first.open, isFalse);
      h.links.last.succeed();
      await tester.pump();
      h.session.picturePresented(h.session.pictureTicket);
      await h.tick(tester, 12);
      expect(h.links, hasLength(2));
    } finally {
      h.close();
      await tester.pump();
    }
  });

  testWidgets('two missing control replies after first picture replace both lanes, never a tap', (tester) async {
    final h = Harness();
    try {
      await h.connect(tester);
      final old = h.links.single;
      final previous = h.session.pictureTicket;
      h.session.picturePresented(previous);
      old.succeed();
      await tester.pump();
      const tap = [
        MouseMoveInput(x: 0.25, y: 0.5),
        MouseButtonInput(button: 'left', down: true),
        MouseButtonInput(button: 'left', down: false),
      ];
      await h.session.sendInput(tap);
      final staleInput = old.pending.removeFirst();
      for (var i = 0; i < 2; i++) {
        await tester.pump(const Duration(seconds: 2));
        old.emitBinary(video());
        await tester.pump();
        expect(old.commands.last['cmd'], 'ping');
        old.pending.removeFirst().completeError(ConsoleRequestTimeout(i + 1));
        await tester.pump();
        if (i == 0) expect(h.links, hasLength(1));
      }
      expect(h.links, hasLength(2));
      expect(old.open, isFalse);
      expect(h.shared.last, isFalse);
      expect(h.session.pictureState.value, PictureState.waiting);
      final fresh = h.links.last;
      expect(fresh.commands.single['settings'], qualityPresets.first.settings.toJson());
      staleInput.complete(null);
      fresh.succeed();
      await tester.pump();
      h.session.picturePresented(previous);
      await h.session.sendInput(tap);
      expect(fresh.commands.where((e) => e['cmd'] == 'input'), isEmpty);
      expect(h.session.linkHistory.join(' '), isNot(contains('Tap #1 zoomed=false accepted')));
      h.session.picturePresented(h.session.pictureTicket);
      await h.session.sendInput(tap);
      expect(fresh.commands.where((e) => e['cmd'] == 'input'), hasLength(1));
    } finally {
      h.close();
      await tester.pump();
    }
  });

  testWidgets('a healthy control reply clears the streak even on an idle desktop', (tester) async {
    final h = Harness();
    try {
      await h.connect(tester);
      h.session.picturePresented(h.session.pictureTicket);
      final link = h.links.single;
      for (var i = 0; i < 5; i++) {
        if (i.isEven) {
          link.pending.removeFirst().completeError(ConsoleRequestTimeout(i));
        } else {
          link.succeed();
        }
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
      }
      expect(h.links, hasLength(1));
      expect(h.session.pictureState.value, PictureState.ready);
      expect(h.session.quality.toJson(), const QualitySettings().toJson());
    } finally {
      h.close();
      await tester.pump();
    }
  });

  testWidgets('slow setup starts light, but a manual choice survives control recovery', (tester) async {
    final h = Harness(openDelay: const Duration(milliseconds: 1800));
    try {
      await h.connect(tester);
      final link = h.links.single;
      expect(link.commands.first['settings'], qualityPresets.first.settings.toJson());
      expect(h.session.quality.toJson(), qualityPresets.first.settings.toJson());
      h.session.picturePresented(h.session.pictureTicket);
      link.succeed();
      await tester.pump();
      final update = h.session.updateQuality(balancedQuality);
      link.succeed();
      expect(await update, isTrue);
      for (var i = 0; i < 2; i++) {
        await tester.pump(const Duration(seconds: 2));
        link.pending.removeFirst().completeError(ConsoleRequestTimeout(i));
        await tester.pump();
      }
      expect(h.links, hasLength(2));
      expect(h.links.last.commands.single['settings'], balancedQuality.toJson());
    } finally {
      h.close();
      await tester.pump();
    }
  });

  testWidgets('a saved fixed target survives a slow open and a silent control channel', (tester) async {
    final h = Harness(openDelay: const Duration(seconds: 4), preference: iosInitialQuality);
    try {
      await h.connect(tester);
      final first = h.links.single;
      expect(first.commands.first['settings'], iosInitialQuality.toJson());
      h.session.picturePresented(h.session.pictureTicket);
      for (var i = 0; i < 2; i++) {
        first.pending.removeFirst().completeError(ConsoleRequestTimeout(i));
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
      }
      expect(h.links, hasLength(2));
      expect(h.links.last.commands.single['settings'], iosInitialQuality.toJson());
      h.links.last.succeed();
      await tester.pump();
      h.session.picturePresented(h.session.pictureTicket);
      await h.tick(tester, 12);
      expect(h.links, hasLength(2));
    } finally {
      h.close();
      await tester.pump();
    }
  });

  testWidgets('a host-online event cannot restart a sleeping or ended session', (tester) async {
    final h = Harness();
    try {
      await h.connect(tester);
      final link = h.links.single;
      link.emit({'type': 'closed', 'reason': {'kind': 'hostEnded'}});
      await tester.pump();
      expect(h.session.currentState, isA<SessionEnded>());
      h.session.onAppBackground();
      link.emit({'type': 'hostOnline', 'code': '123456'});
      await tester.pump();
      h.session.onAppForeground();
      link.emit({'type': 'hostOnline', 'code': '123456'});
      await tester.pump();
      link.drop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 30));
      expect(h.links, hasLength(1));
      expect(link.commands.where((e) => e['cmd'] == 'connect'), hasLength(1));
      expect(h.session.currentState, isA<SessionEnded>());
    } finally {
      h.close();
      await tester.pump();
    }
  });

  for (final videoArrives in [false, true]) {
    testWidgets('fresh link replaces a silent mobile session (packets=$videoArrives)', (tester) async {
      final h = Harness();
      try {
        await h.connect(tester);
        // Control replies keep arriving but no decoded texture is consumed.
        for (var i = 0; i < 25 && h.links.length == 1; i++) {
          if (videoArrives) h.links.single.emitBinary(video());
          await h.tick(tester, 1);
        }
        expect(h.links, hasLength(2));
        expect(h.links.first.open, isFalse);
        expect(h.links.last.commands.single['cmd'], 'connect');
        expect(h.shared, [false, !videoArrives]);
        expect(h.links.last.commands.first['settings'], h.links.first.commands.first['settings']);
        // The gateway can reuse the original SID. Old frames must not
        // complete the replacement, and retries must not loop forever.
        h.links.last.succeed();
        await tester.pump();
        h.session.picturePresented(h.session.pictureTicket - 1);
        if (videoArrives) h.links.last.emitBinary(video());
        await h.tick(tester, 45);
        expect(h.links, hasLength(2));
        expect(h.session.pictureState.value, videoArrives ? PictureState.noOutput : PictureState.noPackets);
        h.session.picturePresented(h.session.pictureTicket);
        expect(h.session.pictureState.value, PictureState.ready);
        h.session.retryPicture();
        await tester.pump();
        expect(h.links, hasLength(2));
      } finally {
        h.close();
        await tester.pump();
      }
    });
  }

  testWidgets('one static lock-screen picture stays valid past three minutes', (tester) async {
    final h = Harness();
    try {
      await h.connect(tester);
      h.links.single.emitBinary(video());
      await tester.pump();
      h.session.picturePresented(h.session.pictureTicket);
      await tester.pump(const Duration(minutes: 3, seconds: 8));
      expect(h.links, hasLength(1));
      expect(h.session.pictureState.value, PictureState.ready);
    } finally {
      h.close();
      await tester.pump();
    }
  });

  testWidgets('background pauses repair and a fresh foreground needs its own output', (tester) async {
    final h = Harness();
    try {
      await h.connect(tester);
      final ticket = h.session.pictureTicket;
      h.session.picturePresented(ticket);
      h.session.onAppBackground();
      await tester.pump(const Duration(seconds: 7));
      expect(h.links, hasLength(1));
      h.session.onAppForeground();
      h.session.onAppForeground();
      expect(h.session.pictureTicket, isNot(ticket));
      h.session.picturePresented(ticket);
      expect(h.session.pictureState.value, PictureState.waiting);
      await h.tick(tester, 9);
      expect(h.links, hasLength(1));
      await h.tick(tester, 1);
      expect(h.links, hasLength(2));
      h.links.last.succeed();
      await tester.pump();
      h.session.picturePresented(h.session.pictureTicket);
      await h.tick(tester, 21);
      expect(h.session.pictureState.value, PictureState.ready);
      expect(h.links, hasLength(2));
    } finally {
      h.close();
      await tester.pump();
    }
  });

  testWidgets('early output on the new socket survives slow control handshake', (tester) async {
    final h = Harness();
    try {
      await h.connect(tester);
      await h.tick(tester, 10);
      h.session.picturePresented(h.session.pictureTicket);
      h.links.last.succeed();
      await tester.pump();
      await h.tick(tester, 14);
      expect(h.links, hasLength(2));
      expect(h.session.pictureState.value, PictureState.ready);
    } finally {
      h.close();
      await tester.pump();
    }
  });

  testWidgets('a blind tap or typed text is dropped, safety releases still pass', (tester) async {
    final h = Harness();
    try {
      await h.connect(tester);
      await h.session.sendInput(const [
        MouseMoveInput(x: 0.3, y: 0.4),
        MouseButtonInput(button: 'left', down: true),
        TextInput(text: 'fixture'),
      ]);
      await h.session.sendInput(const [ReleaseAllInput()]);
      final sent = h.links.single.commands.where((c) => c['cmd'] == 'input');
      expect(sent.single['events'], [const ReleaseAllInput().toJson()]);
      h.session.picturePresented(h.session.pictureTicket);
      await h.tick(tester, 14);
      expect(sent, hasLength(1));
      expect(h.session.linkHistory.join(), isNot(contains('fixture')));
      await h.session.sendInput(const [MouseMoveInput(x: 0.2, y: 0.4)]);
      expect(sent, hasLength(2));
    } finally {
      h.close();
      await tester.pump();
    }
  });

  testWidgets('a manual retry is one fresh session and ignores duplicate taps', (tester) async {
    final h = Harness();
    try {
      await h.connect(tester);
      await h.tick(tester, 10);
      h.links.last.succeed();
      await tester.pump();
      await h.tick(tester, 12);
      expect(h.links, hasLength(2));
      h.session.retryPicture();
      h.session.retryPicture();
      await tester.pump();
      expect(h.shared, [false, true, false]);
      h.links.last.succeed();
      await tester.pump();
      h.session.picturePresented(h.session.pictureTicket);
      expect(h.session.pictureState.value, PictureState.ready);
    } finally {
      h.close();
      await tester.pump();
    }
  });

  for (final hostEnds in [false, true]) {
    testWidgets('stop pending repairs on disconnect (by host=$hostEnds)', (tester) async {
      final h = Harness();
      try {
        await h.connect(tester);
        final old = h.session.pictureTicket;
        await h.tick(tester, 4);
        if (hostEnds) {
          h.links.single.emit({
            'type': 'closed',
            'reason': {'kind': 'hostEnded'},
            'retry': false,
          });
        } else {
          await h.session.disconnect();
        }
        await tester.pump();
        h.session.picturePresented(old);
        h.session.onAppBackground();
        h.session.onAppForeground();
        await tester.pump(const Duration(seconds: 31));
        expect(h.links, hasLength(1));
        expect(h.session.currentState, isA<SessionEnded>());
        expect(h.session.pictureTicket, 0);
      } finally {
        h.close();
        await tester.pump();
      }
    });
  }
}
