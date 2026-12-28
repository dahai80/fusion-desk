import 'dart:async';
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
    Completer<bool>? decodeGate;
    Completer<int?>? textureGate;
    Completer<DecoderStatus>? startGate;
    final List<VideoFrame> decoded = <VideoFrame>[];
    final List<H264Config> started = <H264Config>[];
    final List<int> destroyed = <int>[];
    bool disposed = false;

    @override
    Future<int?> createTexture() async {
        if (textureGate != null) {
            return textureGate!.future;
        }
        return nextTextureId;
    }

    @override
    Future<DecoderStatus> start(H264Config config) async {
        started.add(config);
        if (startGate != null) {
            return startGate!.future;
        }
        return startStatus;
    }

    @override
    Future<bool> decode(VideoFrame frame) async {
        if (decodeGate != null) return decodeGate!.future;
        if (!decodeResult) {
            return false;
        }
        decoded.add(frame);
        return true;
    }

    @override
    Future<void> destroyTexture(int textureId) async {
        destroyed.add(textureId);
    }

    @override
    Future<void> dispose() async {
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

    Future<FrameAdmission> submit(
        int sequence, {
            List<int> bytes = interAnnexb,
            int generation = 1,
            int offsetMs = 0,
        }) async {
        clockStart = clockStart.add(Duration(milliseconds: offsetMs));
        return controller.submit(
            sequence: sequence,
            captureUs: sequence * 1000,
            annexB: Uint8List.fromList(bytes),
            generation: generation,
        );
    }

    Future<void> prime() async {
        await controller.prepare(const Size(800, 450));
        await controller.start(const H264Config(width: 1920, height: 1080));
    }

    setUp(() async {
        channel = FakeVideoChannel();
        diagnostics.clear();
        keyframeRequests.clear();
        clockStart = DateTime(2026, 12, 21);
        controller = build();
        controller.generation = 1;
        controller.onRequestKeyframe = keyframeRequests.add;
    });

    test('late iOS decode callbacks cannot end a reset video session', () async {
        await prime();
        final gate = channel.decodeGate = Completer<bool>();
        final batch = List.generate(8, (i) => submit(i + 1, bytes: idrAnnexb));
        controller.reset();
        channel.decodeGate = null;
        gate.complete(false);
        final results = await Future.wait(batch);
        expect(results.every((r) => r.reason == 'staleGeneration' && r.shouldAck), isTrue);
        expect(controller.statistics.terminal, isFalse);
        expect(controller.statistics.decodeFailures, 0);
        expect(keyframeRequests, isEmpty);
        expect((await submit(9, bytes: idrAnnexb)).accepted, isTrue);
    });

    group('prepare', () {
        test('returns the texture id from the channel', () async {
            expect(await controller.prepare(const Size(800, 450)), 7);
            expect(controller.statistics.status, DecoderStatus.idle);
        });

        test('dispose during a pending texture creation does not record the texture', () async {
            final gate = Completer<int?>();
            channel.textureGate = gate;
            final preparing = controller.prepare(const Size(800, 450));
            await Future<void>.delayed(Duration.zero);
            await controller.dispose();
            gate.complete(7);
            await preparing;
            expect(controller.statistics.textureId, isNull);
        });

        test('dispose during a pending native start leaves decoder state untouched', () async {
            final gate = Completer<DecoderStatus>();
            channel.startGate = gate;
            final starting = controller.start(const H264Config(width: 1920, height: 1080));
            await Future<void>.delayed(Duration.zero);
            await controller.dispose();
            gate.complete(DecoderStatus.hardware);
            await starting;
            expect(controller.statistics.status, DecoderStatus.idle);
            final admission = await controller.submit(
                sequence: 1,
                captureUs: 1000,
                annexB: Uint8List.fromList(idrAnnexb),
                generation: 1,
            );
            expect(admission.accepted, isFalse);
            expect(admission.reason, 'closed');
        });

        test('a failed texture creation fails visibly', () async {
            channel.nextTextureId = null;
            expect(await controller.prepare(const Size(800, 450)), isNull);
            expect(controller.statistics.status, DecoderStatus.failed);
            expect(diagnostics, isNotEmpty);
        });
    });

    group('start', () {
        test('hardware decoding is accepted', () async {
            await prime();
            expect(controller.statistics.status, DecoderStatus.hardware);
            expect((await submit(1, bytes: idrAnnexb)).accepted, isTrue);
            expect(channel.decoded, hasLength(1));
        });

        test('software decoding is never accepted', () async {
            channel.startStatus = DecoderStatus.software;
            await prime();
            expect(controller.statistics.status, DecoderStatus.failed);
            expect(controller.statistics.terminal, isTrue);
            expect((await submit(1, bytes: idrAnnexb)).accepted, isFalse);
            expect(channel.decoded, isEmpty);
            expect(diagnostics, isNotEmpty);
        });
    });

    group('admission', () {
        setUp(() async {
            await prime();
        });

        test('stale generation frames are dropped but still acknowledged', () async {
            final stale = await submit(1, generation: 0);
            expect(stale.accepted, isFalse);
            expect(stale.shouldAck, isTrue);
            expect(controller.statistics.droppedStale, 1);
            expect(channel.decoded, isEmpty);
        });

        test('duplicate and out-of-order sequences do not corrupt state', () async {
            expect((await submit(10)).accepted, isTrue);
            expect((await submit(5)).accepted, isTrue);
            expect((await submit(10)).accepted, isTrue);
            expect(channel.decoded, hasLength(3));
            expect(controller.statistics.decoded, 3);
        });

        test('keyframe-only restart after reset', () async {
            expect((await submit(1, bytes: idrAnnexb)).accepted, isTrue);
            controller.reset();
            final inter = await submit(2);
            expect(inter.accepted, isFalse);
            expect(controller.statistics.droppedByKeyframeGate, 1);
            expect((await submit(3, bytes: idrAnnexb)).accepted, isTrue);
            expect((await submit(4)).accepted, isTrue);
            expect(channel.decoded, hasLength(3));
        });

        test('resize to a new size restarts on a keyframe', () async {
            expect((await submit(1, bytes: idrAnnexb)).accepted, isTrue);
            await controller.resize(const Size(1280, 720));
            expect((await submit(2)).accepted, isFalse);
            expect((await submit(3, bytes: idrAnnexb)).accepted, isTrue);
            expect(channel.started, hasLength(2));
            expect(channel.started.last.width, 1280);
        });

        test('resize to the same size does not restart', () async {
            expect((await submit(1, bytes: idrAnnexb)).accepted, isTrue);
            await controller.resize(const Size(1920, 1080));
            expect(channel.started, hasLength(1));
            expect((await submit(2)).accepted, isTrue);
        });

        test('restart reuses the texture and requires a keyframe at the same size', () async {
            expect((await submit(1, bytes: idrAnnexb)).accepted, isTrue);
            await controller.restart();
            expect(channel.started, hasLength(2));
            expect(channel.destroyed, isEmpty);
            expect(controller.statistics.textureId, 7);
            expect((await submit(2)).accepted, isFalse);
            expect((await submit(3, bytes: idrAnnexb)).accepted, isTrue);
            expect(channel.decoded, hasLength(2));
        });

        test('an oversize packet closes the controller visibly', () async {
            final admission = await submit(
                1,
                bytes: List<int>.filled(33 * 1024 * 1024, 0),
            );
            expect(admission.accepted, isFalse);
            expect(controller.statistics.terminal, isTrue);
            expect(controller.statistics.closeReason, 'oversizePacket');
            expect(diagnostics, isNotEmpty);
            expect((await submit(2)).accepted, isFalse);
        });
    });

    group('decode failures', () {
        setUp(() async {
            await prime();
        });

        test('failures request keyframes through the throttled gate', () async {
            channel.decodeResult = false;
            expect((await submit(1, bytes: idrAnnexb)).accepted, isTrue);
            expect(keyframeRequests, hasLength(1));
            // Inside the 500 ms gate window: no second request.
            expect((await submit(2, offsetMs: 100)).reason, 'keyframeRequired');
            expect(keyframeRequests, hasLength(1));
            expect((await submit(3, offsetMs: 500)).reason, 'keyframeRequired');
            expect(keyframeRequests, hasLength(2));
            expect(controller.statistics.keyframeRequests, 2);
        });

        test('one failed batch cannot end video or decode dependent frames', () async {
            final gate = channel.decodeGate = Completer<bool>();
            final batch = List.generate(8, (i) => submit(i + 1, bytes: i == 0 ? idrAnnexb : interAnnexb));
            channel.decodeGate = null;
            gate.complete(false);
            final results = await Future.wait(batch);
            expect(results.every((r) => r.shouldAck), isTrue);
            expect(controller.statistics.terminal, isFalse);
            expect(controller.statistics.decodeFailures, 1);
            expect(keyframeRequests, [0]);
            expect((await submit(9)).reason, 'keyframeRequired');
            expect((await submit(10, bytes: idrAnnexb)).accepted, isTrue);
            expect((await submit(11)).accepted, isTrue);
            expect(controller.statistics.decodeFailures, 0);
        });

        test('fresh hardware session can recover after a failed previous decoder', () async {
            channel.decodeResult = false;
            for (var i = 1; i <= 5; i++) {
                await submit(i, bytes: idrAnnexb);
            }
            expect(controller.statistics.terminal, isTrue);
            controller.reset();
            expect(controller.statistics.terminal, isTrue);
            controller.beginSession();
            channel.decodeResult = true;
            await controller.start(const H264Config(width: 1920, height: 1080));
            expect(controller.statistics.status, DecoderStatus.hardware);
            expect((await submit(6, bytes: idrAnnexb)).accepted, isTrue);
            controller.beginSession();
            channel.startStatus = DecoderStatus.software;
            await controller.start(const H264Config(width: 1920, height: 1080));
            expect(controller.statistics.terminal, isTrue);
        });

        test('repeated failures become terminal', () async {
            channel.decodeResult = false;
            for (var i = 1; i <= 5; i++) {
                await submit(i, bytes: idrAnnexb);
            }
            expect(controller.statistics.terminal, isTrue);
            expect(controller.statistics.status, DecoderStatus.failed);
            expect(diagnostics, isNotEmpty);
            final before = keyframeRequests.length;
            expect((await submit(6)).accepted, isFalse);
            expect(keyframeRequests, hasLength(before));
            expect(channel.decoded, isEmpty);
        });
    });

    group('acknowledgement independence', () {
        setUp(() async {
            await prime();
        });

        test('every delivered sequence is acknowledged regardless of outcome', () async {
            final admissions = <FrameAdmission>[
                await submit(1, bytes: idrAnnexb),
                await submit(2, generation: 0),
                await submit(3),
                await submit(4, bytes: List<int>.filled(33 * 1024 * 1024, 0)),
                await submit(5),
            ];
            for (final admission in admissions) {
                expect(admission.shouldAck, isTrue, reason: admission.reason ?? '');
            }
        });
    });

    group('dispose', () {
        test('destroys the texture and stops the channel', () async {
            await controller.prepare(const Size(800, 450));
            await controller.dispose();
            expect(channel.destroyed, <int>[7]);
            expect(channel.disposed, isTrue);
            expect(controller.statistics.terminal, isTrue);
            expect((await submit(1)).accepted, isFalse);
        });
    });
}
