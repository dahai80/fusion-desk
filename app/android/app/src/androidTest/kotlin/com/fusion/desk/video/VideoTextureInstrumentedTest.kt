package com.fusion.desk.video

import android.view.Surface
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterJNI
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

@RunWith(AndroidJUnit4::class)
class VideoTextureInstrumentedTest {
    @Test
    fun createPreservesFlutterFrameAvailableCallback() {
        val engineFrame = CountDownLatch(1)
        val failure = AtomicReference<Throwable?>(null)
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
            try {
                val engine = FlutterEngine(InstrumentationRegistry.getInstrumentation().targetContext)
                val renderer = engine.renderer
                val jniField = renderer.javaClass.getDeclaredField("flutterJNI")
                jniField.isAccessible = true
                val original = jniField.get(renderer) as FlutterJNI
                val recordingJni = object : FlutterJNI() {
                    override fun isAttached(): Boolean = true

                    override fun markTextureFrameAvailable(textureId: Long) = Unit

                    override fun scheduleFrame() {
                        engineFrame.countDown()
                    }
                }
                jniField.set(renderer, recordingJni)
                val texture = VideoTexture.create(renderer, "VideoTextureTest")
                checkNotNull(texture)
                val producer = Surface(texture.surfaceOrNull!!)
                try {
                    texture.setDefaultBufferSize(16, 16)
                    val canvas = producer.lockCanvas(null)
                    canvas.drawColor(android.graphics.Color.RED)
                    producer.unlockCanvasAndPost(canvas)
                    InstrumentationRegistry.getInstrumentation().waitForIdleSync()
                    assertEquals(
                        "Flutter engine frame callback was replaced",
                        0L,
                        engineFrame.await(3, TimeUnit.SECONDS),
                    )
                } finally {
                    producer.release()
                    texture.release()
                    engine.destroy()
                }
            } catch (error: Throwable) {
                failure.set(error)
            }
        }
        failure.get()?.let { throw it }
    }
}
