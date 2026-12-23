package com.fusion.desk.video

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AnnexBParserTest {
    private fun nal(type: Int, body: Byte = 0x11): ByteArray = byteArrayOf(type.toByte(), body)

    private fun startCode(bytes: ByteArray, four: Boolean = false): ByteArray {
        val prefix = if (four) byteArrayOf(0, 0, 0, 1) else byteArrayOf(0, 0, 1)
        return prefix + bytes
    }

    private fun types(unit: List<NalUnit>): List<Int> = unit.map { it.type }

    @Test
    fun accessUnitRoundTripPreservesThreeAndFourByteStartCodes() {
        val parser = AnnexBParser()
        val stream = startCode(nal(7)) + startCode(nal(8), four = true) + startCode(nal(5), four = true)
        val units = parser.feed(stream)
        assertEquals(1, units.size)
        assertTrue(stream.contentEquals(accessUnitBytes(units[0])))
    }

    @Test
    fun threeByteStartCodesSplitNals() {
        val parser = AnnexBParser()
        val stream = startCode(nal(7)) + startCode(nal(8))
        val units = parser.feed(stream)
        assertEquals(1, units.size)
        assertEquals(listOf(7, 8), types(units[0].nals))
        assertEquals(3, units[0].nals[0].startCodeLength)
    }

    @Test
    fun fourByteStartCodesSplitNals() {
        val parser = AnnexBParser()
        val stream = startCode(nal(7), four = true) + startCode(nal(8), four = true)
        val units = parser.feed(stream)
        assertEquals(1, units.size)
        assertEquals(4, units[0].nals[0].startCodeLength)
    }

    @Test
    fun configNalsAttachToFollowingAccessUnit() {
        val parser = AnnexBParser()
        val stream = startCode(nal(7)) + startCode(nal(8)) + startCode(nal(5))
        val units = parser.feed(stream)
        assertEquals(1, units.size)
        assertEquals(listOf(7, 8, 5), types(units[0].nals))
        assertTrue(units[0].hasKeyframe)
    }

    @Test
    fun vclNalWithZeroFirstSliceStartsNewAccessUnit() {
        val parser = AnnexBParser()
        // payload[1] with the top bit set encodes first_mb_in_slice == 0.
        val sliceA = byteArrayOf(0x65, 0x80.toByte(), 0x01)
        val sliceB = byteArrayOf(0x65, 0x80.toByte(), 0x02)
        val stream = startCode(nal(7)) + startCode(sliceA) + startCode(sliceB)
        val units = parser.feed(stream) + parser.flush()
        assertEquals(2, units.size)
        assertEquals(listOf(7, 5, 5), units.flatMap { types(it.nals) })
    }

    @Test
    fun nonZeroFirstSliceContinuesAccessUnit() {
        val parser = AnnexBParser()
        // Top bit clear encodes first_mb_in_slice > 0: same access unit.
        val sliceA = byteArrayOf(0x65, 0x80.toByte(), 0x01)
        val sliceB = byteArrayOf(0x65, 0x40.toByte(), 0x02)
        val stream = startCode(sliceA) + startCode(sliceB)
        val units = parser.feed(stream) + parser.flush()
        assertEquals(1, units.size)
        assertEquals(listOf(5, 5), types(units[0].nals))
    }

    @Test
    fun truncatedTailWithoutStartCodeIsHeldNotEmitted() {
        val parser = AnnexBParser()
        val stream = startCode(nal(5)) + byteArrayOf(0x00, 0x00)
        val units = parser.feed(stream)
        assertEquals(0, units.size)
        val flushed = parser.flush()
        assertEquals(1, flushed.size)
        assertEquals(listOf(5), types(flushed[0].nals))
    }

    @Test
    fun zeroLengthNalIsDropped() {
        val parser = AnnexBParser()
        val stream = startCode(nal(5)) + startCode(byteArrayOf()) + startCode(nal(8))
        val units = parser.feed(stream)
        assertEquals(1, units.size)
        assertEquals(listOf(5, 8), types(units[0].nals))
    }

    @Test
    fun bytesWithoutStartCodeAreIgnored() {
        val parser = AnnexBParser()
        val units = parser.feed(byteArrayOf(0x12, 0x34, 0x56, 0x78))
        assertEquals(0, units.size)
        assertEquals(0, parser.flush().size)
    }

    @Test
    fun identicalSpsDoesNotSignalConfigChange() {
        val parser = AnnexBParser()
        val sps = byteArrayOf(0x67.toByte(), 0x64.toByte(), 0x00.toByte(), 0x1f.toByte(), 0xac.toByte())
        val stream = startCode(sps) + startCode(nal(5))
        val units = parser.feed(stream)
        assertFalse(units[0].configChanged)
    }

    @Test
    fun changedSpsSignalsResolutionChange() {
        val parser = AnnexBParser()
        val spsA = byteArrayOf(0x67.toByte(), 0x64.toByte(), 0x00.toByte(), 0x1f.toByte(), 0xac.toByte())
        val spsB = byteArrayOf(0x67.toByte(), 0x64.toByte(), 0x00.toByte(), 0x28.toByte(), 0xac.toByte())
        val first = parser.feed(startCode(spsA) + startCode(nal(5)))
        val second = parser.feed(startCode(spsB) + startCode(nal(5)))
        assertFalse(first[0].configChanged)
        assertTrue(second[0].configChanged)
    }

    @Test
    fun resetClearsPendingState() {
        val parser = AnnexBParser()
        parser.feed(startCode(nal(5)) + byteArrayOf(0x00, 0x00))
        parser.reset()
        assertEquals(0, parser.flush().size)
        val units = parser.feed(startCode(nal(7)) + startCode(nal(5)))
        assertEquals(listOf(7, 5), types(units[0].nals))
    }
}

