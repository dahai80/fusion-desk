package com.fusion.desk

import android.content.Intent
import android.util.Log
import com.fusion.desk.platform.DeepLinkPlugin
import com.fusion.desk.platform.LifecyclePlugin
import com.fusion.desk.platform.SecureStorePlugin
import com.fusion.desk.video.VideoPlugin
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var lifecyclePlugin: LifecyclePlugin? = null
    private var deepLinkPlugin: DeepLinkPlugin? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        Log.i("MainActivity", "flutter engine configured, registering fusion plugins")
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, SecureStorePlugin.channelName)
            .setMethodCallHandler(SecureStorePlugin(applicationContext))
        lifecyclePlugin = LifecyclePlugin().also { plugin ->
            MethodChannel(messenger, LifecyclePlugin.channelName)
                .setMethodCallHandler(plugin)
            plugin.attach(this)
        }
        deepLinkPlugin = DeepLinkPlugin(MethodChannel(messenger, DeepLinkPlugin.CHANNEL_NAME)).also { plugin ->
            plugin.attach()
            plugin.handleIntent(intent)
        }
        VideoPlugin.registerWith(flutterEngine, this)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        deepLinkPlugin?.handleIntent(intent)
    }

    override fun onDestroy() {
        lifecyclePlugin?.detach()
        lifecyclePlugin = null
        deepLinkPlugin = null
        super.onDestroy()
    }
}
