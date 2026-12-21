package com.fusion.desk.platform

import android.app.Activity
import android.util.Log
import io.flutter.plugin.common.MethodChannel

/**
 * Android lifecycle adapter: on backgrounding, the Dart side is notified so
 * it can release held keys and buttons, reset the decoder generation, and
 * (where supported) the activity obscures app-switcher previews with
 * FLAG_SECURE set by the manifest-adjacent theme handling.
 */
class LifecyclePlugin : MethodChannel.MethodCallHandler {
    companion object {
        const val channelName = "fusion.desk/lifecycle"
        private const val tag = "Lifecycle"
    }

    private var activity: Activity? = null

    fun attach(activity: Activity) {
        this.activity = activity
    }

    fun detach() {
        this.activity = null
    }

    override fun onMethodCall(call: io.flutter.plugin.common.MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setObscurePreviews" -> {
                val enabled = call.argument<Boolean>("enabled") == true
                val window = activity?.window
                if (window == null) {
                    Log.w(tag, "no attached activity for obscure previews")
                    result.success(false)
                } else {
                    if (enabled) {
                        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
                    } else {
                        window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    Log.i(tag, "obscure previews enabled=$enabled")
                    result.success(true)
                }
            }
            else -> result.notImplemented()
        }
    }
}
