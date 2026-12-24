import 'dart:typed_data';

final class ConnectOptions {
  const ConnectOptions({
    required this.id,
    required this.code,
    required this.channel,
    required this.clipboard,
    this.resume,
    this.hostKey,
    this.pairing,
    this.settings,
  });

  final int id;
  final String code;
  final int channel;
  final bool clipboard;
  final List<int>? resume;
  final String? hostKey;
  final String? pairing;
  final Map<String, Object>? settings;

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'cmd': 'connect',
      'code': code,
      'ch': channel,
      'clipboard': clipboard,
      if (resume != null) 'resume': resume,
      if (hostKey != null) 'hostKey': hostKey,
      if (pairing != null) 'pairing': pairing,
      'audio': false,
      // The vendored QualitySettings schema has no serde defaults: every
      // field below is mandatory or the relay rejects the whole command.
      'settings': settings ?? const {
        'fps': 60,
        'bitrateKbps': 8000,
        'maxShort': 1080,
        'adaptive': true,
        'codec': 'h264',
      },
    };
  }
}

sealed class MediaPacket {
  const MediaPacket({required this.channel});

  final int channel;
}

final class VideoMediaPacket extends MediaPacket {
  const VideoMediaPacket({
    required super.channel,
    required this.sequence,
    required this.stream,
    this.header,
    this.acknowledge = true,
  });

  final int sequence;
  final int stream;
  final VideoHeader? header;
  final bool acknowledge;
}

final class CursorMediaPacket extends MediaPacket {
  const CursorMediaPacket({required super.channel, required this.bytes});

  final Uint8List bytes;
}

final class AudioMediaPacket extends MediaPacket {
  const AudioMediaPacket({required super.channel, required this.bytes});

  final Uint8List bytes;
}

enum VideoCodec { h264, h265, av1 }

final class VideoHeader {
  const VideoHeader({
    required this.kind,
    required this.flags,
    required this.codec,
    required this.sequence,
    required this.width,
    required this.height,
    required this.stream,
    required this.captureTimestampMicros,
    required this.headerBytes,
    required this.payload,
  });

  final int kind;
  final int flags;
  final VideoCodec codec;
  final int sequence;
  final int width;
  final int height;
  final int stream;
  final int captureTimestampMicros;
  final int headerBytes;
  final Uint8List payload;

  bool get isKeyframe => flags & 1 != 0;
}
