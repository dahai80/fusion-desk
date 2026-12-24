#pragma once

#include "annex_b.h"
#include <multimedia/player_framework/native_avcodec_videodecoder.h>
#include <native_window/external_window.h>

#include <atomic>
#include <condition_variable>
#include <deque>
#include <mutex>
#include <thread>

namespace fusion {

class Decoder final {
public:
    Decoder() = default;
    ~Decoder();
    Decoder(const Decoder &) = delete;
    Decoder &operator=(const Decoder &) = delete;

    bool Open(uint64_t surface, int width, int height, bool hevc);
    bool Submit(const uint8_t *bytes, size_t size);
    uint32_t Rendered() const { return rendered_.load(); }

private:
    struct Slot {
        uint32_t index;
        OH_AVBuffer *buffer;
    };

    static void OnInput(OH_AVCodec *, uint32_t, OH_AVBuffer *, void *);
    static void OnOutput(OH_AVCodec *, uint32_t, OH_AVBuffer *, void *);
    static void OnError(OH_AVCodec *, int32_t, void *);
    static void OnFormat(OH_AVCodec *, OH_AVFormat *, void *) {}
    void Run();
    bool Push(Slot slot, const std::vector<uint8_t> &data, bool config, bool sync);
    bool Render(Slot slot);
    void Fail(int32_t code);

    OH_AVCodec *codec_ = nullptr;
    OHNativeWindow *window_ = nullptr;
    bool started_ = false;
    bool hevc_ = false;
    std::atomic<uint32_t> rendered_{0};
    std::mutex mutex_;
    std::condition_variable ready_;
    std::deque<AccessUnit> pending_;
    std::deque<Slot> input_;
    std::deque<Slot> output_;
    bool stopped_ = false;
    std::thread worker_;
};

} // namespace fusion
