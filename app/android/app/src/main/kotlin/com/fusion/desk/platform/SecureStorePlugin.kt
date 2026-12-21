package com.fusion.desk.platform

import android.content.Context
import android.util.Log
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Keystore-backed secure storage behind the Dart `SecureStore` contract.
 * Values never touch ordinary preferences or logs; only key names appear in
 * diagnostics.
 */
class SecureStorePlugin(private val context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val channelName = "fusion.desk/secure_store"
        private const val tag = "SecureStore"
    }

    private val prefs by lazy {
        val masterKey = MasterKey.Builder(context)
            .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
            .build()
        EncryptedSharedPreferences.create(
            context,
            "fusion_desk_secure_store",
            masterKey,
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
            EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
        )
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "read" -> {
                    val value = prefs.getString(call.requireKey(), null)
                    result.success(value)
                }
                "write" -> {
                    prefs.edit()
                        .putString(call.requireKey(), call.requireValue())
                        .apply()
                    Log.i(tag, "stored key=" + call.requireKey())
                    result.success(null)
                }
                "delete" -> {
                    prefs.edit().remove(call.requireKey()).apply()
                    Log.i(tag, "deleted key=" + call.requireKey())
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            // Key material and values are never included in the message.
            Log.w(tag, "secure store operation failed method=" + call.method)
            result.error("secureStore", "secure store operation failed", null)
        }
    }

    private fun MethodCall.requireKey(): String {
        val key = argument<String>("key")
        require(!key.isNullOrEmpty()) { "secure store key is required" }
        return key
    }

    private fun MethodCall.requireValue(): String {
        val value = argument<String>("value")
        require(value != null) { "secure store value is required" }
        return value
    }
}
