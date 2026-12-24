import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        let result = super.application(application, didFinishLaunchingWithOptions: launchOptions)
        return result
    }

    func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
        registerFusionBridges(engineBridge.pluginRegistry)
    }

    private func registerFusionBridges(_ registry: FlutterPluginRegistry) {
        guard let registrar = registry.registrar(forPlugin: "FusionNativeBridges") else {
            return
        }
        VideoPlugin.register(with: registrar)
        SecureStorePlugin.register(with: registrar)
        LifecyclePlugin.register(with: registrar)
        DeepLinkPlugin.register(with: registrar)
    }
}
