import Flutter
import Foundation
import os

/// Keychain-backed secure storage behind the Dart `SecureStore` contract.
/// Values never touch UserDefaults or logs; only key names appear in
/// diagnostics. Accessibility is set for foreground use.
final class SecureStorePlugin: NSObject {
    static let channelName = "fusion.desk/secure_store"
    private static let logger = Logger(subsystem: "com.fusion.desk", category: "platform")
    private static let service = "com.fusion.desk.secure_store"

    static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(
            name: channelName, binaryMessenger: registrar.messenger(),
        )
        channel.setMethodCallHandler(SecureStorePlugin().handle)
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let args = call.arguments as? [String: Any] else {
            result(FlutterError(code: "secureStore", message: "arguments required", details: nil))
            return
        }
        let key = args["key"] as? String
        switch call.method {
        case "read":
            guard let key = key, !key.isEmpty else {
                result(FlutterError(code: "secureStore", message: "secure store key is required", details: nil))
                return
            }
            read(key: key, result: result)
        case "write":
            let value = args["value"] as? String
            guard let key = key, !key.isEmpty, let value = value else {
                result(FlutterError(code: "secureStore", message: "secure store key and value are required", details: nil))
                return
            }
            write(key: key, value: value, result: result)
        case "delete":
            guard let key = key, !key.isEmpty else {
                result(FlutterError(code: "secureStore", message: "secure store key is required", details: nil))
                return
            }
            delete(key: key, result: result)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func baseQuery(key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: key,
        ]
    }

    private func read(key: String, result: @escaping FlutterResult) {
        var query = baseQuery(key: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            result(nil)
            return
        }
        if status != errSecSuccess {
            Self.logger.warning("keychain read failed status=\(status) method=read")
            result(FlutterError(code: "secureStore", message: "secure store operation failed", details: nil))
            return
        }
        guard let data = item as? Data, let value = String(data: data, encoding: .utf8) else {
            result(nil)
            return
        }
        result(value)
    }

    private func write(key: String, value: String, result: @escaping FlutterResult) {
        guard let data = value.data(using: .utf8) else {
            result(FlutterError(code: "secureStore", message: "secure store value must be utf-8", details: nil))
            return
        }
        var query = baseQuery(key: key)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        var status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let update: [String: Any] = [kSecValueData as String: data]
            status = SecItemUpdate(baseQuery(key: key) as CFDictionary, update as CFDictionary)
        }
        if status != errSecSuccess {
            Self.logger.warning("keychain write failed status=\(status) method=write")
            result(FlutterError(code: "secureStore", message: "secure store operation failed", details: nil))
            return
        }
        Self.logger.info("stored key=\(key, privacy: .public)")
        result(nil)
    }

    private func delete(key: String, result: @escaping FlutterResult) {
        let status = SecItemDelete(baseQuery(key: key) as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            Self.logger.warning("keychain delete failed status=\(status) method=delete")
            result(FlutterError(code: "secureStore", message: "secure store operation failed", details: nil))
            return
        }
        Self.logger.info("deleted key=\(key, privacy: .public)")
        result(nil)
    }
}
