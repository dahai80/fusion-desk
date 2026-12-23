package com.fusion.desk.video

import android.graphics.SurfaceTexture
import android.view.Surface
import io.flutter.view.TextureRegistry

/**
 * Owns the SurfaceTexture/Surface pair backing the Flutter render texture and
 * the release order that keeps decoder callbacks from touching a dead
 * texture: detach the GL consumer and release the surface before the codec
 * can still be pointed at it.
 */
class VideoTexture private constructor(
    val id: Long,
    private val texture: TextureRegistry.SurfaceTextureEntry,
    private val surfaceTexture: SurfaceTexture,
    private var surface: Surface?,
) {
    val surfaceOrNull: Surface?
        get() = surface

    companion object {
        fun create(registry: TextureRegistry, logTag: String): VideoTexture? {
            val entry = registry.createSurfaceTexture() ?: run {
                android.util.Log.w(logTag, "texture registry returned no surface texture entry")
                return null
            }
            val st = entry.surfaceTexture()
            val surface = Surface(st)
            // Flutter owns the frame-available callback installed by the registry
            // entry. Replacing it prevents markDirty and scheduleEngineFrame.
            android.util.Log.i(logTag, "render texture created id=" + entry.id())
            return VideoTexture(entry.id(), entry, st, surface)
        }
    }

    fun setDefaultBufferSize(width: Int, height: Int) {
        surfaceTexture.setDefaultBufferSize(width, height)
    }

    /**
     * Releases in the order that blocks dead-texture callbacks: surface
     * first, so no encoder/decoder output can land after the texture entry
     * is gone from the Flutter registry.
     */
    fun release() {
        surface?.release()
        surface = null
        texture.release()
        // The registry entry releases its SurfaceTexture; releasing it twice
        // can invalidate a texture still referenced by the Flutter renderer.
        android.util.Log.i("VideoTexture", "render texture released id=$id")
    }
}
