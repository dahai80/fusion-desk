import {
  BinaryMessenger,
  MethodCall,
  MethodCallHandler,
  MethodChannel,
  MethodResult
} from '@ohos/flutter_ohos';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { common } from '@kit.AbilityKit';

const TAG = 'ScanKitPlugin';

/**
 * Bridges the Fusion Desk Dart layer to the HarmonyOS system scanner
 * (Scan Kit). The mobile_scanner plugin has no OHOS implementation, so the
 * controller's QR import path runs through this channel instead:
 * 'scanOnce' opens the system scan page and resolves with the scanned
 * string, or null when the user cancels or the scan fails. User cancel and
 * scan failure are deliberately the same null outcome - the Dart side just
 * keeps the page usable.
 */
export class ScanKitPlugin implements MethodCallHandler {
    private context: common.UIAbilityContext;

    private constructor(context: common.UIAbilityContext) {
        this.context = context;
    }

    static register(binaryMessenger: BinaryMessenger, context: common.UIAbilityContext): void {
        const channel = new MethodChannel(binaryMessenger, 'fusion.desk/scan');
        channel.setMethodCallHandler(new ScanKitPlugin(context));
        console.info(`${TAG} registered on fusion.desk/scan`);
    }

    onMethodCall(call: MethodCall, result: MethodResult): void {
        if (call.method === 'scanOnce') {
            this.scanOnce(result);
            return;
        }
        console.warn(`${TAG} unknown method ${call.method}`);
        result.notImplemented();
    }

    private scanOnce(result: MethodResult): void {
        const options: scanBarcode.ScanOptions = {
            scanTypes: [scanCore.ScanType.QR_CODE],
            enableMultiMode: false,
            enableAlbum: true
        };
        scanBarcode.startScanForResult(this.context, options)
            .then((scanResult: scanBarcode.ScanResult) => {
                console.info(`${TAG} scan done, has value: ${scanResult.originalValue !== ''}`);
                result.success(scanResult.originalValue);
            })
            .catch((error: Error) => {
                // Cancel (code 1001) and scan errors both land here; the
                // Dart side treats null as "no payload, stay on the page".
                console.warn(`${TAG} scan failed or cancelled: ${error.message}`);
                result.success(null);
            });
    }
}
