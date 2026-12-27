package com.fusion.desk.video

import android.content.Context
import android.media.MediaCodec
import android.media.MediaFormat
import android.util.Log
import java.nio.BufferOverflowException

/**
 * One Annex-B NAL unit. [startCodeLength] records whether the producer used
 * a three- or four-byte start code so the byte stream can be re-emitted
 * byte-for-byte when queued into the codec.
 */
data class NalUnit(val type: Int, val startCodeLength: Int, val data: ByteArray)

/**
 * One access unit: the leading parameter/SEI NALs plus its VCL slices.
 * [configChanged] is true when this access unit carries an SPS whose bytes
 * differ from the previous SPS, which is how resolution changes surface.
 */
data class AccessUnit(
    val nals: List<NalUnit>,
    val hasKeyframe: Boolean,
    val configChanged: Boolean,
)

/**
 * Splits an Annex-B H.264 byte stream into access units.
 *
 * Rules: three- and four-byte start codes both split NAL units; zero-length
 * NAL units are dropped; bytes that never form a start code are ignored; a
 * trailing incomplete start code (or a start code with no body yet) is held
 * in a carry buffer for the next feed; a new access unit begins at a VCL
 * NAL unit whose first_mb_in_slice is zero (top bit of the slice header
 * byte set). Leading SPS/PPS/SEI/AUD NAL units attach to the following
 * access unit. A feed returns completed access units only when the input
 * ended cleanly; trailing partial start-code bytes hold the pending access
 * unit back so it can be finished on the next call.
 */
internal fun accessUnitBytes(unit: AccessUnit): ByteArray {
    var size = 0
    for (nal in unit.nals) size += nal.startCodeLength + nal.data.size
    val out = ByteArray(size)
    var offset = 0
    for (nal in unit.nals) {
        out[offset] = 0
        out[offset + 1] = 0
        offset += 2
        if (nal.startCodeLength == 4) out[offset++] = 0
        out[offset++] = 1
        nal.data.copyInto(out, offset)
        offset += nal.data.size
    }
    return out
}

class AnnexBParser(private val hevc: Boolean = false) {
    private val pendingLeading = mutableListOf<NalUnit>()
    private val pendingTrailing = mutableListOf<NalUnit>()
    private val pendingSlices = mutableListOf<NalUnit>()
    private var pendingKeyframe = false
    private var pendingConfigChanged = false
    private var lastSps: ByteArray? = null
    private var carry: ByteArray = ByteArray(0)

    fun reset() {
        pendingLeading.clear()
        pendingTrailing.clear()
        pendingSlices.clear()
        pendingKeyframe = false
        pendingConfigChanged = false
        lastSps = null
        carry = ByteArray(0)
    }

    /**
     * Feeds bytes and returns every access unit completed by this input.
     * Incomplete start codes are retained for the next call.
     */
    fun feed(input: ByteArray): List<AccessUnit> {
        val combined = if (carry.isEmpty()) input else carry + input
        carry = ByteArray(0)
        val completed = mutableListOf<AccessUnit>()
        var index = 0
        var nalStart = -1
        var nalStartCodeLength = 0
        var lastStartCodeStart = -1
        while (index < combined.size) {
            val startCode = matchStartCode(combined, index)
            if (startCode > 0) {
                if (nalStart >= 0) {
                    val unit = buildNal(combined, nalStart, index, nalStartCodeLength)
                    if (unit != null) consume(unit)?.let { completed.add(it) }
                }
                lastStartCodeStart = index
                nalStart = index + startCode
                nalStartCodeLength = startCode
                index += startCode
            } else {
                index++
            }
        }
        var dirty = false
        if (nalStart >= combined.size && lastStartCodeStart >= 0) {
            // The stream ended right after a start code: hold its bytes.
            carry = combined.copyOfRange(lastStartCodeStart, combined.size)
            dirty = true
        } else {
            var end = combined.size
            var zeros = 0
            while (end > 0 && combined[end - 1] == 0.toByte() && zeros < 3) {
                end--
                zeros++
            }
            if (zeros > 0 && nalStart >= 0) {
                // Trailing zeros may be the prefix of the next start code.
                carry = combined.copyOfRange(end, combined.size)
                dirty = true
            }
            if (nalStart in 0 until end) {
                val unit = buildNal(combined, nalStart, end, nalStartCodeLength)
                if (unit != null) consume(unit)?.let { completed.add(it) }
            }
        }
        if (!dirty) {
            assembleAccessUnit()?.let { completed.add(it) }
            if (completed.isEmpty() && pendingLeading.isNotEmpty()) {
                completed.add(
                    AccessUnit(
                        nals = pendingLeading.toList(),
                        hasKeyframe = false,
                        configChanged = false,
                    ),
                )
                pendingLeading.clear()
            }
        }
        return completed
    }

