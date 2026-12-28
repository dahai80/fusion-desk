import 'dart:typed_data';
import 'dart:ui';

import '../platform/video_channel.dart';
import '../protocol/keyframe_gate.dart';
import '../protocol/models.dart';
import 'frame_queue.dart';
import 'video_statistics.dart';

/// Decoder configuration for one resolution/format generation.
final class H264Config {
    const H264Config({
        required this.width,
        required this.height,
        this.codec = VideoCodec.h264,
    });

    final int width;
    final int height;
    final VideoCodec codec;
}

/// Outcome of handing one frame to the controller. [shouldAck] is true for
/// every delivered sequence no matter what happened to the frame: the
/// transport acknowledges receipt independently of admission, decoding, and
/// painting.
final class FrameAdmission {
    const FrameAdmission({
        required this.accepted,
        required this.shouldAck,
        this.reason,
    });

    final bool accepted;
    final bool shouldAck;
    final String? reason;
}

/// Shared video contract in front of the native decoder: bounded admission,
/// stale-generation drops, keyframe-only restarts, throttled keyframe
/// requests, and software-fallback rejection. All diagnostics are sanitized
/// counters and reasons; frame content never reaches logs.
final class NativeVideoController {
    NativeVideoController({
        required VideoChannel channel,
        KeyframeGate? gate,
        DateTime Function()? now,
        void Function(String message)? onDiagnostic,
    }) : _gate = gate ?? KeyframeGate(),
         _now = now ?? DateTime.now {
        _channel = channel;
        _onDiagnostic = onDiagnostic;
        _queue.reset();
    }

    static const int terminalFailureThreshold = 5;

    // Body assignment keeps the public parameter names off the private fields.
    late final VideoChannel _channel;
    final KeyframeGate _gate;
    final DateTime Function() _now;
    late final void Function(String message)? _onDiagnostic;
    final FrameQueue _queue = FrameQueue();

    final VideoStatistics _stats = VideoStatistics();
    H264Config? _config;
    void Function(int stream)? onRequestKeyframe;
    bool _disposed = false;
    int _decoderEpoch = 0;

    /// Session generation the controller currently accepts. Frames from any
    /// older generation are dropped as stale but still acknowledged.
    int get generation => _stats.generation;
    set generation(int value) {
        _stats.generation = value;
    }

    VideoStatistics get statistics {
        _stats
          ..queuedFrames = _queue.length
          ..queuedBytes = _queue.bytes
          ..droppedByQueue = _queue.dropped
          ..closeReason = _queue.closeReason;
        return _stats.copy();
    }

    /// Creates the native render texture for the current view.
    Future<int?> prepare(Size size) async {
        if (_disposed) {
            return null;
        }
        final textureId = await _channel.createTexture();
        if (_disposed) {
            return null;
        }
        if (textureId == null) {
            _stats.status = DecoderStatus.failed;
            _diag('video texture creation failed');
            return null;
        }
        _stats.textureId = textureId;
        return textureId;
    }

    /// Configures the decoder. Software decoding is never accepted for a
    /// supported release: the controller goes terminal instead.
    Future<void> start(H264Config config) async {
        await _applyStart(config, expectKeyframe: false);
    }

    Future<void> _applyStart(H264Config config, {required bool expectKeyframe}) async {
        if (_disposed || _stats.terminal) {
            return;
        }
        final epoch = ++_decoderEpoch;
        final status = await _channel.start(config);
        if (_disposed || epoch != _decoderEpoch) {
            return;
        }
        if (status == DecoderStatus.software) {
            _stats.status = DecoderStatus.failed;
            _stats.terminal = true;
            _queue.close('softwareDecoderRejected');
            _diag('software decoder rejected; hardware required');
            return;
        }
        _config = config;
        _stats.status = status;
        // Initial start accepts the stream as it comes; a restart (resize)
        // waits for a keyframe before inter frames flow again.
        _queue.reset(expectKeyframe: expectKeyframe);
    }

    /// A new connection may retry hardware initialization. This never
    /// enables a software fallback, and reset() alone stays terminal.
    void beginSession() {
        if (_disposed) return;
        reset();
        _config = null;
        _stats.terminal = false;
        _stats.status = DecoderStatus.idle;
    }

    /// Restarts decoding: the next frame must be a keyframe.
    void reset() {
        if (_disposed) {
            return;
        }
        _decoderEpoch++;
        _queue.reset(expectKeyframe: true);
        _gate.reset();
        _stats.decodeFailures = 0;
    }

    /// Applies a resolution change. A different size restarts the decoder.
    Future<void> resize(Size size, {VideoCodec codec = VideoCodec.h264}) async {
        if (_disposed || _stats.terminal) {
            return;
        }
        final config = H264Config(
            width: size.width.round(),
            height: size.height.round(),
            codec: codec,
        );
        if (_config != null &&
            config.width == _config!.width &&
            config.height == _config!.height &&
            config.codec == _config!.codec) {
            return;
        }
        await _applyStart(config, expectKeyframe: true);
    }

