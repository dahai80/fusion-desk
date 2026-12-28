import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/input/input_controller.dart';
import 'package:fusion_desk/src/session/console_client.dart';
import 'package:fusion_desk/src/session/connection_settings.dart';
import 'package:fusion_desk/src/session/host_identity_store.dart';
import 'package:fusion_desk/src/session/link_monitor.dart';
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
  test('iOS keeps chosen FPS, cap, bitrate and adaptive switch on relaunch', () async {
    final storage = FakeStore();
    final store = ConnectionSettingsStore(storage);
    expect((await store.loadIosQuality()).adaptive, isFalse);
    final explicit = iosInitialQuality.copyWith(fps: 60, maxShort: 1440, bitrateKbps: 16000);
    await store.saveIosQuality(explicit);
    final after = ConnectionSettingsStore(storage);
    expect((await after.loadIosQuality()).toJson(), explicit.toJson());
    await after.reset();
    expect((await after.loadIosQuality()).toJson(), iosInitialQuality.toJson());
  });

  test('infers growing video backlog without comparing wall clocks or penalizing idle capture', () {
    final policy = DeliveryTiming();
    policy.videoTiming(captureUs: 750000000, arrivalUs: 10000);
    policy.videoTiming(captureUs: 752000000, arrivalUs: 2010000);
    expect(policy.backlogged, isFalse);
    expect(policy.takePeakMs(), 0);
    policy.videoTiming(captureUs: 752030000, arrivalUs: 2770000);
    expect(policy.backlogged, isTrue);
    expect(policy.takePeakMs(), 730);
    policy.resetTiming();
    expect(policy.backlogged, isFalse);
    policy.videoTiming(captureUs: 12, arrivalUs: 9900000);
    expect(policy.takePeakMs(), 0);
  });

  test('slow delivery can fall behind without a local decode queue', () {
    final policy = DeliveryTiming();
    for (var i = 0; i < 11; i++) {
      policy.videoTiming(captureUs: 1200000000 + i * 30000, arrivalUs: 1000 + i * 85000);
    }
    expect(policy.backlogged, isTrue);
    policy.videoTiming(captureUs: 0, arrivalUs: 930000);
    expect(policy.backlogged, isFalse);
    policy.videoTiming(captureUs: 30, arrivalUs: 1900000);
    expect(policy.backlogged, isFalse);
    policy.videoTiming(captureUs: 5000030, arrivalUs: 9500000);
    expect(policy.backlogged, isFalse);
  });

  test('tap tracking is bounded and never replays a rejected or ambiguous click', () async {
    final monitor = LinkMonitor((_) {});
    final pending = <Completer<Object?>>[];
    var notifications = 0;
    for (var i = 0; i < 10; i++) {
      monitor.trackInput(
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

  test('committed text uses one receipt and keeps contents out of history', () async {
    final link = FakeLink();
    final session = SessionCoordinator(
      identity: HostIdentityStore(FakeStore()),
      linkFactory: () async => link,
      monitorLink: true,
    );
    try {
      final connecting = session.connect('123456');
      await Future<void>.delayed(Duration.zero);
      link.succeed();
      await connecting;
      link.succeed(); // First RTT probe.
      await session.sendInput(const [TextInput(text: '中文fixture')]);
      expect(link.commands.last['cmd'], 'input');
      link.succeed();
      await Future<void>.delayed(Duration.zero);
      expect(session.linkHistory.join(' '), contains('Text #1 accepted by console'));
      expect(session.linkHistory.join(' '), isNot(contains('fixture')));
      link.drop();
      await Future<void>.delayed(Duration.zero);
      await session.sendInput(const [TextInput(text: 'offline')]);
      expect(link.commands.where((e) => e['cmd'] == 'input'), hasLength(1));
    } finally {
      await session.dispose();
    }
  });

  test('timeouts and decoder pressure cannot override user quality or block taps', () async {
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
      session.decoderBacklog();
      expect(link.commands.where((c) => c['cmd'] == 'settings'), isEmpty);
      expect(session.quality, same(balancedQuality));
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
      expect(session.quality.maxShort, 1080);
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
      final fixed = session.updateQuality(iosInitialQuality.copyWith(maxShort: 1440, fps: 60));
      first.pending.removeLast().complete(null);
      expect(await fixed, isTrue);
      first.drop();
      await Future<void>.delayed(Duration.zero);
      expect(retry.delay, const Duration(seconds: 5));
      retry.fire();
      await Future<void>.delayed(Duration.zero);
      expect(
        second.commands.single['settings'],
        iosInitialQuality.copyWith(maxShort: 1440, fps: 60).toJson(),
      );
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
