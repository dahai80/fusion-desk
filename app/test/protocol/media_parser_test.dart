import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/protocol/media_parser.dart';

void main() {
  final fixture = jsonDecode(
    File('test/fixtures/native-console-protocol.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  Uint8List packet(String hex) {
    return Uint8List.fromList([
      for (var offset = 0; offset < hex.length; offset += 2)
        int.parse(hex.substring(offset, offset + 2), radix: 16),
    ]);
  }

  Uint8List consolePacket(String hex, [int channel = 7]) {
    final media = packet(hex);
    final bytes = Uint8List(4 + media.length);
    bytes.buffer.asByteData().setUint32(0, channel, Endian.little);
    bytes.setAll(4, media);
    return bytes;
  }

  test('parses pinned H264 packets without reading extension as payload', () {
    final expected = [
      (0xffffffff, 1920, 1080, 1000000, 'deadbeef'),
      (0xfffffffe, 1920, 1080, 1000001, 'deadbeef'),
    ];
    for (var index = 0; index < fixture['videoPackets'].length; index++) {
      final data = fixture['videoPackets'][index] as Map<String, dynamic>;
      final bytes = consolePacket(data['hex'] as String);
      final video = parseVideo(bytes.sublist(4));
      final media = parseConsoleBinary(bytes) as VideoMediaPacket;
      expect(media.sequence, expected[index].$1);
      expect(media.stream, data['stream']);
      expect(video!.codec, VideoCodec.h264);
      expect(video.kind, 1);
      expect(video.flags, 0);
      expect(video.sequence, expected[index].$1);
      expect(video.width, expected[index].$2);
      expect(video.height, expected[index].$3);
      expect(video.stream, 0);
      expect(video.captureTimestampMicros, expected[index].$4);
      expect(video.headerBytes, data['headerBytes']);
      expect(video.payload, packet(expected[index].$5));
    }
  });

  test('unknown codecs stay unknown and receive structural ACK', () {
    final data = fixture['unknownCodec'] as Map<String, dynamic>;
    final bytes = consolePacket(data['hex'] as String);
    expect(parseVideo(bytes.sublist(4)), isNull);
    expect(parseConsoleBinary(bytes), isA<VideoMediaPacket>());
    expect((parseConsoleBinary(bytes) as VideoMediaPacket).acknowledge, isTrue);
  });

  test('short and invalid declared headers never escape packet bounds', () {
    for (final item in fixture['malformedHeaderLengths']) {
      final bytes = packet(item['hex'] as String);
      expect(parseConsoleBinary(bytes), isNull, reason: item['description']);
      expect(parseVideo(bytes), isNull, reason: item['description']);
    }
    final oversized = packet(fixture['videoPackets'][0]['hex'] as String);
    oversized[3] = 255;
    expect(parseVideo(oversized), isNull);
  });

  test('preserves channel prefix in console packet model', () {
    final data = fixture['preSidVideo'] as Map<String, dynamic>;
    final bytes = consolePacket(data['hex'] as String);
    final media = parseConsoleBinary(bytes) as VideoMediaPacket;
    expect(media.sequence, 42);
    expect(media.channel, 7);
    expect(media.stream, 0);
  });
}
