import Foundation

/// One Annex-B NAL unit. `startCodeLength` records whether the producer used
/// a three- or four-byte start code so the byte stream can be re-emitted
/// byte-for-byte when handed to the decoder.
struct NalUnit {
    let type: Int
    let startCodeLength: Int
    let data: Data
}

/// One access unit: the leading parameter/SEI NALs plus its VCL slices.
/// `configChanged` is true when this access unit carries an SPS whose bytes
/// differ from the previous SPS, which is how resolution changes surface.
struct AccessUnit {
    let nals: [NalUnit]
    let hasKeyframe: Bool
    let configChanged: Bool
}

/// Splits an Annex-B H.264 byte stream into access units.
///
/// Rules: three- and four-byte start codes both split NAL units; zero-length
/// NAL units are dropped; bytes that never form a start code are ignored; a
/// trailing incomplete start code (or a start code with no body yet) is held
/// in a carry buffer for the next feed; a new access unit begins at a VCL
/// NAL unit whose first_mb_in_slice is zero (top bit of the slice header
/// byte set). Leading SPS/PPS/SEI/AUD NAL units attach to the following
/// access unit; non-VCL units after the first slice are trailing data of the
/// current access unit. A feed returns completed access units only when the
/// input ended cleanly.
final class AnnexBParser {
    init(hevc: Bool = false) {
        self.hevc = hevc
    }

    private let hevc: Bool
    private var pendingLeading: [NalUnit] = []
    private var pendingTrailing: [NalUnit] = []
    private var pendingSlices: [NalUnit] = []
    private var pendingKeyframe = false
    private var pendingConfigChanged = false
    private var lastSps: Data?
    private var carry = Data()

    func reset() {
        pendingLeading.removeAll()
        pendingTrailing.removeAll()
        pendingSlices.removeAll()
        pendingKeyframe = false
        pendingConfigChanged = false
        lastSps = nil
        carry.removeAll()
    }

    /// Feeds bytes and returns every access unit completed by this input.
    /// Incomplete start codes are retained for the next call.
    func feed(_ input: Data) -> [AccessUnit] {
        var combined = Data()
        if carry.isEmpty {
            combined = input.startIndex == 0 ? input : Data(input)
        } else {
            combined = carry + input
        }
        carry.removeAll()

        var completed: [AccessUnit] = []
        var nalStart = -1
        var nalStartCodeLength = 0
        var lastStartCodeStart = -1
        // Search the contiguous bytes once. Repeated Foundation Data
        // subscripting per payload byte is expensive for large IDRs.
        combined.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var i = 2
            while i < bytes.count {
                defer { i += 1 }
                guard bytes[i] == 1, bytes[i - 1] == 0, bytes[i - 2] == 0 else { continue }
                let length = i >= 3 && bytes[i - 3] == 0 ? 4 : 3
                let start = i + 1 - length
                if nalStart >= 0,
                   let unit = buildNal(combined, nalStart, start, nalStartCodeLength),
                   let finished = consume(unit) {
                    completed.append(finished)
                }
                lastStartCodeStart = start
                nalStart = i + 1
                nalStartCodeLength = length
            }
        }

        var dirty = false
        if nalStart >= combined.count && lastStartCodeStart >= 0 {
            // The stream ended right after a start code: hold its bytes.
            carry = combined.subdata(in: lastStartCodeStart..<combined.count)
            dirty = true
        } else {
            var end = combined.count
            var zeros = 0
            while end > 0 && combined[end - 1] == 0x00 && zeros < 3 {
                end -= 1
                zeros += 1
            }
            if zeros > 0 && nalStart >= 0 {
                // Trailing zeros may be the prefix of the next start code.
                carry = combined.subdata(in: end..<combined.count)
                dirty = true
            }
            if nalStart >= 0 && nalStart < end {
                if let unit = buildNal(combined, nalStart, end, nalStartCodeLength) {
                    if let finished = consume(unit) {
                        completed.append(finished)
                    }
                }
            }
        }

        if !dirty {
            if let unit = assembleAccessUnit() {
                completed.append(unit)
            } else if completed.isEmpty && !pendingLeading.isEmpty {
                completed.append(AccessUnit(nals: pendingLeading, hasKeyframe: false, configChanged: false))
                pendingLeading.removeAll()
            }
        }
        return completed
    }

    /// Emits the access unit still being assembled, dropping trailing garbage.
    func flush() -> [AccessUnit] {
        guard let unit = assembleAccessUnit() else { return [] }
        return [unit]
    }

    private func buildNal(_ input: Data, _ start: Int, _ end: Int, _ startCodeLength: Int) -> NalUnit? {
        guard end > start else { return nil }
        let data = input.subdata(in: start..<end)
        let type = hevc ? (Int(data[0]) >> 1) & 0x3F : Int(data[0]) & 0x1F
        return NalUnit(type: type, startCodeLength: startCodeLength, data: data)
    }

    private var vclRange: ClosedRange<Int> { hevc ? 0...31 : 1...5 }

    private var keyframeTypes: ClosedRange<Int> { hevc ? 16...21 : 5...5 }

    /// H.264: first_mb_in_slice is the top bit of the first payload byte.
    /// H.265: the two-byte NAL header precedes the slice header, so the
    /// first_slice_segment_in_pic_flag is the top bit of the third byte.
    private func hasFirstSliceFlag(_ data: Data) -> Bool {
        let index = hevc ? 2 : 1
        return data.count > index && (data[index] & 0x80) != 0
    }

    private var parameterSetType: Int { hevc ? 33 : 7 }

    private func consume(_ unit: NalUnit) -> AccessUnit? {
        if vclRange.contains(unit.type) {
            let firstSlice = hasFirstSliceFlag(unit.data)
            if firstSlice && !pendingSlices.isEmpty {
                let finished = assembleAccessUnit()
                startAccessUnit(unit)
                return finished
            }
            if pendingSlices.isEmpty {
                startAccessUnit(unit)
            } else {
                pendingSlices.append(unit)
                pendingKeyframe = pendingKeyframe || keyframeTypes.contains(unit.type)
            }
            return nil
        }
        if unit.type == parameterSetType {
            let changed = lastSps != nil && lastSps != unit.data
            lastSps = unit.data
            if changed {
                pendingConfigChanged = true
            }
        }
        if pendingSlices.isEmpty {
            pendingLeading.append(unit)
        } else {
            // A non-VCL unit after the first slice is trailing data of the
            // current access unit, not configuration for the next one.
            pendingTrailing.append(unit)
        }
        return nil
    }

    private func startAccessUnit(_ unit: NalUnit) {
        pendingSlices.append(unit)
        pendingKeyframe = keyframeTypes.contains(unit.type)
    }

    private func assembleAccessUnit() -> AccessUnit? {
        guard !pendingSlices.isEmpty else { return nil }
        let unit = AccessUnit(
            nals: pendingLeading + pendingSlices + pendingTrailing,
            hasKeyframe: pendingKeyframe,
            configChanged: pendingConfigChanged,
        )
        pendingLeading.removeAll()
        pendingTrailing.removeAll()
        pendingSlices.removeAll()
        pendingKeyframe = false
        pendingConfigChanged = false
        return unit
    }
}