class AnnexBParserHevcTest {
    private fun hevcNal(type: Int, body: ByteArray = byteArrayOf(0x01)): ByteArray {
        val first = ((type shl 1) and 0x7E).toByte()
        return byteArrayOf(first, 0x01) + body
    }

    private fun startCode(bytes: ByteArray): ByteArray = byteArrayOf(0, 0, 1) + bytes

    private fun types(unit: List<NalUnit>): List<Int> = unit.map { it.type }

    @Test
    fun hevcParameterSetsAttachToFollowingAccessUnit() {
        val parser = AnnexBParser(hevc = true)
        val stream = startCode(hevcNal(32)) + startCode(hevcNal(33)) + startCode(hevcNal(34)) +
            startCode(hevcNal(19, byteArrayOf(0x80.toByte())))
        val units = parser.feed(stream)
        assertEquals(1, units.size)
        assertEquals(listOf(32, 33, 34, 19), types(units[0].nals))
        assertTrue(units[0].hasKeyframe)
    }

    @Test
    fun hevcFirstSliceFlagSplitsAccessUnits() {
        val parser = AnnexBParser(hevc = true)
        val sliceA = hevcNal(19, byteArrayOf(0x80.toByte(), 0x01))
        val sliceB = hevcNal(1, byteArrayOf(0x80.toByte(), 0x02))
        val stream = startCode(sliceA) + startCode(sliceB)
        val units = parser.feed(stream) + parser.flush()
        assertEquals(2, units.size)
        assertTrue(units[0].hasKeyframe)
        assertFalse(units[1].hasKeyframe)
    }

    @Test
    fun hevcCraCountsAsKeyframe() {
        val parser = AnnexBParser(hevc = true)
        val stream = startCode(hevcNal(21, byteArrayOf(0x80.toByte())))
        val units = parser.feed(stream)
        assertEquals(1, units.size)
        assertTrue(units[0].hasKeyframe)
    }

    @Test
    fun hevcSpsChangeMarksConfigChanged() {
        val parser = AnnexBParser(hevc = true)
        val spsA = hevcNal(33, byteArrayOf(0x11))
        val spsB = hevcNal(33, byteArrayOf(0x22))
        val first = parser.feed(startCode(spsA) + startCode(hevcNal(19, byteArrayOf(0x80.toByte()))))
        assertFalse(first[0].configChanged)
        val second = parser.feed(startCode(spsB) + startCode(hevcNal(19, byteArrayOf(0x80.toByte()))))
        assertTrue(second[0].configChanged)
    }

    @Test
    fun hevcTrailingNonVclStaysInAccessUnit() {
        val parser = AnnexBParser(hevc = true)
        val stream = startCode(hevcNal(19, byteArrayOf(0x80.toByte()))) + startCode(hevcNal(39))
        val units = parser.feed(stream)
        assertEquals(1, units.size)
        assertEquals(listOf(19, 39), types(units[0].nals))
    }
}
