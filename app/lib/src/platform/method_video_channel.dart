import 'dart:async';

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
    MethodVideoChannel({MethodChannel? channel, this.onFormatChange, this.pictureTicket,
        this.pollRenderedFrames = false})
        : _channel = channel ?? const MethodChannel('fusion.desk/video');

    final MethodChannel _channel;
    final int Function()? pictureTicket;

    // Android and HarmonyOS render to native surfaces asynchronously.
    // Poll only during startup, and only on the decoder for this view.
    final bool pollRenderedFrames;
    Timer? _poll;
    int _decoder = 0;
    int? _watching;
    void Function(int)? _onPicture;

    void _stopPolling() {
        _decoder++;
        _poll?.cancel();
        _poll = null;
        _watching = null;
    }

    void _waitForOutput(int ticket, int decoder) {
        if (!pollRenderedFrames || ticket <= 0 || _watching == ticket ||
            decoder != _decoder || _onPicture == null || pictureTicket?.call() != ticket) {
            return;
        }
        _watching = ticket;
        var remaining = 60;
        bool current() => decoder == _decoder && pictureTicket?.call() == ticket;
        Future<void> check() async {
            if (!current()) return;
            try {
                final count = await _channel.invokeMethod<int>('renderedFrames');
                if (!current()) return;
                if (count != null && count > 0) {
                    _onPicture?.call(ticket);
                    return;
                }
            } on PlatformException {
                // A surface can be temporarily unavailable after resume.
            } on MissingPluginException {
                return;
            }
            if (!current()) return;
            if (--remaining > 0) {
                _poll = Timer(const Duration(milliseconds: 100), check);
            } else {
                // Retry only when the decoder accepts more frames.
                _watching = null;
            }
        }
        _poll = Timer(const Duration(milliseconds: 40), check);
    }

    void listenForPictures(void Function(int)? onPicture) {
        _stopPolling();
        _onPicture = onPicture;
        if (onPicture == null || pollRenderedFrames) {
            _channel.setMethodCallHandler(null);
            return;
        }
        _channel.setMethodCallHandler((call) async {
            final ticket = call.arguments;
            if (call.method == 'picturePresented' && ticket is int && ticket > 0) {
                onPicture(ticket);
            }
        });
    }

    /// Invoked when the decoder reports an output format change; the size is
    /// the new remote video resolution.
    void Function(Size size)? onFormatChange;

    @override
    Future<int?> createTexture() async {
        return _channel.invokeMethod<int>('createTexture');
    }

    @override
    Future<DecoderStatus> start(H264Config config) async {
        _stopPolling();
        final report = await _channel
            .invokeMethod<Map<Object?, Object?>>('start', <String, Object?>{
          'width': config.width,
          'height': config.height,
          'codec': config.codec.name,
        });
        if (report == null) {
            return DecoderStatus.failed;
        }
        return report['hardware'] == true ? DecoderStatus.hardware : DecoderStatus.software;
    }

    @override
    Future<bool> decode(VideoFrame frame) async {
        try {
            final ticket = pictureTicket?.call() ?? 0;
            final decoder = _decoder;
            final report = await _channel.invokeMethod<Object?>('decode', <String, Object?>{
                'bytes': frame.bytes,
                'keyframe': frame.keyframe,
                if (pictureTicket != null && !pollRenderedFrames) 'pictureTicket': ticket,
            });
            if (decoder != _decoder) return false;
            if (report == true || (report is Map && report['accepted'] == true)) {
                _waitForOutput(ticket, decoder);
            }
            if (report is Map) {
                final width = report['width'];
                final height = report['height'];
                if (width is int && height is int) {
                    onFormatChange?.call(Size(width.toDouble(), height.toDouble()));
                }
                return report['accepted'] == true;
            }
            return report == true;
        } on PlatformException {
            return false;
        }
    }

    @override
    Future<void> destroyTexture(int textureId) async {
        _stopPolling();
        await _channel.invokeMethod<void>('destroyTexture', <String, int>{'textureId': textureId});
    }

    @override
    Future<void> dispose() async {
        listenForPictures(null);
        await _channel.invokeMethod<void>('dispose');
    }
}
