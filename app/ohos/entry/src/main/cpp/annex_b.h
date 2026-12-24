#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

namespace fusion {

// One wire packet is an Annex B access unit. Keep all slices together and
// send parameter sets to AVCodec as a separate codec-data buffer.
struct AccessUnit {
    std::vector<uint8_t> config;
    std::vector<uint8_t> picture;
    bool sync = false;
    bool vcl = false;
};

inline size_t FindPrefix(const uint8_t *bytes, size_t size, size_t from)
{
    for (size_t i = from; i + 2 < size; ++i) {
        if (bytes[i] == 0 && bytes[i + 1] == 0 &&
            (bytes[i + 2] == 1 || (bytes[i + 2] == 0 && i + 3 < size && bytes[i + 3] == 1))) {
            return i;
        }
    }
    return size;
}

inline bool SplitAnnexB(const uint8_t *bytes, size_t size, bool hevc, AccessUnit &unit)
{
    if (!bytes || !size) return false;
    size_t start = FindPrefix(bytes, size, 0);
    for (size_t i = 0; i < start; ++i) {
        if (bytes[i] != 0) return false;
    }
    while (start < size) {
        const size_t header = start + (bytes[start + 2] == 1 ? 3 : 4);
        const size_t end = FindPrefix(bytes, size, header);
        if (end - header < (hevc ? 2u : 1u) || (bytes[header] & 0x80)) return false;
        const unsigned type = hevc ? ((bytes[header] >> 1) & 63) : (bytes[header] & 31);
        const bool config = hevc ? type >= 32 && type <= 34 : type == 7 || type == 8;
        unit.sync |= hevc ? type >= 16 && type <= 21 : type == 5;
        unit.vcl |= hevc ? type <= 31 : type >= 1 && type <= 5;
        auto &part = config ? unit.config : unit.picture;
        part.insert(part.end(), bytes + start, bytes + end);
        start = end;
    }
    if (!unit.vcl) unit.picture.clear();
    return unit.vcl || !unit.config.empty();
}

} // namespace fusion
