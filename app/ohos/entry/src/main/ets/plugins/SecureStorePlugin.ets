import {
  BinaryMessenger,
  MethodCall,
  MethodCallHandler,
  MethodChannel,
  MethodResult
} from '@ohos/flutter_ohos';
import asset from '@ohos.security.asset';
import { util } from '@kit.ArkTS';

const TAG = 'SecureStorePlugin';

function toBytes(value: string): Uint8Array {
    const encoder = new util.TextEncoder();
    return encoder.encodeInto(value);
}

function fromBytes(bytes: Uint8Array): string {
    const decoder = new util.TextDecoder();
    return decoder.decodeToString(bytes);
}

function aliasQuery(key: string): asset.AssetMap {
    // ALIAS is a BYTES tag in this SDK: the alias itself is stored as bytes.
    const query = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.ALIAS, toBytes(key));
    return query;
}

function isItemMissing(error: Error): boolean {
    // The asset service reports absence as "The asset is not found."
    // (code 401 variant) or "Item not found" depending on the API path.
    const message = error.message.toLowerCase();
    return message.includes('not found');
}

/**
 * Bridges the Dart MethodSecureStore to the HarmonyOS Asset Store Kit
 * (`@ohos.security.asset`), the OHOS counterpart of the iOS Keychain and
 * Android Keystore-backed storage used by the other platforms. Only key
 * aliases cross the bridge; secret values stay in the system asset store.
 * Missing keys read back as null, mirroring the other platforms.
 */
export class SecureStorePlugin implements MethodCallHandler {
    static register(binaryMessenger: BinaryMessenger): void {
        const channel = new MethodChannel(binaryMessenger, 'fusion.desk/secure_store');
        channel.setMethodCallHandler(new SecureStorePlugin());
        console.info(`${TAG} registered on fusion.desk/secure_store`);
    }

    onMethodCall(call: MethodCall, result: MethodResult): void {
        const key = (call.argument('key') as string) ?? '';
        if (key === '') {
            result.error('invalid_args', 'key must not be empty', null);
            return;
        }
        if (call.method === 'read') {
            this.read(key, result);
            return;
        }
        if (call.method === 'write') {
            const value = (call.argument('value') as string) ?? '';
            this.write(key, value, result);
            return;
        }
        if (call.method === 'delete') {
            this.delete(key, result);
            return;
        }
        console.warn(`${TAG} unknown method ${call.method}`);
        result.notImplemented();
    }

    private read(key: string, result: MethodResult): void {
        const query = aliasQuery(key);
        query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
        asset.query(query).then((matches: Array<asset.AssetMap>) => {
            if (matches.length === 0) {
                result.success(null);
                return;
            }
            const secret = matches[0].get(asset.Tag.SECRET) as Uint8Array;
            result.success(secret === undefined ? null : fromBytes(secret));
        }).catch((error: Error) => {
            // A missing asset is the normal "absent" answer, not an error.
            if (isItemMissing(error)) {
                result.success(null);
                return;
            }
            console.error(`${TAG} read failed: ${error.message}`);
            result.error('read_failed', error.message, null);
        });
    }

    private write(key: string, value: string, result: MethodResult): void {
        const addAttrs = aliasQuery(key);
        addAttrs.set(asset.Tag.SECRET, toBytes(value));
        addAttrs.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
        asset.add(addAttrs).then(() => {
            result.success(null);
        }).catch((addError: Error) => {
            console.warn(`${TAG} add failed (${addError.message}), trying update`);
            // Alias already exists: update in place instead of failing.
            // The update attributes must not carry ALIAS - the alias is the
            // query key and cannot be rewritten.
            const updateAttrs = new Map<asset.Tag, asset.Value>();
            updateAttrs.set(asset.Tag.SECRET, toBytes(value));
            asset.update(aliasQuery(key), updateAttrs).then(() => {
                result.success(null);
            }).catch((updateError: Error) => {
                console.error(`${TAG} write failed: ${updateError.message}`);
                result.error('write_failed', updateError.message, null);
            });
        });
    }

    private delete(key: string, result: MethodResult): void {
        asset.remove(aliasQuery(key)).then(() => {
            result.success(null);
        }).catch((error: Error) => {
            // Deleting an absent key is a no-op, not an error.
            if (isItemMissing(error)) {
                result.success(null);
                return;
            }
            console.error(`${TAG} delete failed: ${error.message}`);
            result.error('delete_failed', error.message, null);
        });
    }
}
