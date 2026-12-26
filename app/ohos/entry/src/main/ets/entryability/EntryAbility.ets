
import { FlutterAbility, FlutterEngine } from '@ohos/flutter_ohos';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';
import { ScanKitPlugin } from '../plugins/ScanKitPlugin';
import { SecureStorePlugin } from '../plugins/SecureStorePlugin';
import { LifecyclePlugin } from '../plugins/LifecyclePlugin';
import { PastePlugin } from '../plugins/PastePlugin';
import { VideoPlugin } from '../plugins/VideoPlugin';
import { common } from '@kit.AbilityKit';

export default class EntryAbility extends FlutterAbility {
  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    GeneratedPluginRegistrant.registerWith(flutterEngine)
    flutterEngine.getPlugins()?.add(new VideoPlugin())
    const messenger = flutterEngine.dartExecutor.getBinaryMessenger()
    ScanKitPlugin.register(messenger, this.context as common.UIAbilityContext)
    SecureStorePlugin.register(messenger)
    PastePlugin.register(messenger)
    LifecyclePlugin.register(messenger, this.context as common.UIAbilityContext)
  }
}