    /** Emits the access unit still being assembled, dropping trailing garbage. */
    fun flush(): List<AccessUnit> {
        val pending = assembleAccessUnit() ?: return emptyList()
        return listOf(pending)
    }

    private fun matchStartCode(input: ByteArray, index: Int): Int {
        if (input[index] != 0.toByte()) return 0
        if (index + 2 < input.size && input[index + 1] == 0.toByte() && input[index + 2] == 1.toByte()) {
            return 3
        }
        if (index + 3 < input.size && input[index + 1] == 0.toByte() &&
            input[index + 2] == 0.toByte() && input[index + 3] == 1.toByte()
        ) {
            return 4
        }
        return 0
    }

    private fun nalType(data: ByteArray): Int {
        return if (hevc) {
            if (data.isEmpty()) -1 else (data[0].toInt() shr 1) and 0x3F
        } else {
            if (data.isEmpty()) -1 else data[0].toInt() and 0x1F
        }
    }

    private fun isVcl(type: Int): Boolean {
        return if (hevc) type in 0..31 else type in 1..5
    }

    private fun isKeyframeNal(type: Int): Boolean {
        return if (hevc) type in 16..21 else type == 5
    }

    private fun hasFirstSliceFlag(data: ByteArray): Boolean {
        // H.264: first_mb_in_slice is the top bit of the first payload byte.
        // H.265: the two-byte NAL header precedes the slice header, so the
        // first_slice_segment_in_pic_flag is the top bit of the third byte.
        val index = if (hevc) 2 else 1
        return data.size > index && (data[index].toInt() and 0x80) != 0
    }

    private fun isParameterSet(type: Int): Boolean {
        return if (hevc) type == 33 else type == 7
    }

    private fun buildNal(
        input: ByteArray,
        start: Int,
        end: Int,
        startCodeLength: Int,
    ): NalUnit? {
        if (end <= start) return null
        val data = input.copyOfRange(start, end)
        return NalUnit(type = nalType(data), startCodeLength = startCodeLength, data = data)
    }

    private fun consume(unit: NalUnit): AccessUnit? {
        if (isVcl(unit.type)) {
            val firstSlice = hasFirstSliceFlag(unit.data)
            if (firstSlice && pendingSlices.isNotEmpty()) {
                val finished = assembleAccessUnit()
                startAccessUnit(unit)
                return finished
            }
            if (pendingSlices.isEmpty()) {
                startAccessUnit(unit)
            } else {
                pendingSlices.add(unit)
                pendingKeyframe = pendingKeyframe || isKeyframeNal(unit.type)
            }
            return null
        }
        if (isParameterSet(unit.type)) {
            val changed = lastSps != null && !lastSps!!.contentEquals(unit.data)
            lastSps = unit.data.copyOf()
            if (changed) pendingConfigChanged = true
        }
        if (pendingSlices.isEmpty()) {
            pendingLeading.add(unit)
        } else {
            // A non-VCL unit after the first slice is trailing data of the
            // current access unit, not configuration for the next one.
            pendingTrailing.add(unit)
        }
        return null
    }

    private fun startAccessUnit(unit: NalUnit) {
        pendingSlices.add(unit)
        pendingKeyframe = isKeyframeNal(unit.type)
    }

    private fun assembleAccessUnit(): AccessUnit? {
        if (pendingSlices.isEmpty()) {
            return null
        }
        val unit = AccessUnit(
            nals = pendingLeading.toList() + pendingSlices.toList() + pendingTrailing.toList(),
            hasKeyframe = pendingKeyframe,
            configChanged = pendingConfigChanged,
        )
        pendingLeading.clear()
        pendingTrailing.clear()
        pendingSlices.clear()
        pendingKeyframe = false
        pendingConfigChanged = false
        return unit
    }
}

/**
 * Hardware H.264 decoder rendering into a SurfaceTexture-backed surface.
 * Software fallback is never configured; if no hardware decoder accepts the
 * configuration the start call fails visibly.
 */
class H264Decoder(private val context: Context) {
    data class Config(val width: Int, val height: Int, val hevc: Boolean = false)

    data class StartStatus(val hardware: Boolean, val decoderName: String)

    private var codec: MediaCodec? = null
    private var retained = 0
    private var submittedAccessUnits = 0L
    private var lastInputBytes = 0
    private var rejectedAccessUnits = 0L
    private var outputBuffers = 0L
    private var renderedFrames = 0L
    var hasRenderedFrame = false
        private set
    private var formatWidth = 0
    private var formatHeight = 0

