import Flutter
import UIKit

/// Bridges fusiondesk:// deep links to Dart over the 'fusion.desk/deep_link'
/// method channel. A link arriving before Dart attaches (cold start) is
/// buffered and returned from the Dart 'initialUrl' probe. Link contents are
/// never logged.
final class DeepLinkPlugin: NSObject {
    static let channelName = "fusion.desk/deep_link"

    private static var pendingUrl: String?
    private static var channel: FlutterMethodChannel?

    static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(
            name: channelName,
            binaryMessenger: registrar.messenger()
        )
        channel.setMethodCallHandler { call, result in
            switch call.method {
            case "initialUrl":
                let buffered = pendingUrl
                pendingUrl = nil
                result(buffered)
            default:
                result(FlutterMethodNotImplemented)
            }
        }
        self.channel = channel
    }

    /// Delivers a link from the scene delegate. Buffers when the engine has
    /// not registered the channel yet (cold start).
    static func handle(url: URL) {
        guard let channel = channel else {
            pendingUrl = url.absoluteString
            return
        }
        channel.invokeMethod("onLink", arguments: ["url": url.absoluteString])
    }
}
