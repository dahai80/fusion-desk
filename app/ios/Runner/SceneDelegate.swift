import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {

    // fusiondesk:// opens. super is not called here: FlutterAppDelegate's
    // scene URL forwarding serves its own plugin URL handling, which this
    // app does not use, and the link must not be consumed twice.
    override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        for context in URLContexts {
            DeepLinkPlugin.handle(url: context.url)
        }
    }

    override func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        super.scene(scene, willConnectTo: session, options: connectionOptions)
        // Cold start: buffer the launch link; Dart picks it up via initialUrl.
        for context in connectionOptions.urlContexts {
            DeepLinkPlugin.handle(url: context.url)
        }
    }
}