    fun start(config: Config, surface: android.view.Surface? = null): StartStatus {
        disposeCodec()
        val mime = if (config.hevc) MediaFormat.MIMETYPE_VIDEO_HEVC else MediaFormat.MIMETYPE_VIDEO_AVC
        val format = MediaFormat.createVideoFormat(mime, config.width, config.height)
        var candidates = android.media.MediaCodecList(android.media.MediaCodecList.REGULAR_CODECS).codecInfos
            .filter { info -> !info.isEncoder && info.supportedTypes.contains(mime) }
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.Q) {
            // Software-only decoding is a visible failure, never a fallback.
            candidates = candidates.filter { !it.isSoftwareOnly }
        } else {
            Log.w(tag, "software-only detection unavailable below API 29; accepting first decoder")
        }
        val chosen = candidates.firstOrNull()
            ?: throw IllegalStateException("no hardware H.264 decoder available on this device")
        val mediaCodec = MediaCodec.createByCodecName(chosen.name)
        mediaCodec.configure(format, surface, null, 0)
        hasRenderedFrame = false
        mediaCodec.setOnFrameRenderedListener({ current, _, _ ->
            if (codec === current) hasRenderedFrame = true
        }, android.os.Handler(android.os.Looper.getMainLooper()))
        mediaCodec.start()
        codec = mediaCodec
        formatWidth = config.width
        formatHeight = config.height
        Log.i(tag, "hardware decoder started name=" + chosen.name + " hevc=" + config.hevc)
        return StartStatus(hardware = true, decoderName = chosen.name)
    }

    /**
     * Submits one Annex-B access unit. Returns false when the codec rejected
     * the input; the Dart controller turns that into a keyframe request, so
     * no content-derived detail belongs in the diagnostic.
     */
    fun submit(accessUnit: ByteArray): Boolean {
        val mediaCodec = codec ?: run {
            rejectedAccessUnits++
            return false
        }
        return try {
            val index = mediaCodec.dequeueInputBuffer(10_000)
            if (index < 0) {
                retained++
                rejectedAccessUnits++
                false
            } else {
                val buffer = mediaCodec.getInputBuffer(index)!!
                buffer.clear()
                buffer.put(accessUnit)
                mediaCodec.queueInputBuffer(index, 0, accessUnit.size, monotonicTimestampUs(), 0)
                submittedAccessUnits++
                lastInputBytes = accessUnit.size
                true
            }
        } catch (error: IllegalStateException) {
            rejectedAccessUnits++
            Log.w(tag, "decoder rejected input while active")
            false
        } catch (error: BufferOverflowException) {
            rejectedAccessUnits++
            Log.w(tag, "decoder input buffer too small for submitted frame")
            false
        }
    }

    /** Drains decoded output to the configured surface. Returns format changes. */
    fun drain(): Pair<Int, Int>? {
        val mediaCodec = codec ?: return null
        val info = MediaCodec.BufferInfo()
        var format: MediaFormat? = null
        while (true) {
            val index = mediaCodec.dequeueOutputBuffer(info, 0)
            when {
                index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    format = mediaCodec.outputFormat
                }
                index >= 0 -> {
                    outputBuffers++
                    mediaCodec.releaseOutputBuffer(index, true)
                    renderedFrames++
                    if (renderedFrames == 1L || renderedFrames % 120L == 0L) {
                        Log.i(
                            tag,
                            "decoder progress input=$submittedAccessUnits rejected=$rejectedAccessUnits " +
                                "output=$outputBuffers rendered=$renderedFrames",
                        )
                    }
                }
                else -> break
            }
        }
        if (format != null) {
            formatWidth = format.getInteger(MediaFormat.KEY_WIDTH)
            formatHeight = format.getInteger(MediaFormat.KEY_HEIGHT)
            Log.i(tag, "decoder output format width=$formatWidth height=$formatHeight")
            return Pair(formatWidth, formatHeight)
        }
        if (submittedAccessUnits == 1L) {
            Log.i(tag, "first access unit accepted bytes=$lastInputBytes")
        }
        return null
    }

    fun retainedBufferCount(): Int = retained

    fun dispose() {
        disposeCodec()
        Log.i(tag, "decoder disposed")
    }

    private fun disposeCodec() {
        codec?.let { current ->
            try {
                current.stop()
            } catch (error: IllegalStateException) {
                Log.w(tag, "decoder already stopped")
            }
            current.release()
        }
        codec = null
        retained = 0
    }

    private fun monotonicTimestampUs(): Long = android.os.SystemClock.elapsedRealtimeNanos() / 1_000

    private companion object {
        const val tag = "H264Decoder"
    }
}
