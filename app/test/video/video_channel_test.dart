import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/platform/video_channel.dart';
import 'package:fusion_desk/src/protocol/keyframe_gate.dart';
import 'package:fusion_desk/src/video/frame_queue.dart';
import 'package:fusion_desk/src/video/native_video_controller.dart';
import 'package:fusion_desk/src/video/video_statistics.dart';

final class FakeVideoChannel implements VideoChannel {
    FakeVideoChannel();

    int? nextTextureId = 7;
    DecoderStatus startStatus = DecoderStatus.hardware;
    bool decodeResult = true;
    final List<VideoFrame> decoded = <VideoFrame>[];
    final List<H264Config> started = <H264Config>[];
    final List<int> destroyed = <int>[];
    bool disposed = false;

    @override
    int? createTexture() {
        return nextTextureId;
    }

    @override
    DecoderStatus start(H264Config config) {
        started.add(config);
        return startStatus;
    }

    @override
    bool decode(VideoFrame frame) {
        if (!decodeResult) {
            return false;
        }
        decoded.add(frame);
        return true;
    }

    @override
    void destroyTexture(int textureId) {
        destroyed.add(textureId);
    }

    @override
    void dispose() {
        disposed = true;
    }
}

const idrAnnexb = <int>[0, 0, 0, 1, 0x65, 1, 2, 3];
const interAnnexb = <int>[0, 0, 0, 1, 0x41, 1, 2, 3];

DateTime clockStart = DateTime(2026, 12, 21);

