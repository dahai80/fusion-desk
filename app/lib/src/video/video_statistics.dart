/// Native decoder capability as reported by the platform channel.
enum DecoderStatus {
    /// No decoder has been started yet.
    idle,

    /// Decoding runs on the platform hardware codec.
    hardware,

    /// Decoding falls back to software.
    software,

    /// The decoder failed and the controller will not recover on its own.
    failed,
}

/// Sanitized counters for the video path. Statistics never carry frame
/// bytes, timestamps of content, or anything user-identifying.
final class VideoStatistics {
    VideoStatistics({
        this.status = DecoderStatus.idle,
        this.generation = 0,
        this.submitted = 0,
        this.admitted = 0,
        this.decoded = 0,
        this.droppedStale = 0,
        this.droppedByKeyframeGate = 0,
        this.decodeFailures = 0,
        this.keyframeRequests = 0,
        this.queuedFrames = 0,
        this.queuedBytes = 0,
        this.droppedByQueue = 0,
        this.terminal = false,
        this.textureId,
        this.closeReason,
    });

    DecoderStatus status;
    int generation;
    int submitted;
    int admitted;
    int decoded;
    int droppedStale;
    int droppedByKeyframeGate;
    int decodeFailures;
    int keyframeRequests;
    int queuedFrames;
    int queuedBytes;
    int droppedByQueue;
    bool terminal;
    int? textureId;
    String? closeReason;

    VideoStatistics copy() {
        return VideoStatistics(
            status: status,
            generation: generation,
            submitted: submitted,
            admitted: admitted,
            decoded: decoded,
            droppedStale: droppedStale,
            droppedByKeyframeGate: droppedByKeyframeGate,
            decodeFailures: decodeFailures,
            keyframeRequests: keyframeRequests,
            queuedFrames: queuedFrames,
            queuedBytes: queuedBytes,
            droppedByQueue: droppedByQueue,
            terminal: terminal,
            textureId: textureId,
            closeReason: closeReason,
        );
    }
}
