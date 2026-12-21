import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/video/frame_queue.dart';

VideoFrame frame(
    int sequence, {
        bool keyframe = false,
        int size = 10,
    }) {
    return VideoFrame(
        sequence: sequence,
        captureUs: sequence * 1000,
        keyframe: keyframe,
        bytes: Uint8List(size),
    );
}

void main() {
    group('admission', () {
        test('keeps at most two frames and drops the oldest', () {
            final queue = FrameQueue();
            expect(queue.push(frame(1)), isTrue);
            expect(queue.push(frame(2)), isTrue);
            expect(queue.push(frame(3)), isTrue);
            expect(queue.length, 2);
            expect(queue.dropped, 1);
            expect(queue.poll()!.sequence, 3);
            expect(queue.poll()!.sequence, 2);
            expect(queue.poll(), isNull);
        });

        test('evicts the oldest frames to stay under the byte ceiling', () {
            final queue = FrameQueue(
                capacity: 4,
                maxBytes: 64,
                maxPacketBytes: 100,
            );
            expect(queue.push(frame(1, size: 30)), isTrue);
            expect(queue.push(frame(2, size: 30)), isTrue);
            expect(queue.push(frame(3, size: 30)), isTrue);
            expect(queue.bytes, 60);
            expect(queue.length, 2);
            expect(queue.dropped, 1);
        });
    });

    group('limits', () {
        test('a packet over the 32 MiB protocol ceiling closes the queue', () {
            final queue = FrameQueue();
            final oversize = VideoFrame(
                sequence: 1,
                captureUs: 0,
                keyframe: true,
                bytes: Uint8List(32 * 1024 * 1024 + 1),
            );
            expect(queue.push(oversize), isFalse);
            expect(queue.isClosed, isTrue);
            expect(queue.closeReason, 'oversizePacket');
            expect(queue.push(frame(2)), isFalse);
            expect(queue.poll(), isNull);
        });

        test('accounting overflow closes the queue visibly', () {
            final queue = FrameQueue(maxBytes: 8, maxPacketBytes: 100);
            expect(queue.push(frame(1, size: 10)), isFalse);
            expect(queue.isClosed, isTrue);
            expect(queue.closeReason, 'overflow');
        });

        test('a closed queue rejects everything until reset', () {
            final queue = FrameQueue(maxPacketBytes: 8);
            queue.push(frame(1, size: 9));
            expect(queue.isClosed, isTrue);
            queue.reset(expectKeyframe: true);
            expect(queue.isClosed, isFalse);
            expect(queue.closeReason, isNull);
            expect(queue.dropped, 0);
            // Keyframe-only mode is active right after reset.
            expect(queue.push(frame(2, size: 8)), isFalse);
            expect(queue.push(frame(3, keyframe: true, size: 8)), isTrue);
        });
    });

    group('keyframe gating', () {
        test('non-keyframes are dropped until the first keyframe', () {
            final queue = FrameQueue()..reset(expectKeyframe: true);
            expect(queue.push(frame(1)), isFalse);
            expect(queue.dropped, 1);
            expect(queue.push(frame(2, keyframe: true)), isTrue);
            expect(queue.push(frame(3)), isTrue);
            expect(queue.length, 2);
        });

        test('reset clears gating so inter frames flow again', () {
            final queue = FrameQueue()..reset(expectKeyframe: true);
            queue.push(frame(1, keyframe: true));
            queue.reset();
            expect(queue.push(frame(2)), isTrue);
        });
    });
}
