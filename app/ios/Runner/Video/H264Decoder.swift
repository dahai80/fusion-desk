import Foundation
import VideoToolbox
import CoreMedia
import os

/// Real-time H.264 decoder built on VideoToolbox. Consumes access units from
/// AnnexBParser, converts them to length-prefixed CMSampleBuffers, and emits
/// retained CVPixelBuffers through `onFrame`. Hardware decoding failure is
/// terminal and actionable; there is no software fallback.
final class H264Decoder {
    struct Config {
        let width: Int
        let height: Int
    }

    private static let logger = Logger(subsystem: "com.fusion.desk", category: "video")

    private var session: VTDecompressionSession?
    private var format: CMFormatDescription?
    private var currentSps: Data?
    private var pixelBufferAttributes: [CFString: Any]?
    private(set) var isTerminalFailure = false
    var onFrame: ((CVPixelBuffer, Int) -> Void)?

    /// Wraps one NAL body in a four-byte big-endian length prefix.
    static func lengthPrefixedSample(from payload: Data) -> Data {
        var sample = Data(capacity: payload.count + 4)
        let length = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: length) { sample.append(contentsOf: $0) }
        sample.append(payload)
        return sample
    }

    /// Builds an H.264 CMFormatDescription from SPS and PPS bodies
    /// (including their NAL header bytes).
    static func makeFormatDescription(sps: Data, pps: Data) throws -> CMFormatDescription {
        guard !sps.isEmpty, !pps.isEmpty else {
            throw DecoderError.invalidConfiguration
        }
        var format: CMFormatDescription?
        let status = sps.withUnsafeBytes { spsBytes in
            pps.withUnsafeBytes { ppsBytes in
                let pointers: [UnsafePointer<UInt8>] = [
                    spsBytes.baseAddress!.assumingMemoryBound(to: UInt8.self),
                    ppsBytes.baseAddress!.assumingMemoryBound(to: UInt8.self),
                ]
                let sizes = [sps.count, pps.count]
                return pointers.withUnsafeBufferPointer { pointerBuffer in
                    sizes.withUnsafeBufferPointer { sizeBuffer in
                        CMVideoFormatDescriptionCreateFromH264ParameterSets(
                            allocator: kCFAllocatorDefault,
                            parameterSetCount: 2,
                            parameterSetPointers: pointerBuffer.baseAddress!,
                            parameterSetSizes: sizeBuffer.baseAddress!,
                            nalUnitHeaderLength: 4,
                            formatDescriptionOut: &format,
                        )
                    }
                }
            }
        }
        guard status == noErr, let created = format else {
            logger.error("CMVideoFormatDescriptionCreateFromH264ParameterSets failed: \(status)")
            throw DecoderError.formatCreationFailed
        }
        return created
    }

    /// Prepares decode state. The decompression session itself is created
    /// lazily once the first SPS/PPS pair arrives with the stream.
    func start(config: Config) {
        reset()
        pixelBufferAttributes = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey: config.width,
            kCVPixelBufferHeightKey: config.height,
            kCVPixelBufferOpenGLCompatibilityKey: true,
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        Self.logger.info("decoder configured \(config.width)x\(config.height)")
    }

    /// Decodes one access unit. A changed SPS rebuilds the format
    /// description and session; a session-creation failure is terminal.
    func submit(_ unit: AccessUnit, ticket: Int = 0) {
        guard !isTerminalFailure else { return }
        var sps: Data?
        var pps: Data?
        for nal in unit.nals {
            if nal.type == 7 { sps = nal.data }
            if nal.type == 8 { pps = nal.data }
        }
        if let sps = sps, let pps = pps {
            if currentSps != sps {
                do {
                    try rebuildSession(sps: sps, pps: pps)
                } catch {
                    isTerminalFailure = true
                    Self.logger.error("decoder session rebuild failed, terminal: \(error)")
                    return
                }
            }
        }
        guard session != nil else {
            Self.logger.warning("no decode session yet, dropping access unit")
            return
        }
        guard let sample = makeSampleBuffer(unit) else {
            Self.logger.warning("sample buffer creation failed for access unit")
            return
        }
        decode(sample, ticket: ticket)
    }

    /// No-op: frames are emitted from the decode callback as they arrive.
    func drain() {}

    func dispose() {
        reset()
    }

    func reset() {
        if let session = session {
            VTDecompressionSessionWaitForAsynchronousFrames(session)
            VTDecompressionSessionInvalidate(session)
        }
        session = nil
        format = nil
        currentSps = nil
        isTerminalFailure = false
    }

    private func rebuildSession(sps: Data, pps: Data) throws {
        let newFormat = try Self.makeFormatDescription(sps: sps, pps: pps)
        if let session = session {
            VTDecompressionSessionWaitForAsynchronousFrames(session)
            VTDecompressionSessionInvalidate(session)
            self.session = nil
        }
        var newSession: VTDecompressionSession?
        let callbackRecord = VTDecompressionOutputCallbackRecord(
            decompressionOutputCallback: Self.decompressionCallback,
            decompressionOutputRefCon: Unmanaged.passUnretained(self).toOpaque(),
        )
        var record = callbackRecord
        let status = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: newFormat,
            decoderSpecification: [kVTDecompressionPropertyKey_RealTime: true] as CFDictionary,
            imageBufferAttributes: pixelBufferAttributes as CFDictionary?,
            outputCallback: &record,
            decompressionSessionOut: &newSession,
        )
        guard status == noErr, let created = newSession else {
            Self.logger.error("VTDecompressionSessionCreate failed: \(status)")
            throw DecoderError.sessionCreationFailed
        }
        session = created
        format = newFormat
        currentSps = sps
        Self.logger.info("decode session ready")
    }

    private func makeSampleBuffer(_ unit: AccessUnit) -> CMSampleBuffer? {
        guard let format = format else { return nil }
        var sample = Data()
        for nal in unit.nals where (1...5).contains(nal.type) {
            sample.append(Self.lengthPrefixedSample(from: nal.data))
        }
        guard !sample.isEmpty else { return nil }

        var blockBuffer: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: sample.count,
            blockAllocator: nil,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: sample.count,
            flags: 0,
            blockBufferOut: &blockBuffer,
        )
        guard status == kCMBlockBufferNoErr, let buffer = blockBuffer else {
            Self.logger.error("CMBlockBufferCreateWithMemoryBlock failed: \(status)")
            return nil
        }
        status = sample.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(
                with: raw.baseAddress!,
                blockBuffer: buffer,
                offsetIntoDestination: 0,
                dataLength: sample.count,
            )
        }
        guard status == kCMBlockBufferNoErr else {
            Self.logger.error("CMBlockBufferReplaceDataBytes failed: \(status)")
            return nil
        }

        var sampleSize = sample.count
        var sampleBuffer: CMSampleBuffer?
        status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: buffer,
            formatDescription: format,
            sampleCount: 1,
            sampleTimingEntryCount: 0,
            sampleTimingArray: nil,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer,
        )
        guard status == noErr else {
            Self.logger.error("CMSampleBufferCreateReady failed: \(status)")
            return nil
        }
        return sampleBuffer
    }

    private func decode(_ sample: CMSampleBuffer, ticket: Int) {
        guard let session = session else { return }
        var infoFlagsOut = VTDecodeInfoFlags()
        let status = VTDecompressionSessionDecodeFrame(
            session,
            sampleBuffer: sample,
            flags: VTDecodeFrameFlags(),
            // Opaque per-frame tag only, never dereferenced. The decoder
            // instance is already supplied as the session's refCon.
            frameRefcon: UnsafeMutableRawPointer(bitPattern: ticket),
            infoFlagsOut: &infoFlagsOut,
        )
        if status == kVTVideoDecoderMalfunctionErr {
            isTerminalFailure = true
            Self.logger.error("decode malfunction, terminal: \(status)")
        } else if status != noErr {
            Self.logger.warning("decode frame failed: \(status)")
        }
    }

    private static let decompressionCallback: VTDecompressionOutputCallback = {
        refCon, tag, status, _, imageBuffer, _, _ in
        guard status == noErr, let imageBuffer = imageBuffer, let refCon = refCon else { return }
        let decoder = Unmanaged<H264Decoder>.fromOpaque(refCon).takeUnretainedValue()
        decoder.emit(imageBuffer, ticket: Int(bitPattern: tag))
    }

    private func emit(_ imageBuffer: CVImageBuffer?, ticket: Int) {
        guard let imageBuffer = imageBuffer else { return }
        // The texture owns the latest buffer under a lock. A concurrent
        // dispatch per frame can reorder callbacks and retain stale pixels.
        onFrame?(imageBuffer, ticket)
    }

    enum DecoderError: Error {
        case invalidConfiguration
        case formatCreationFailed
        case sessionCreationFailed
    }
}
