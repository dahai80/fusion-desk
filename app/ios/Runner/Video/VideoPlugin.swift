import Flutter
import Foundation
import os

/// MethodChannel bridge implementing the Dart `VideoChannel` contract on
/// iOS: a registered Flutter texture plus a VideoToolbox H.264 decoder.
/// Diagnostics carry counters and decoder identity only, never frame content.
final class VideoPlugin: NSObject {
    static let channelName = "fusion.desk/video"
    private static let logger = Logger(subsystem: "com.fusion.desk", category: "video")

    private let texture: VideoTexture
    private let decoder = H264Decoder()
    private let parser = AnnexBParser()
    private let queue = DispatchQueue(label: "com.fusion.desk.video.decode")

    init(texture: VideoTexture) {
        self.texture = texture
        super.init()
        decoder.onFrame = { [weak texture] buffer, ticket in
            texture?.publish(buffer, ticket: ticket)
        }
    }

    static func register(with registrar: FlutterPluginRegistrar) {
        let registry = registrar.textures()
        let texture = VideoTexture.create(registry: registry, tag: "VideoPlugin")
        let channel = FlutterMethodChannel(
            name: channelName, binaryMessenger: registrar.messenger(),
        )
        texture.onFirstRead = { ticket in
            channel.invokeMethod("picturePresented", arguments: ticket)
        }
        channel.setMethodCallHandler(VideoPlugin(texture: texture).handle)
        Self.logger.info("video bridge registered textureId=\(texture.textureId)")
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "createTexture":
            result(texture.textureId)
        case "start":
            start(call, result: result)
        case "decode":
            decode(call, result: result)
        case "destroyTexture":
            result(nil)
        case "dispose":
            queue.async { [weak self] in
                guard let self = self else { return }
                self.decoder.dispose()
                DispatchQueue.main.async {
                    self.texture.release()
                }
            }
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func start(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let args = call.arguments as? [String: Any],
            let width = args["width"] as? Int, width > 0,
            let height = args["height"] as? Int, height > 0
        else {
            result(FlutterError(code: "video", message: "decoder start requires width and height", details: nil))
            return
        }
        queue.async { [weak self] in
            guard let self = self else { return }
            self.parser.reset()
            self.decoder.start(config: H264Decoder.Config(width: width, height: height))
            // No software fallback is configured: session-creation failure
            // marks the decoder terminal instead of falling back.
            if self.decoder.isTerminalFailure {
                DispatchQueue.main.async {
                    result(FlutterError(code: "video", message: "VideoToolbox decoder start failed", details: nil))
                }
                return
            }
            DispatchQueue.main.async {
                result(["hardware": true, "decoderName": "VideoToolbox"])
            }
        }
    }

    private func decode(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let args = call.arguments as? [String: Any],
            let data = (args["bytes"] as? FlutterStandardTypedData)?.data,
            !data.isEmpty
        else {
            result(FlutterError(code: "video", message: "decode requires frame bytes", details: nil))
            return
        }
        let ticket = args["pictureTicket"] as? Int ?? 0
        queue.async { [weak self] in
            guard let self = self else { return }
            let units = self.parser.feed(data)
            for unit in units {
                self.decoder.submit(unit, ticket: ticket)
            }
            self.decoder.drain()
            // A decode malfunction marks the decoder terminal; the error makes
            // the failure visible to Dart instead of a silent false stream.
            if self.decoder.isTerminalFailure {
                DispatchQueue.main.async {
                    result(FlutterError(code: "video", message: "VideoToolbox decoder failed terminally", details: nil))
                }
                return
            }
            DispatchQueue.main.async {
                result(!units.isEmpty)
            }
        }
    }
}
