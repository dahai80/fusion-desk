package com.fusion.desk.video

import android.app.Activity
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * MethodChannel bridge implementing the Dart `VideoChannel` contract on
 * Android: a SurfaceTexture registered with Flutter plus a hardware
 * MediaCodec H.264 decoder. Diagnostics carry counters and decoder identity
 * only, never frame content.
 */
class VideoPlugin private constructor(
    private val texture: VideoTexture,
    private val decoder: H264Decoder,
) : MethodChannel.MethodCallHandler {
    companion object {
        const val channelName = "fusion.desk/video"
        private const val tag = "VideoPlugin"

        fun registerWith(engine: FlutterEngine, activity: Activity) {
            val texture = VideoTexture.create(engine.renderer, tag)
            if (texture == null) {
                Log.w(tag, "video bridge unavailable: no texture could be created")
                return
            }
            val channel = MethodChannel(engine.dartExecutor.binaryMessenger, channelName)
            channel.setMethodCallHandler(VideoPlugin(texture, H264Decoder(activity)))
            Log.i(tag, "video bridge registered textureId=" + texture.id)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "createTexture" -> result.success(texture.id)
                "start" -> {
                    val width = call.argument<Int>("width") ?: 0
                    val height = call.argument<Int>("height") ?: 0
                    if (width <= 0 || height <= 0) {
                        result.error("video", "decoder start requires width and height", null)
                        return
                    }
                    val status = decoder.start(H264Decoder.Config(width = width, height = height))
                    texture.setDefaultBufferSize(width, height)
                    // Software fallback is never configured; the decoder throws
                    // before reaching this point when no hardware codec exists.
                    result.success(mapOf("hardware" to status.hardware, "decoderName" to status.decoderName))
                }
                "decode" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    if (bytes == null || bytes.isEmpty()) {
                        result.error("video", "decode requires frame bytes", null)
                        return
                    }
                    val accepted = decoder.submit(bytes)
                    decoder.drain()
                    result.success(accepted)
                }
                "destroyTexture" -> result.success(null)
                "dispose" -> {
                    decoder.dispose()
                    texture.release()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (error: IllegalStateException) {
            Log.w(tag, "video bridge call failed method=" + call.method)
            result.error("video", "decoder operation failed", null)
        }
    }
}
