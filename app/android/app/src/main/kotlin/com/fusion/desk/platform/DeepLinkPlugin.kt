package com.fusion.desk.platform

import android.content.Intent
import android.util.Log
import io.flutter.plugin.common.MethodChannel

/// Bridges fusiondesk:// deep links to Dart over the 'fusion.desk/deep_link'
/// method channel. A link arriving before Dart attaches is buffered and
/// returned from the Dart 'initialUrl' probe. Link contents are never logged.
final class DeepLinkPlugin(private val channel: MethodChannel) {

    companion object {
        const val CHANNEL_NAME = "fusion.desk/deep_link"
        private const val TAG = "DeepLinkPlugin"
    }

    @Volatile
    private var pendingUrl: String? = null

    fun attach() {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "initialUrl" -> {
                    val buffered = pendingUrl
                    pendingUrl = null
                    result.success(buffered)
                }
                else -> result.notImplemented()
            }
        }
        Log.i(TAG, "deep link channel attached")
    }

    fun handleIntent(intent: Intent?) {
        val url = intent?.data?.toString() ?: return
        Log.i(TAG, "deep link received")
        channel.invokeMethod(
            "onLink",
            mapOf("url" to url),
            object : MethodChannel.Result {
                override fun success(result: Any?) {}

                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
                    Log.i(TAG, "dart side not ready, buffering link")
                    pendingUrl = url
                }

                override fun notImplemented() {
                    Log.i(TAG, "dart side not attached, buffering link")
                    pendingUrl = url
                }
            },
        )
    }
}
