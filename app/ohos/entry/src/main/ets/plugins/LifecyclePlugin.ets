import {
  BinaryMessenger,
  MethodCall,
  MethodCallHandler,
  MethodChannel,
  MethodResult
} from '@ohos/flutter_ohos';
import { bundleManager, common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

const TAG = 'LifecyclePlugin';

/**
 * Bridges the Dart lifecycle channel (`fusion.desk/lifecycle`) to the
 * OHOS window privacy mode, the counterpart of Android FLAG_SECURE and
 * the iOS switcher masking overlay: while enabled, screenshots and the
 * recent-tasks preview of this app show only a blank surface. Session
 * previews must never leak into screenshots or the app switcher.
 */
export class LifecyclePlugin implements MethodCallHandler {
    private context: common.UIAbilityContext;

    private constructor(context: common.UIAbilityContext) {
        this.context = context;
    }

    static register(binaryMessenger: BinaryMessenger, context: common.UIAbilityContext): void {
        const channel = new MethodChannel(binaryMessenger, 'fusion.desk/lifecycle');
        channel.setMethodCallHandler(new LifecyclePlugin(context));
        console.info(`${TAG} registered on fusion.desk/lifecycle`);
    }

    onMethodCall(call: MethodCall, result: MethodResult): void {
        if (call.method === 'appVersion') {
            try {
                const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
                const values = new Map<string, string>();
                values.set('version', info.versionName);
                values.set('build', info.versionCode.toString());
                values.set('bundle', info.name);
                result.success(values);
            } catch (_) {
                result.success(null);
            }
            return;
        }
        if (call.method === 'openUpdate') {
            const url = (call.argument('url') as string) ?? '';
            const valid = /^https:\/\/github\.com\/dahai80\/fusion-desk\/releases(\/tag\/v?\d+\.\d+\.\d+|\/download\/v?\d+\.\d+\.\d+\/fusion-desk-[A-Za-z0-9.-]+-signed\.hap)?$/;
            if (!valid.test(url)) {
                result.success(false);
                return;
            }
            try {
                this.context.openLink(url, { appLinkingOnly: false })
                    .then(() => result.success(true))
                    .catch(() => result.success(false));
            } catch (_) {
                result.success(false);
            }
            return;
        }
        if (call.method === 'setObscurePreviews') {
            const enabled = (call.argument('enabled') as boolean) ?? true;
            this.setObscure(enabled, result);
            return;
        }
        console.warn(`${TAG} unknown method ${call.method}`);
        result.notImplemented();
    }

    private setObscure(enabled: boolean, result: MethodResult): void {
        window.getLastWindow(this.context).then((win: window.Window) => {
            win.setWindowPrivacyMode(enabled).then(() => {
                console.info(`${TAG} privacy mode set to ${enabled}`);
                result.success(null);
            }).catch((modeError: Error) => {
                console.error(`${TAG} setWindowPrivacyMode failed: ${modeError.message}`);
                result.error('privacy_mode_failed', modeError.message, null);
            });
        }).catch((windowError: Error) => {
            console.error(`${TAG} getLastWindow failed: ${windowError.message}`);
            result.error('window_failed', windowError.message, null);
        });
    }
}
