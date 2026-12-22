import Flutter
import Foundation
import os
import UIKit

/// iOS lifecycle adapter: an opaque masking layer covers the window while
/// the app is inactive so app-switcher snapshots show nothing, mirroring
/// Android's FLAG_SECURE behavior. The Dart side toggles it explicitly.
final class LifecyclePlugin: NSObject {
    static let channelName = "fusion.desk/lifecycle"
    private static let logger = Logger(subsystem: "com.fusion.desk", category: "platform")

    private var maskView: UIView?
    private var obscureEnabled = false

    static func register(with registrar: FlutterPluginRegistrar) {
        let plugin = LifecyclePlugin()
        let channel = FlutterMethodChannel(
            name: channelName, binaryMessenger: registrar.messenger(),
        )
        channel.setMethodCallHandler(plugin.handle)
        plugin.observeNotifications()
    }

    private func observeNotifications() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(appWillResignActive),
            name: UIApplication.willResignActiveNotification, object: nil,
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(appDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification, object: nil,
        )
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "setObscurePreviews":
            guard let args = call.arguments as? [String: Any] else {
                result(false)
                return
            }
            let enabled = (args["enabled"] as? Bool) == true
            obscureEnabled = enabled
            Self.logger.info("obscure previews enabled=\(enabled)")
            if UIApplication.shared.applicationState != .active {
                showMask(enabled)
            }
            result(true)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    @objc private func appWillResignActive() {
        showMask(obscureEnabled)
    }

    @objc private func appDidBecomeActive() {
        showMask(false)
    }

    private func showMask(_ visible: Bool) {
        DispatchQueue.main.async {
            if !visible {
                self.maskView?.removeFromSuperview()
                self.maskView = nil
                return
            }
            guard self.maskView == nil,
                let window = UIApplication.shared.connectedScenes
                    .compactMap({ $0 as? UIWindowScene })
                    .flatMap({ $0.windows }).first(where: { $0.isKeyWindow })
            else { return }
            let mask = UIView(frame: window.bounds)
            mask.backgroundColor = .systemBackground
            mask.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            window.addSubview(mask)
            self.maskView = mask
        }
    }
}
