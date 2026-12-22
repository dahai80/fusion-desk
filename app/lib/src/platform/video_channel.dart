import '../video/native_video_controller.dart';
import '../video/frame_queue.dart';
import '../video/video_statistics.dart';

/// Platform-side video bridge. The native embedder implements this contract;
/// the shared Dart code only ever talks to the interface, so tests can drive
/// the whole video path with a fake channel. Every call crosses a platform
/// method channel and is therefore async.
abstract interface class VideoChannel {
    /// Creates the native render texture, or null when creation fails.
    Future<int?> createTexture();

    /// Configures the decoder. Software fallback is reported, never chosen
    /// silently; the controller rejects it for supported releases.
    Future<DecoderStatus> start(H264Config config);

    /// Submits one frame to the decoder. False signals a decode failure.
    Future<bool> decode(VideoFrame frame);

    /// Releases the render texture.
    Future<void> destroyTexture(int textureId);

    /// Releases every native resource held by the channel.
    Future<void> dispose();
}
