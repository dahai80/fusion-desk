package com.fusion.desk.platform

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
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
        private const val version = """v?[0-9]+\.[0-9]+\.[0-9]+"""
        private val releaseUrl = Regex(
            """https://github\.com/dahai80/fusion-desk/releases""" +
                """(?:/tag/$version|/download/$version/fusion-desk-[A-Za-z0-9.-]+\.apk)?""",
        )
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
            "appVersion" -> {
                val app = activity ?: return result.success(null)
                @Suppress("DEPRECATION")
                val info = app.packageManager.getPackageInfo(app.packageName, 0)
                @Suppress("DEPRECATION")
                val build = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
                result.success(mapOf(
                    "version" to info.versionName.orEmpty(),
                    "build" to build.toString(),
                    "bundle" to app.packageName,
                ))
            }
            "openUpdate" -> {
                val app = activity
                val url = call.argument<String>("url").orEmpty()
                if (app == null || !releaseUrl.matches(url)) return result.success(false)
                try {
                    app.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                    result.success(true)
                } catch (_: ActivityNotFoundException) {
                    result.success(false)
                } catch (_: SecurityException) {
                    result.success(false)
                }
            }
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
