import 'package:flutter/services.dart';

import '../video/frame_queue.dart';
import '../video/native_video_controller.dart';
import '../video/video_statistics.dart';
import 'video_channel.dart';

/// VideoChannel over the platform `fusion.desk/video` channel: one Surface-
/// backed texture plus a hardware H.264 decoder living on the platform side.
/// A platform decode error reports false (the controller's failure path)
/// instead of throwing, so one bad frame never tears down the stream.
final class MethodVideoChannel implements VideoChannel {
    MethodVideoChannel([MethodChannel? channel])
        : _channel = channel ?? const MethodChannel('fusion.desk/video');

    final MethodChannel _channel;

    @override
    Future<int?> createTexture() async {
        return _channel.invokeMethod<int>('createTexture');
    }

    @override
    Future<DecoderStatus> start(H264Config config) async {
        final report = await _channel
            .invokeMethod<Map<Object?, Object?>>('start', <String, int>{
          'width': config.width,
          'height': config.height,
        });
        if (report == null) {
            return DecoderStatus.failed;
        }
        return report['hardware'] == true ? DecoderStatus.hardware : DecoderStatus.software;
    }

    @override
    Future<bool> decode(VideoFrame frame) async {
        try {
            return await _channel.invokeMethod<bool>('decode', <String, Object?>{
                'bytes': frame.bytes,
                'keyframe': frame.keyframe,
            }) ??
                false;
        } on PlatformException {
            return false;
        }
    }

    @override
    Future<void> destroyTexture(int textureId) async {
        await _channel.invokeMethod<void>('destroyTexture', <String, int>{'textureId': textureId});
    }

    @override
    Future<void> dispose() async {
        await _channel.invokeMethod<void>('dispose');
    }
}
