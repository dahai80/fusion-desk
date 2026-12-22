import 'dart:typed_data';

/// One decoded-input video frame handed to the native decoder.
final class VideoFrame {
    VideoFrame({
        required this.sequence,
        required this.captureUs,
        required this.keyframe,
        required this.bytes,
        this.stream = 0,
    });

    final int sequence;
    final int captureUs;
    final bool keyframe;
    final int stream;
    final Uint8List bytes;

    int get byteLength => bytes.length;
}

/// Bounded latest-frame admission queue in front of the native decoder.
///
/// At most [capacity] frames and [maxBytes] bytes are retained; a new frame
/// replaces older queued frames atomically. A single packet over the
/// protocol's 32 MiB video ceiling, or corrupted byte accounting, closes the
/// queue visibly: every later admission is rejected until [reset].
final class FrameQueue {
    FrameQueue({
        this.capacity = 2,
        this.maxBytes = 64 * 1024 * 1024,
        this.maxPacketBytes = 32 * 1024 * 1024,
    });

    static const int protocolPacketCeiling = 32 * 1024 * 1024;
    static const int defaultByteCeiling = 64 * 1024 * 1024;

    final int capacity;
    final int maxBytes;
    final int maxPacketBytes;

    final List<VideoFrame> _frames = <VideoFrame>[];
    int _bytes = 0;
    int _dropped = 0;
    bool _closed = false;
    String? _closeReason;
    bool _expectKeyframe = false;

    bool get isClosed => _closed;
    String? get closeReason => _closeReason;
    int get length => _frames.length;
    int get bytes => _bytes;
    int get dropped => _dropped;
    bool get expectKeyframe => _expectKeyframe;

    bool push(VideoFrame frame) {
        if (_closed) {
            return false;
        }
        if (frame.byteLength > maxPacketBytes) {
            close('oversizePacket');
            return false;
        }
        if (_expectKeyframe && !frame.keyframe) {
            _dropped++;
            return false;
        }
        var total = _bytes + frame.byteLength;
        if (total > maxBytes || _frames.length >= capacity) {
            while (_frames.isNotEmpty && (total > maxBytes || _frames.length >= capacity)) {
                final evicted = _frames.removeAt(0);
                total -= evicted.byteLength;
                _bytes -= evicted.byteLength;
                _dropped++;
            }
            if (total > maxBytes) {
                // The new frame alone exceeds the ceiling: accounting is
                // corrupt or misconfigured. Close instead of guessing.
                close('overflow');
                return false;
            }
        }
        _bytes = total;
        _frames.add(frame);
        // The first admitted keyframe ends the keyframe-only restart window.
        if (frame.keyframe) {
            _expectKeyframe = false;
        }
        return true;
    }

    /// Removes and returns the newest queued frame; older frames stay queued
    /// for later polls.
    VideoFrame? poll() {
        if (_frames.isEmpty) {
            return null;
        }
        final newest = _frames.removeLast();
        _bytes -= newest.byteLength;
        return newest;
    }

    void reset({bool expectKeyframe = false}) {
        _frames.clear();
        _bytes = 0;
        _dropped = 0;
        _closed = false;
        _closeReason = null;
        _expectKeyframe = expectKeyframe;
    }

    void close(String reason) {
        _closed = true;
        _closeReason = reason;
        _frames.clear();
        _bytes = 0;
    }
}
