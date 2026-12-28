#include "../../main/cpp/annex_b.h"
#include <cassert>
#include <initializer_list>

namespace {
using Bytes = std::vector<uint8_t>;

fusion::AccessUnit Parse(std::initializer_list<uint8_t> packet, bool hevc = false)
{
    fusion::AccessUnit unit;
    const bool parsed = fusion::SplitAnnexB(packet.begin(), packet.size(), hevc, unit);
    assert(parsed);
    return unit;
}
} // namespace

int main()
{
    // 3- and 4-byte prefixes, SEI, escaped zeros and multiple slices of one IDR.
    const auto avc = Parse({0,0,0,1,0x67,12, 0,0,1,0x68,34, 0,0,1,6,0,0,3,1,
                            0,0,0,1,0x65,55, 0,0,1,0x65,66});
    assert(avc.config == Bytes({0,0,0,1,0x67,12, 0,0,1,0x68,34}));
    assert(avc.picture == Bytes({0,0,1,6,0,0,3,1, 0,0,0,1,0x65,55, 0,0,1,0x65,66}));
    assert(avc.sync && avc.vcl);

    const auto hevc = Parse({0,0,1,64,1, 0,0,1,66,1, 0,0,0,1,68,1, 0,0,1,38,1,88}, true);
    assert(hevc.config.size() == 16);
    assert(hevc.picture == Bytes({0,0,1,38,1,88}));
    assert(hevc.sync && hevc.vcl);
    const auto delta = Parse({0,0,1,0x41,9});
    assert(!delta.sync && delta.config.empty() && delta.vcl);
    const auto params = Parse({0,0,0,0,1,0x67,12, 0,0,1,0x68,34});
    assert(!params.config.empty() && params.picture.empty());

    for (const auto &key : {avc, hevc}) {
        std::deque<fusion::AccessUnit> pending;
        assert(fusion::QueueAccessUnit(pending, key));
        assert(fusion::QueueAccessUnit(pending, delta));
        assert(fusion::QueueAccessUnit(pending, key));
        assert(pending.size() == 1 && pending.front().picture == key.picture);
        const auto partial = Parse({0,0,1,0x67,12, 0,0,1,0x65,99});
        assert(partial.sync && !partial.completeConfig);
        assert(fusion::QueueAccessUnit(pending, partial));
        assert(fusion::QueueAccessUnit(pending, delta));
        assert(fusion::QueueAccessUnit(pending, delta));
        assert(!fusion::QueueAccessUnit(pending, partial));
        assert(pending.size() == 4);
        assert(fusion::QueueAccessUnit(pending, key));
        assert(pending.size() == 1);
    }

    for (const auto &bad : std::vector<Bytes>{{}, {0,0}, {0,0,1}, {0,0,0,1}, {1,2,3,4},
           {9,0,0,1,0x65}, {0,0,1,0xff}, {0,0,1,0x65,0,0,1}, {0,0,1,6,99}}) {
        fusion::AccessUnit unit;
        assert(!fusion::SplitAnnexB(bad.data(), bad.size(), false, unit));
    }
    fusion::AccessUnit truncated;
    const Bytes header{0,0,1,38};
    assert(!fusion::SplitAnnexB(header.data(), header.size(), true, truncated));
}
