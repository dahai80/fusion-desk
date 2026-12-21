import 'dart:typed_data';

import 'models.dart';

export 'models.dart';

const int minimumMediaHeaderBytes = 24;
const int videoMediaKind = 1;
const int cursorMediaKind = 2;
const int audioMediaKind = 3;

MediaPacket? parseConsoleBinary(Uint8List bytes) {
  if (bytes.length < 4 + minimumMediaHeaderBytes) {
    return null;
  }
  final data = ByteData.sublistView(bytes);
  final channel = data.getUint32(0, Endian.little);
  final media = Uint8List.sublistView(bytes, 4);
  final headerBytes = _headerBytes(media);
  if (headerBytes == null) {
    return null;
  }
  switch (media[0]) {
    case videoMediaKind:
      final sequence = data.getUint32(8, Endian.little);
      final stream = media[12];
      return VideoMediaPacket(
        channel: channel,
        sequence: sequence,
        stream: stream,
        header: parseVideo(media),
      );
    case cursorMediaKind:
      return CursorMediaPacket(channel: channel, bytes: media);
    case audioMediaKind:
      return AudioMediaPacket(channel: channel, bytes: media);
    default:
      return null;
  }
}

VideoHeader? parseVideo(Uint8List packet) {
  final headerBytes = _headerBytes(packet);
  if (headerBytes == null || packet[0] != videoMediaKind) {
    return null;
  }
  final codec = switch (packet[2]) {
    0 => VideoCodec.h264,
    1 => VideoCodec.h265,
    2 => VideoCodec.av1,
    _ => null,
  };
  if (codec == null) {
    return null;
  }
  final data = ByteData.sublistView(packet);
  return VideoHeader(
    kind: packet[0],
    flags: packet[1],
    codec: codec,
    sequence: data.getUint32(4, Endian.little),
    width: data.getUint16(8, Endian.little),
    height: data.getUint16(10, Endian.little),
    stream: packet[12],
    captureTimestampMicros: data.getUint64(16, Endian.little),
    headerBytes: headerBytes,
    payload: Uint8List.sublistView(packet, headerBytes),
  );
}

int? _headerBytes(Uint8List packet) {
  if (packet.length < minimumMediaHeaderBytes) {
    return null;
  }
  final headerBytes = packet[3];
  if (headerBytes < minimumMediaHeaderBytes || headerBytes > packet.length) {
    return null;
  }
  return headerBytes;
}
