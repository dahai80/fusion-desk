import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/input/input_controller.dart';
import 'package:fusion_desk/src/session/console_client.dart';
import 'package:fusion_desk/src/session/host_identity_store.dart';
import 'package:fusion_desk/src/session/link_monitor.dart';
import 'package:fusion_desk/src/session/link_quality.dart';
import 'package:fusion_desk/src/session/pending_calls.dart';
import 'package:fusion_desk/src/session/session_coordinator.dart';
import 'package:fusion_desk/src/session/session_models.dart';

import 'session_coordinator_test.dart' show FakeLink, FakeStore, FakeTimer;

const _tap = [
  MouseMoveInput(x: 0.14739, y: 0.32901),
  MouseButtonInput(button: 'left', down: true),
  MouseButtonInput(button: 'left', down: false),
];

void main() {
  test('slow upgrade starts small and recovery requires progress at each step', () {
    final policy = LinkQuality()..opened(const Duration(milliseconds: 1500));
    QualitySettings target() => policy.target(balancedQuality);
    expect((target().maxShort, target().fps, target().bitrateKbps), (360, 8, 260));
    void good(int count, {bool video = true}) {
      for (var n = 0; n < count; n++) {
        policy.sample(const Duration(milliseconds: 70), receivedVideo: video);
      }
    }

    good(3);
    good(1, video: false);
    good(3);
    expect(target().maxShort, 360);
    good(1);
    expect(target().maxShort, 540);
    good(4);
    expect(target().maxShort, 720);
    good(4);
    expect(target(), same(balancedQuality));
    policy.sample(const Duration(milliseconds: 450), receivedVideo: true);
    expect(target().maxShort, 540);
    policy.sample(const Duration(seconds: 2), receivedVideo: true);
    expect(target().maxShort, 360);
  });

  test('never increases custom settings and honors disabled adaptation', () {
    final policy = LinkQuality()..stalled();
    const low = QualitySettings(fps: 4, maxShort: 240, bitrateKbps: 160, codec: 'h265');
    expect(policy.target(low).toJson(), low.toJson());
    const fixed = QualitySettings(adaptive: false, maxShort: 0);
    expect(policy.target(fixed), same(fixed));
    expect(policy.target(const QualitySettings(maxShort: 0)).maxShort, 360);
    policy.reset();
    expect(policy.target(balancedQuality), same(balancedQuality));
  });

  test('infers growing video backlog without comparing wall clocks or penalizing idle capture', () {
    final policy = LinkQuality();
    policy.videoTiming(captureUs: 750000000, arrivalUs: 10000);
    policy.videoTiming(captureUs: 752000000, arrivalUs: 2010000);
    expect(policy.peakDelayMs, 0);
    policy.videoTiming(captureUs: 752030000, arrivalUs: 2770000);
    expect(policy.peakDelayMs, 730);
    policy.sample(const Duration(milliseconds: 35), receivedVideo: true);
    expect(policy.target(balancedQuality).maxShort, 360);
    policy.resetTiming();
    policy.videoTiming(captureUs: 12, arrivalUs: 9900000);
    expect(policy.peakDelayMs, 0);
  });

  test('tap tracking is bounded and never replays a rejected or ambiguous click', () async {
    final monitor = LinkMonitor((_) {});
    final pending = <Completer<Object?>>[];
    var notifications = 0;
    for (var i = 0; i < 10; i++) {
      monitor.tap(
        zoomed: true,
        request: () {
          final c = Completer<Object?>();
          pending.add(c);
          return c.future;
        },
        oneWay: () => notifications++,
      );
    }
    expect(pending, hasLength(8));
    expect(notifications, 2);
    pending[0].completeError(const ConsoleRequestTimeout(15));
    pending[1].completeError(const ConsoleReplyError('secret-server-message'));
    pending[2].completeError(const ConsoleRequestLimit());
    pending[3].complete(null);
    await Future<void>.delayed(Duration.zero);
    expect(notifications, 3);
    final lines = monitor.history.join('\n');
    expect(lines, contains('receipt timed out'));
    expect(lines, contains('rejected by console'));
    expect(lines, isNot(contains('secret-server-message')));
    expect(lines, contains('Tap #4 zoomed=true accepted by console'));
    monitor.stop();
    for (final c in pending.skip(4)) {
      c.complete(null);
    }
    await Future<void>.delayed(Duration.zero);
    expect(monitor.history.where((s) => s.contains('accepted by console')), hasLength(1));
    monitor.reset();
    expect(monitor.history, isEmpty);
  });

  test('timeout lowers active settings without disconnecting or blocking zoom taps', () async {
    final link = FakeLink();
    final session = SessionCoordinator(
      identity: HostIdentityStore(FakeStore()),
      linkFactory: () async => link,
      monitorLink: true,
      initialQuality: balancedQuality,
    );
    final sub = session.media.listen((_) {});
    try {
      final connecting = session.connect('123456');
      await Future<void>.delayed(Duration.zero);
      link.succeed();
      await Future<void>.delayed(Duration.zero);
      await connecting;
      expect(link.commands.last['cmd'], 'ping');
      link.pending.removeFirst().completeError(const ConsoleRequestTimeout(1));
      await Future<void>.delayed(Duration.zero);
      expect(link.commands.last['cmd'], 'settings');
      expect((link.commands.last['settings'] as Map)['maxShort'], 360);
      expect(session.quality.maxShort, 1080);
      expect(session.streamQuality.maxShort, 360);
      await session.sendInput(_tap, zoomed: true);
      await session.sendInput(const [MouseMoveInput(x: 0.1, y: 0.2)]);
      expect(link.pending, hasLength(1));
      expect(link.commands.last['cmd'], 'input');
      final video = Uint8List(29)
        ..[4] = 1
        ..[7] = 24
        ..[8] = 37;
      link.emitBinary(video);
      await Future<void>.delayed(Duration.zero);
      expect(link.sentBinary.single[5], 37);
      link.succeed();
      await Future<void>.delayed(Duration.zero);
      final history = session.linkHistory.join('\n');
      expect(history, contains('Tap #1 zoomed=true queued'));
      expect(history, contains('Tap #1 zoomed=true accepted by console'));
      expect(history, isNot(contains('0.14739')));
      expect(history, isNot(contains('123456')));
      expect(session.currentState, isA<SessionConnected>());
      expect(link.commands.where((c) => c['cmd'] == 'connect'), hasLength(1));
      final fixed = session.updateQuality(balancedQuality.copyWith(adaptive: false));
      link.succeed();
      await Future<void>.delayed(Duration.zero);
      expect(await fixed, isTrue);
      session.decoderBacklog();
      expect(session.streamQuality.maxShort, 1080);
      expect((link.commands.last['settings'] as Map)['adaptive'], isFalse);
    } finally {
      await sub.cancel();
      await session.dispose();
    }
  });

  test('late pings and taps cannot change a reconnected session with a reused SID', () async {
    late FakeTimer retry;
    final first = FakeLink();
    final second = FakeLink();
    final links = [first, second].iterator;
    final session = SessionCoordinator(
      identity: HostIdentityStore(FakeStore()),
      timerFactory: (duration, action) => retry = FakeTimer(duration, action),
      linkFactory: () async {
        links.moveNext();
        return links.current;
      },
      monitorLink: true,
      initialQuality: balancedQuality,
    );
    try {
      final connecting = session.connect('123456');
      await Future<void>.delayed(Duration.zero);
      first.succeed();
      await Future<void>.delayed(Duration.zero);
      await connecting;
      await session.sendInput(_tap, zoomed: true);
      first.drop();
      await Future<void>.delayed(Duration.zero);
      expect(retry.delay, const Duration(seconds: 5));
      retry.fire();
      await Future<void>.delayed(Duration.zero);
      expect((second.commands.single['settings'] as Map)['maxShort'], 360);
      second.succeed();
      await Future<void>.delayed(Duration.zero);
      expect(session.currentState, isA<SessionConnected>());
      first.succeed();
      first.succeed();
      await Future<void>.delayed(Duration.zero);
      expect(session.roundTripMs, isNull);
      expect(session.linkHistory.join(' '), isNot(contains('accepted by console')));
      session.onAppBackground();
      second.succeed();
      await Future<void>.delayed(Duration.zero);
      expect(second.commands.where((e) => e['cmd'] == 'ping'), hasLength(1));
      expect(session.roundTripMs, isNull);
    } finally {
      await session.dispose();
    }
  });
}
