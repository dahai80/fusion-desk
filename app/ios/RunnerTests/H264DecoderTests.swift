import XCTest
@testable import Runner

final class H264DecoderTests: XCTestCase {
    // Real x264 baseline SPS/PPS for 64x64 (generated with ffmpeg, Task 1 fixture class).
    private let sps = Data([0x67, 0x42, 0xc0, 0x0a, 0xd9, 0x04, 0x26, 0xc0, 0x44, 0x00, 0x00, 0x03, 0x00, 0x04, 0x00, 0x00, 0x03, 0x00, 0x50, 0x3c, 0x48, 0x99, 0x20])
    private let pps = Data([0x68, 0xcb, 0x83, 0xcb, 0x20])

    func testLengthPrefixPrependsFourByteBigEndianLength() {
        let payload = Data([0x65, 0x88, 0x84, 0x21, 0xa0])
        let sample = H264Decoder.lengthPrefixedSample(from: payload)
        XCTAssertEqual(Array(sample), [0x00, 0x00, 0x00, 0x05, 0x65, 0x88, 0x84, 0x21, 0xa0])
    }

    func testFormatDescriptionCreatedFromSpsAndPps() throws {
        let format = try H264Decoder.makeFormatDescription(sps: sps, pps: pps)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(format), kCMVideoCodecType_H264)
        let dims = CMVideoFormatDescriptionGetDimensions(format)
        XCTAssertEqual(dims.width, 64)
        XCTAssertEqual(dims.height, 64)
    }

    func testFormatDescriptionChangesWithSps() throws {
        let first = try H264Decoder.makeFormatDescription(sps: sps, pps: pps)
        // 640x640 SPS: level/geometry bits differ, description must differ.
        let changed = Data([0x67, 0x42, 0xc0, 0x1e, 0xd9, 0x04, 0x26, 0xc0, 0x44, 0x00, 0x00, 0x03, 0x00, 0x04, 0x00, 0x00, 0x03, 0x00, 0x50, 0x3c, 0x48, 0x99, 0x20])
        let second = try H264Decoder.makeFormatDescription(sps: changed, pps: pps)
        XCTAssertFalse(CMFormatDescriptionEqual(first, otherFormatDescription: second))
    }

    func testFormatDescriptionRejectsEmptyParameterSets() {
        XCTAssertThrowsError(try H264Decoder.makeFormatDescription(sps: Data(), pps: pps))
    }
}
