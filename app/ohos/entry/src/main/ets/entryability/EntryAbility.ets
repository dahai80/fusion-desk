
import { FlutterAbility, FlutterEngine } from '@ohos/flutter_ohos';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';
import { ScanKitPlugin } from '../plugins/ScanKitPlugin';
import { common } from '@kit.AbilityKit';

export default class EntryAbility extends FlutterAbility {
  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    GeneratedPluginRegistrant.registerWith(flutterEngine)
    ScanKitPlugin.register(flutterEngine.dartExecutor.getBinaryMessenger(),
      this.context as common.UIAbilityContext)
  }
}
