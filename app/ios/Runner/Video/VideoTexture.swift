import Flutter
import Foundation
import os

/// A Flutter texture backed by the decoder's latest CVPixelBuffer. The
/// decoder callback swaps the buffer and marks the frame available; the
/// registry entry is unregistered and callbacks silenced on release.
final class VideoTexture: NSObject, FlutterTexture {
    private static let logger = Logger(subsystem: "com.fusion.desk", category: "video")

    private let registry: FlutterTextureRegistry
    private(set) var textureId: Int64
    private var pixelBuffer: CVPixelBuffer?
    private var released = false

    init(registry: FlutterTextureRegistry) {
        self.registry = registry
        self.textureId = -1
        super.init()
    }

    static func create(registry: FlutterTextureRegistry, tag: String) -> VideoTexture {
        let texture = VideoTexture(registry: registry)
        texture.textureId = registry.register(texture)
        Self.logger.info("\(tag, privacy: .public) texture registered id=\(texture.textureId)")
        return texture
    }

    func publish(_ buffer: CVPixelBuffer) {
        dispatchPrecondition(condition: .onQueue(DispatchQueue.main))
        guard !released else { return }
        pixelBuffer = buffer
        registry.textureFrameAvailable(textureId)
    }

    /// Called by the engine on the raster thread when it wants a frame.
    /// After release this returns nil: dead textures never emit frames.
    func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
        guard !released, let pixelBuffer = pixelBuffer else { return nil }
        return Unmanaged.passRetained(pixelBuffer)
    }

    func release() {
        dispatchPrecondition(condition: .onQueue(DispatchQueue.main))
        released = true
        pixelBuffer = nil
        registry.unregisterTexture(textureId)
        let id = textureId
        Self.logger.info("texture released id=\(id)")
    }
}
