import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/protocol/models.dart';
import 'package:fusion_desk/src/video/native_video_controller.dart';

void main() {
    group('annexBHasKeyframe', () {
        test('detects an H.264 IDR slice', () {
            final bytes = Uint8List.fromList(<int>[0, 0, 0, 1, 0x65, 1, 2, 3]);
            expect(annexBHasKeyframe(bytes), isTrue);
        });

        test('rejects H.264 non-IDR slices and SPS', () {
            final slice = Uint8List.fromList(<int>[0, 0, 1, 0x41, 9]);
            final sps = Uint8List.fromList(<int>[0, 0, 1, 0x67, 9]);
            expect(annexBHasKeyframe(slice), isFalse);
            expect(annexBHasKeyframe(sps), isFalse);
        });

        test('detects an H.265 IDR (type 19) with two-byte header', () {
            final bytes = Uint8List.fromList(<int>[0, 0, 0, 1, 0x26, 0x01, 5, 6]);
            expect(annexBHasKeyframe(bytes, codec: VideoCodec.h265), isTrue);
        });

        test('detects an H.265 IDR (type 20) and CRA (type 21)', () {
            final idrNlp = Uint8List.fromList(<int>[0, 0, 1, 0x28, 0x01, 1]);
            final cra = Uint8List.fromList(<int>[0, 0, 1, 0x2A, 0x01, 1]);
            expect(annexBHasKeyframe(idrNlp, codec: VideoCodec.h265), isTrue);
            expect(annexBHasKeyframe(cra, codec: VideoCodec.h265), isTrue);
        });

        test('rejects H.265 trailers and parameter sets', () {
            final vps = Uint8List.fromList(<int>[0, 0, 1, 0x40, 0x01, 1]);
            final trailing = Uint8List.fromList(<int>[0, 0, 1, 0x4C, 0x01, 1]);
            expect(annexBHasKeyframe(vps, codec: VideoCodec.h265), isFalse);
            expect(annexBHasKeyframe(trailing, codec: VideoCodec.h265), isFalse);
        });

        test('H.265 keyframe is not detected through the H.264 rule', () {
            final bytes = Uint8List.fromList(<int>[0, 0, 0, 1, 0x26, 0x01, 1]);
            expect(annexBHasKeyframe(bytes), isFalse);
        });
    });
}
