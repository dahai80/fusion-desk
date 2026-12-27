import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/platform/method_video_channel.dart';
import 'package:fusion_desk/src/video/frame_queue.dart';
import 'package:fusion_desk/src/video/native_video_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fusion.desk/video');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const config = H264Config(width: 640, height: 400);
  final frame = VideoFrame(sequence: 1, captureUs: 42, keyframe: true, bytes: Uint8List(8));

  late MethodVideoChannel video;
  late List<int> shown;
  late List<MethodCall> calls;
  late int ticket;
  late bool accepted;
  late Future<int> Function() surfaceCount;

  setUp(() {
    ticket = 3;
    accepted = true;
    shown = [];
    calls = [];
    surfaceCount = () async => 0;
    video = MethodVideoChannel(channel: channel, pictureTicket: () => ticket, pollRenderedFrames: true);
    video.listenForPictures(shown.add);
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'start' => {'hardware': true},
        'decode' => accepted,
        'renderedFrames' => await surfaceCount(),
        _ => null,
      };
    });
  });

  tearDown(() {
    video.listenForPictures(null);
    messenger.setMockMethodCallHandler(channel, null);
  });

  testWidgets('one static frame needs real surface output and is reported only once', (tester) async {
    await video.start(config);
    await video.decode(frame);
    await tester.pump(const Duration(milliseconds: 60));
    expect(shown, isEmpty);
    surfaceCount = () async => 1;
    await tester.pump(const Duration(milliseconds: 120));
    expect(shown, [3]);
    await video.decode(frame);
    await tester.pump(const Duration(seconds: 10));
    expect(calls.where((call) => call.method == 'renderedFrames'), hasLength(2));
    expect(shown, [3]);
  });

  testWidgets('late surface replies cannot unlock a new decoder or foreground', (tester) async {
    final old = Completer<int>();
    surfaceCount = () => old.future;
    await video.start(config);
    await video.decode(frame);
    await tester.pump(const Duration(milliseconds: 60));
    ticket++;
    await video.start(config);
    old.complete(9);
    await tester.pump();
    expect(shown, isEmpty);
    surfaceCount = () async => 1;
    await video.decode(frame);
    await tester.pump(const Duration(milliseconds: 60));
    expect(shown, [4]);
  });

  testWidgets('rejects failed submissions and cancels pending polls when disposed', (tester) async {
    await video.start(config);
    accepted = false;
    await video.decode(frame);
    await tester.pump(const Duration(seconds: 1));
    expect(calls.where((call) => call.method == 'renderedFrames'), isEmpty);
    accepted = true;
    await video.decode(frame);
    await video.dispose();
    await tester.pump(const Duration(seconds: 1));
    expect(calls.where((call) => call.method == 'renderedFrames'), isEmpty);
    expect(shown, isEmpty);
  });
}