void main() {
    late FakeVideoChannel channel;
    late NativeVideoController controller;
    final diagnostics = <String>[];
    final keyframeRequests = <int>[];

    NativeVideoController build() {
        return NativeVideoController(
            channel: channel,
            gate: KeyframeGate(),
            now: () => clockStart,
            onDiagnostic: diagnostics.add,
        );
    }

    FrameAdmission submit(
        int sequence, {
            List<int> bytes = interAnnexb,
            int generation = 1,
            int offsetMs = 0,
        }) {
        clockStart = clockStart.add(Duration(milliseconds: offsetMs));
        return controller.submit(
            sequence: sequence,
            captureUs: sequence * 1000,
            annexB: Uint8List.fromList(bytes),
            generation: generation,
        );
    }

    setUp(() {
        channel = FakeVideoChannel();
        diagnostics.clear();
        keyframeRequests.clear();
        clockStart = DateTime(2026, 12, 21);
        controller = build();
        controller.generation = 1;
        controller.onRequestKeyframe = keyframeRequests.add;
    });

    group('prepare', () {
        test('returns the texture id from the channel', () {
            expect(controller.prepare(const Size(800, 450)), 7);
            expect(controller.statistics.status, DecoderStatus.idle);
        });

        test('a failed texture creation fails visibly', () {
            channel.nextTextureId = null;
            expect(controller.prepare(const Size(800, 450)), isNull);
            expect(controller.statistics.status, DecoderStatus.failed);
            expect(diagnostics, isNotEmpty);
        });
    });

    group('start', () {
        test('hardware decoding is accepted', () {
            controller.prepare(const Size(800, 450));
            controller.start(const H264Config(width: 1920, height: 1080));
            expect(controller.statistics.status, DecoderStatus.hardware);
            expect(submit(1, bytes: idrAnnexb).accepted, isTrue);
            expect(channel.decoded, hasLength(1));
        });

        test('software decoding is never accepted', () {
            channel.startStatus = DecoderStatus.software;
            controller.prepare(const Size(800, 450));
            controller.start(const H264Config(width: 1920, height: 1080));
            expect(controller.statistics.status, DecoderStatus.failed);
            expect(controller.statistics.terminal, isTrue);
            expect(submit(1, bytes: idrAnnexb).accepted, isFalse);
            expect(channel.decoded, isEmpty);
            expect(diagnostics, isNotEmpty);
        });
    });

    group('admission', () {
        setUp(() {
            controller.prepare(const Size(800, 450));
            controller.start(const H264Config(width: 1920, height: 1080));
        });

        test('stale generation frames are dropped but still acknowledged', () {
            final stale = submit(1, generation: 0);
            expect(stale.accepted, isFalse);
            expect(stale.shouldAck, isTrue);
            expect(controller.statistics.droppedStale, 1);
            expect(channel.decoded, isEmpty);
        });

        test('duplicate and out-of-order sequences do not corrupt state', () {
            expect(submit(10).accepted, isTrue);
            expect(submit(5).accepted, isTrue);
            expect(submit(10).accepted, isTrue);
            expect(channel.decoded, hasLength(3));
            expect(controller.statistics.decoded, 3);
        });

        test('keyframe-only restart after reset', () {
            expect(submit(1, bytes: idrAnnexb).accepted, isTrue);
            controller.reset();
            final inter = submit(2);
            expect(inter.accepted, isFalse);
            expect(controller.statistics.droppedByKeyframeGate, 1);
            expect(submit(3, bytes: idrAnnexb).accepted, isTrue);
            expect(submit(4).accepted, isTrue);
            expect(channel.decoded, hasLength(3));
        });

        test('resize to a new size restarts on a keyframe', () {
            expect(submit(1, bytes: idrAnnexb).accepted, isTrue);
            controller.resize(const Size(1280, 720));
            expect(submit(2).accepted, isFalse);
            expect(submit(3, bytes: idrAnnexb).accepted, isTrue);
            expect(channel.started, hasLength(2));
            expect(channel.started.last.width, 1280);
        });

        test('resize to the same size does not restart', () {
            expect(submit(1, bytes: idrAnnexb).accepted, isTrue);
            controller.resize(const Size(1920, 1080));
            expect(channel.started, hasLength(1));
            expect(submit(2).accepted, isTrue);
        });

        test('an oversize packet closes the controller visibly', () {
            final admission = submit(
                1,
                bytes: List<int>.filled(33 * 1024 * 1024, 0),
            );
            expect(admission.accepted, isFalse);
            expect(controller.statistics.terminal, isTrue);
            expect(controller.statistics.closeReason, 'oversizePacket');
            expect(diagnostics, isNotEmpty);
            expect(submit(2).accepted, isFalse);
        });
    });

    group('decode failures', () {
        setUp(() {
            controller.prepare(const Size(800, 450));
            controller.start(const H264Config(width: 1920, height: 1080));
        });

        test('failures request keyframes through the throttled gate', () {
            channel.decodeResult = false;
            expect(submit(1, bytes: idrAnnexb).accepted, isTrue);
            expect(keyframeRequests, hasLength(1));
            // Inside the 500 ms gate window: no second request.
            expect(submit(2, offsetMs: 100).accepted, isTrue);
            expect(keyframeRequests, hasLength(1));
            expect(submit(3, offsetMs: 500).accepted, isTrue);
            expect(keyframeRequests, hasLength(2));
            expect(controller.statistics.keyframeRequests, 2);
        });

        test('repeated failures become terminal', () {
            channel.decodeResult = false;
            for (var i = 1; i <= 5; i++) {
                submit(i, bytes: idrAnnexb);
            }
            expect(controller.statistics.terminal, isTrue);
            expect(controller.statistics.status, DecoderStatus.failed);
            expect(diagnostics, isNotEmpty);
            final before = keyframeRequests.length;
            expect(submit(6).accepted, isFalse);
            expect(keyframeRequests, hasLength(before));
            expect(channel.decoded, isEmpty);
        });
    });

    group('acknowledgement independence', () {
        setUp(() {
            controller.prepare(const Size(800, 450));
            controller.start(const H264Config(width: 1920, height: 1080));
        });

        test('every delivered sequence is acknowledged regardless of outcome', () {
            final admissions = <FrameAdmission>[
                submit(1, bytes: idrAnnexb),
                submit(2, generation: 0),
                submit(3),
                submit(4, bytes: List<int>.filled(33 * 1024 * 1024, 0)),
                submit(5),
            ];
            for (final admission in admissions) {
                expect(admission.shouldAck, isTrue, reason: admission.reason ?? '');
            }
        });
    });

    group('dispose', () {
        test('destroys the texture and stops the channel', () {
            controller.prepare(const Size(800, 450));
            controller.dispose();
            expect(channel.destroyed, <int>[7]);
            expect(channel.disposed, isTrue);
            expect(controller.statistics.terminal, isTrue);
            expect(submit(1).accepted, isFalse);
        });
    });
}
