package com.fusion.desk.video

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Instrumented decoder verification on real hardware. Frames are encoded
 * with the device's hardware H.264 encoder and the resulting Annex-B
 * bitstream is fed back through [H264Decoder], so every device exercises
 * its own codec path without shipping binary fixtures.
 *
 * Requires a physical device connected:
 *     ./gradlew connectedDebugAndroidTest
 * Emulator results alone do not satisfy the acceptance gate.
 */
@RunWith(AndroidJUnit4::class)
class H264DecoderInstrumentedTest {
    private fun encodeFrames(width: Int, height: Int, frames: Int): List<ByteArray> {
        val encoder = MediaCodec.createEncoderByType("video/avc")
        // Some devices reject YUV420Flexible for byte-input encoding; pick a
        // byte-buffer color format the encoder actually supports.
        val colorFormats = encoder.codecInfo
            .getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC)
            .colorFormats
        val colorFormat = colorFormats.firstOrNull {
            it == MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible ||
                it == MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Planar ||
                it == MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420SemiPlanar
        } ?: colorFormats.first()
        val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, colorFormat)
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, width * height * 2)
            setInteger(MediaFormat.KEY_BIT_RATE, 1_500_000)
            setInteger(MediaFormat.KEY_FRAME_RATE, 30)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
        }
        encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        encoder.start()
        val output = mutableListOf<ByteArray>()
        var presentationUs = 0L
        var inputQueued = 0
        try {
            while (output.size < frames) {
                if (inputQueued < frames) {
                    val inIndex = encoder.dequeueInputBuffer(10_000)
                    if (inIndex >= 0) {
                        val ySize = width * height
                        val frame = ByteArray(ySize + ySize / 2) { 0x80.toByte() }
                        encoder.getInputBuffer(inIndex)!!.apply {
                            clear()
                            put(frame)
                        }
                        val flags =
                            if (inputQueued == frames - 1) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0
                        encoder.queueInputBuffer(inIndex, 0, frame.size, presentationUs, flags)
                        presentationUs += 1_000_000L / 30
                        inputQueued++
                    }
                }
                val info = MediaCodec.BufferInfo()
                val outIndex = encoder.dequeueOutputBuffer(info, 10_000)
                if (outIndex >= 0) {
                    if (info.size > 0) {
                        val buffer = encoder.getOutputBuffer(outIndex)!!
                            .duplicate()
                        buffer.limit(info.offset + info.size)
                        buffer.position(info.offset)
                        val bytes = ByteArray(info.size)
                        buffer.get(bytes)
                        output.add(bytes)
                    }
                    encoder.releaseOutputBuffer(outIndex, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                }
            }
        } finally {
            encoder.stop()
            encoder.release()
        }
        assertTrue("encoder produced no frames", output.isNotEmpty())
        return output
    }

    @Test
    fun decoderInitializesOnHardwarePath() {
        val decoder = H264Decoder(InstrumentationRegistry.getInstrumentation().targetContext)
        try {
            val status = decoder.start(H264Decoder.Config(width = 64, height = 64))
            assertTrue(
                "expected hardware decoder initialization, got status=$status",
                status.hardware,
            )
            assertTrue("decoder identity missing", status.decoderName.isNotBlank())
        } finally {
            decoder.dispose()
        }
    }

    @Test
    fun decoderConsumesEncodedBitstream() {
        // 320x240 is the smallest resolution hardware encoders accept broadly.
        val encoded = encodeFrames(width = 320, height = 240, frames = 5)
        val decoder = H264Decoder(InstrumentationRegistry.getInstrumentation().targetContext)
        try {
            val status = decoder.start(H264Decoder.Config(width = 320, height = 240))
            assertTrue(status.hardware)
            val decoded = encoded.count { decoder.submit(it) }
            assertTrue("no frame decoded from the encoder bitstream", decoded > 0)
        } finally {
            decoder.dispose()
        }
    }

    @Test
    fun paddedDecoderOutputPreservesVisibleFrameSize() {
        val visibleWidth = 322
        val visibleHeight = 242
        val paddedWidth = 336
        val paddedHeight = 256
        val encoded = encodeFrames(width = paddedWidth, height = paddedHeight, frames = 5)
        val decoder = H264Decoder(InstrumentationRegistry.getInstrumentation().targetContext)
        try {
            decoder.start(H264Decoder.Config(width = visibleWidth, height = visibleHeight))
            var format: Pair<Int, Int>? = null
            for (frame in encoded) {
                decoder.submit(frame)
                format = decoder.drain() ?: format
            }
            assertEquals(Pair(visibleWidth, visibleHeight), format)
        } finally {
            decoder.dispose()
        }
    }

    @Test
    fun disposeIsIdempotentAndDropsRetainedBuffers() {
        val decoder = H264Decoder(InstrumentationRegistry.getInstrumentation().targetContext)
        decoder.start(H264Decoder.Config(width = 64, height = 64))
        decoder.dispose()
        decoder.dispose()
        assertEquals(0, decoder.retainedBufferCount())
    }
}
