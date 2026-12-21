import Foundation
import Testing

@testable import Runner

struct AnnexBParserTests {
    func nal(_ type: Int, body: UInt8 = 0x11) -> Data {
        Data([UInt8(type), body])
    }

    func startCode(_ payload: Data, four: Bool = false) -> Data {
        four ? Data([0x00, 0x00, 0x00, 0x01]) + payload : Data([0x00, 0x00, 0x01]) + payload
    }

    func types(_ unit: [NalUnit]) -> [Int] {
        unit.map(\.type)
    }

    @Test func threeByteStartCodesSplitNals() {
        let parser = AnnexBParser()
        let stream = startCode(nal(7)) + startCode(nal(8))
        let units = parser.feed(stream)
        #expect(units.count == 1)
        #expect(types(units[0].nals) == [7, 8])
        #expect(units[0].nals[0].startCodeLength == 3)
    }

    @Test func fourByteStartCodesSplitNals() {
        let parser = AnnexBParser()
        let stream = startCode(nal(7), four: true) + startCode(nal(8), four: true)
        let units = parser.feed(stream)
        #expect(units.count == 1)
        #expect(units[0].nals[0].startCodeLength == 4)
    }

    @Test func configNalsAttachToFollowingAccessUnit() {
        let parser = AnnexBParser()
        let stream = startCode(nal(7)) + startCode(nal(8)) + startCode(nal(5))
        let units = parser.feed(stream)
        #expect(units.count == 1)
        #expect(types(units[0].nals) == [7, 8, 5])
        #expect(units[0].hasKeyframe)
    }

    @Test func vclNalWithZeroFirstSliceStartsNewAccessUnit() {
        let parser = AnnexBParser()
        // payload[1] with the top bit set encodes first_mb_in_slice == 0.
        let sliceA = Data([0x65, 0x80, 0x01])
        let sliceB = Data([0x65, 0x80, 0x02])
        let stream = startCode(nal(7)) + startCode(sliceA) + startCode(sliceB)
        let units = parser.feed(stream) + parser.flush()
        #expect(units.count == 2)
        #expect(units.flatMap { types($0.nals) } == [7, 5, 5])
    }

    @Test func nonZeroFirstSliceContinuesAccessUnit() {
        let parser = AnnexBParser()
        // Top bit clear encodes first_mb_in_slice > 0: same access unit.
        let sliceA = Data([0x65, 0x80, 0x01])
        let sliceB = Data([0x65, 0x40, 0x02])
        let stream = startCode(sliceA) + startCode(sliceB)
        let units = parser.feed(stream) + parser.flush()
        #expect(units.count == 1)
        #expect(types(units[0].nals) == [5, 5])
    }

    @Test func truncatedTailWithoutStartCodeIsHeldNotEmitted() {
        let parser = AnnexBParser()
        let stream = startCode(nal(5)) + Data([0x00, 0x00])
        let units = parser.feed(stream)
        #expect(units.isEmpty)
        let flushed = parser.flush()
        #expect(flushed.count == 1)
        #expect(types(flushed[0].nals) == [5])
    }

    @Test func zeroLengthNalIsDropped() {
        let parser = AnnexBParser()
        let stream = startCode(nal(5)) + startCode(Data()) + startCode(nal(8))
        let units = parser.feed(stream)
        #expect(units.count == 1)
        #expect(types(units[0].nals) == [5, 8])
    }

    @Test func bytesWithoutStartCodeAreIgnored() {
        let parser = AnnexBParser()
        let units = parser.feed(Data([0x12, 0x34, 0x56, 0x78]))
        #expect(units.isEmpty)
        #expect(parser.flush().isEmpty)
    }

    @Test func identicalSpsDoesNotSignalConfigChange() {
        let parser = AnnexBParser()
        let sps = Data([0x67, 0x64, 0x00, 0x1f, 0xac])
        let stream = startCode(sps) + startCode(nal(5))
        let units = parser.feed(stream)
        #expect(!units[0].configChanged)
    }

    @Test func changedSpsSignalsResolutionChange() {
        let parser = AnnexBParser()
        let spsA = Data([0x67, 0x64, 0x00, 0x1f, 0xac])
        let spsB = Data([0x67, 0x64, 0x00, 0x28, 0xac])
        let first = parser.feed(startCode(spsA) + startCode(nal(5)))
        let second = parser.feed(startCode(spsB) + startCode(nal(5)))
        #expect(!first[0].configChanged)
        #expect(second[0].configChanged)
    }

    @Test func resetClearsPendingState() {
        let parser = AnnexBParser()
        _ = parser.feed(startCode(nal(5)) + Data([0x00, 0x00]))
        parser.reset()
        #expect(parser.flush().isEmpty)
        let units = parser.feed(startCode(nal(7)) + startCode(nal(5)))
        #expect(types(units[0].nals) == [7, 5])
    }
}