    // Some native decoders reject every input once a codec session fails.
    // Reopen only at a recovery keyframe, retaining the failure counter until
    // a frame succeeds. A regular display restart also resets that counter.
    Future<void> recoverIfNeeded(H264Config config) async {
        if (_stats.decodeFailures == 0 || !_queue.expectKeyframe) return;
        await _applyStart(config, expectKeyframe: true);
    }

    Future<void> restart({VideoCodec? codec}) async {
        final config = _config;
        if (_disposed || _stats.terminal || config == null) {
            return;
        }
        final next = codec == null || codec == config.codec
            ? config
            : H264Config(width: config.width, height: config.height, codec: codec);
        reset();
        await _applyStart(next, expectKeyframe: true);
    }

    Future<FrameAdmission> submit({
        required int sequence,
        required int captureUs,
        required Uint8List annexB,
        bool? keyframeHint,
        required int generation,
        int stream = 0,
    }) async {
        if (_disposed || _stats.terminal || _queue.isClosed) {
            return const FrameAdmission(
                accepted: false,
                shouldAck: true,
                reason: 'closed',
            );
        }
        _stats.submitted++;
        if (generation != _stats.generation) {
            _stats.droppedStale++;
            return const FrameAdmission(
                accepted: false,
                shouldAck: true,
                reason: 'staleGeneration',
            );
        }
        // Console packets carry the encoder's key flag. Only scan raw Annex B
        // for callers that have no transport metadata.
        final keyframe = keyframeHint ??
            annexBHasKeyframe(annexB, codec: _config?.codec ?? VideoCodec.h264);
        if (_queue.expectKeyframe && !keyframe) {
            _stats.droppedByKeyframeGate++;
            if (_stats.decodeFailures > 0) _requestRecovery(stream);
            return const FrameAdmission(
                accepted: false,
                shouldAck: true,
                reason: 'keyframeRequired',
            );
        }
        final frame = VideoFrame(
            sequence: sequence,
            captureUs: captureUs,
            keyframe: keyframe,
            bytes: annexB,
            stream: stream,
        );
        if (!_queue.push(frame)) {
            if (_queue.closeReason == 'oversizePacket') {
                _stats.terminal = true;
                _stats.status = DecoderStatus.failed;
                _diag('video packet over 32 MiB ceiling; video path closed');
            }
            return FrameAdmission(
                accepted: false,
                shouldAck: true,
                reason: _queue.closeReason ?? 'dropped',
            );
        }
        _stats.admitted++;
        // Ownership transfers to the decoder here. Retaining completed
        // frames would double-count them as queued, then evicted.
        final epoch = _decoderEpoch;
        final decoded = await _channel.decode(_queue.poll()!);
        // Several iOS submissions may still complete after a display switch.
        // Their failures must not shut down the new decoder or request IDRs.
        if (_disposed || epoch != _decoderEpoch || generation != _stats.generation) {
            _stats.droppedStale++;
            return const FrameAdmission(accepted: false, shouldAck: true, reason: 'staleGeneration');
        }
        if (decoded) {
            _stats.decoded++;
            _stats.decodeFailures = 0;
            return const FrameAdmission(accepted: true, shouldAck: true);
        }
        // A single broken reference can fail every outstanding iOS call.
        // Only count the first failure in this chain. The next independent
        // frame may recover, while repeated failed keyframes remain terminal.
        _decoderEpoch++;
        _queue.reset(expectKeyframe: true);
        _stats.decodeFailures++;
        if (_stats.decodeFailures >= terminalFailureThreshold) {
            _stats.terminal = true;
            _stats.status = DecoderStatus.failed;
            _queue.close('decodeFailed');
            _diag('video decoding failed repeatedly; video path closed');
            return const FrameAdmission(
                accepted: false,
                shouldAck: true,
                reason: 'decodeFailed',
            );
        }
        _requestRecovery(stream);
        // The frame was admitted and handed to the decoder; only the decode
        // failed. Admission stays true so the ack path is unaffected.
        return const FrameAdmission(
            accepted: true,
            shouldAck: true,
            reason: 'decodeFailed',
        );
    }

    void _requestRecovery(int stream) {
        if (_gate.allow(stream, _now())) {
            _stats.keyframeRequests++;
            onRequestKeyframe?.call(stream);
        }
    }

    Future<void> dispose() async {
        if (_disposed) {
            return;
        }
        _disposed = true;
        final textureId = _stats.textureId;
        if (textureId != null) {
            await _channel.destroyTexture(textureId);
        }
        await _channel.dispose();
        _queue.close('disposed');
        _stats.terminal = true;
    }

    void _diag(String message) {
        _onDiagnostic?.call(message);
    }
}

/// Scans an Annex B byte stream for an intra random access point. For H.264
/// that is the IDR slice (NAL type 5); for H.265 the VCL NAL header is two
/// bytes and IDR/CRA live in types 16-21.
bool annexBHasKeyframe(Uint8List bytes, {VideoCodec codec = VideoCodec.h264}) {
    for (var i = 0; i + 3 < bytes.length; i++) {
        if (bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 1) {
            if (codec == VideoCodec.h265) {
                final type = (bytes[i + 3] >> 1) & 0x3f;
                if (type >= 16 && type <= 21) {
                    return true;
                }
            } else if ((bytes[i + 3] & 0x1f) == 5) {
                return true;
            }
        }
    }
    return false;
}
