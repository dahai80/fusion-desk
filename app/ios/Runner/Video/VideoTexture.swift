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
    // VideoToolbox writes on its callback thread, Flutter reads on the
    // raster thread, and registry notifications must run on the main queue.
    private let lock = NSLock()
    private var notifyPending = false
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
        lock.lock()
        guard !released else {
            lock.unlock()
            return
        }
        pixelBuffer = buffer
        let shouldNotify = !notifyPending
        notifyPending = true
        lock.unlock()

        guard shouldNotify else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.notifyPending = false
            let active = !self.released
            self.lock.unlock()
            if active { self.registry.textureFrameAvailable(self.textureId) }
        }
    }

    func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
        lock.lock()
        defer { lock.unlock() }
        guard !released, let pixelBuffer else { return nil }
        return Unmanaged.passRetained(pixelBuffer)
    }

    func release() {
        dispatchPrecondition(condition: .onQueue(DispatchQueue.main))
        lock.lock()
        released = true
        pixelBuffer = nil
        lock.unlock()
        registry.unregisterTexture(textureId)
        let id = textureId
        Self.logger.info("texture released id=\(id)")
    }
}
