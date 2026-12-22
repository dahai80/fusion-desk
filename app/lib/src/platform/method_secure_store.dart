import 'package:flutter/services.dart';

import 'secure_store.dart';

/// Keystore-backed SecureStore over the platform `fusion.desk/secure_store`
/// channel. Values stay on the platform side; only key names cross the
/// bridge, and platform failures surface as exceptions instead of silent
/// nulls so callers can distinguish "absent" from "broken".
final class MethodSecureStore implements SecureStore {
    MethodSecureStore([MethodChannel? channel])
        : _channel = channel ?? const MethodChannel('fusion.desk/secure_store');

    final MethodChannel _channel;

    @override
    Future<String?> read(String key) async {
        return _channel.invokeMethod<String>('read', <String, String>{'key': key});
    }

    @override
    Future<void> write(String key, String value) async {
        await _channel.invokeMethod<void>(
            'write',
            <String, String>{'key': key, 'value': value},
        );
    }

    @override
    Future<void> delete(String key) async {
        await _channel.invokeMethod<void>('delete', <String, String>{'key': key});
    }
}
