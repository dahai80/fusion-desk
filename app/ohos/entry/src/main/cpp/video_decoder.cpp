#include "video_decoder.h"

#include <hilog/log.h>
#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avcapability.h>
#include <multimedia/player_framework/native_avformat.h>
#include <chrono>
#include <cstring>

namespace fusion {
namespace {
constexpr uint32_t kDomain = 0x0000;
constexpr const char *kTag = "FusionVideo";
constexpr size_t kMaxPacketBytes = 8 * 1024 * 1024;
constexpr size_t kMaxFrames = 4;
} // namespace

bool Decoder::Open(uint64_t surface, int width, int height, bool hevc)
{
    if (!surface || width < 1 || height < 1 || width > 16384 || height > 16384) return false;
    hevc_ = hevc;
    const char *mime = hevc ? OH_AVCODEC_MIMETYPE_VIDEO_HEVC : OH_AVCODEC_MIMETYPE_VIDEO_AVC;
    auto *cap = OH_AVCodec_GetCapabilityByCategory(mime, false, HARDWARE);
    if (!cap || !OH_AVCapability_IsHardware(cap)) return false;
    const char *name = OH_AVCapability_GetName(cap);
    if (!name || OH_NativeWindow_CreateNativeWindowFromSurfaceId(surface, &window_) != 0 || !window_) return false;
    codec_ = OH_VideoDecoder_CreateByName(name);
    if (!codec_) return false;
    OH_AVCodecCallback callbacks{OnError, OnFormat, OnInput, OnOutput};
    if (OH_VideoDecoder_RegisterCallback(codec_, callbacks, this) != AV_ERR_OK) return false;
    auto *format = OH_AVFormat_CreateVideoFormat(mime, width, height);
    if (!format) return false;
    if (OH_AVCapability_IsFeatureSupported(cap, VIDEO_LOW_LATENCY)) {
        OH_AVFormat_SetIntValue(format, OH_MD_KEY_VIDEO_ENABLE_LOW_LATENCY, 1);
    }
    const auto status = OH_VideoDecoder_Configure(codec_, format);
    OH_AVFormat_Destroy(format);
    if (status != AV_ERR_OK || OH_VideoDecoder_SetSurface(codec_, window_) != AV_ERR_OK ||
        OH_VideoDecoder_Prepare(codec_) != AV_ERR_OK || OH_VideoDecoder_Start(codec_) != AV_ERR_OK) {
        return false;
    }
    started_ = true;
    worker_ = std::thread(&Decoder::Run, this);
    OH_LOG_Print(LOG_APP, LOG_INFO, kDomain, kTag, "Hardware decoder started %{public}dx%{public}d", width, height);
    return true;
}

Decoder::~Decoder()
{
    {
        std::lock_guard<std::mutex> lock(mutex_);
        stopped_ = true;
    }
    ready_.notify_one();
    // No codec call may race Stop. Keep callback state alive through Destroy.
    if (worker_.joinable()) worker_.join();
    if (started_) OH_VideoDecoder_Stop(codec_);
    if (codec_) OH_VideoDecoder_Destroy(codec_);
    if (window_) OH_NativeWindow_DestroyNativeWindow(window_);
}

void Decoder::Fail(int32_t code)
{
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (stopped_) return;
        stopped_ = true;
    }
    ready_.notify_one();
    OH_LOG_Print(LOG_APP, LOG_ERROR, kDomain, kTag, "Decoder error %{public}d", code);
}

void Decoder::OnError(OH_AVCodec *, int32_t code, void *ctx)
{
    static_cast<Decoder *>(ctx)->Fail(code);
}

void Decoder::OnInput(OH_AVCodec *, uint32_t index, OH_AVBuffer *buffer, void *ctx)
{
    auto &self = *static_cast<Decoder *>(ctx);
    std::lock_guard<std::mutex> lock(self.mutex_);
    if (self.stopped_) return;
    self.input_.push_back({index, buffer});
    self.ready_.notify_one();
}

void Decoder::OnOutput(OH_AVCodec *, uint32_t index, OH_AVBuffer *buffer, void *ctx)
{
    auto &self = *static_cast<Decoder *>(ctx);
    std::lock_guard<std::mutex> lock(self.mutex_);
    if (self.stopped_) return;
    self.output_.push_back({index, buffer});
    self.ready_.notify_one();
}

bool Decoder::Submit(const uint8_t *bytes, size_t size)
{
    AccessUnit unit;
    if (size > kMaxPacketBytes || !SplitAnnexB(bytes, size, hevc_, unit)) return false;
    std::lock_guard<std::mutex> lock(mutex_);
    if (stopped_) return false;
    if (pending_.size() >= kMaxFrames) {
        // Only a self-contained random access picture can supersede queued references.
        if (!unit.sync || unit.config.empty()) return false;
        pending_.clear();
    }
    pending_.push_back(std::move(unit));
    ready_.notify_one();
    return true;
}

void Decoder::Run()
{
    std::unique_lock<std::mutex> lock(mutex_);
    for (;;) {
        ready_.wait(lock, [this] {
            return stopped_ || !output_.empty() || (!input_.empty() && !pending_.empty());
        });
        if (stopped_) return;
        // Codec callbacks may fire inline. Never hold the queue mutex during a codec call.
        if (!output_.empty()) {
            const Slot slot = output_.front();
            output_.pop_front();
            lock.unlock();
            if (!Render(slot)) return Fail(-1);
        } else {
            const Slot slot = input_.front();
            input_.pop_front();
            auto &unit = pending_.front();
            const bool config = !unit.config.empty();
            const bool sync = unit.sync;
            std::vector<uint8_t> data;
            data.swap(config ? unit.config : unit.picture);
            if (unit.picture.empty()) pending_.pop_front();
            lock.unlock();
            if (!Push(slot, data, config, sync)) return Fail(-2);
        }
        lock.lock();
    }
}

bool Decoder::Push(Slot slot, const std::vector<uint8_t> &data, bool config, bool sync)
{
    if (!slot.buffer) return false;
    auto *out = OH_AVBuffer_GetAddr(slot.buffer);
    const int32_t capacity = OH_AVBuffer_GetCapacity(slot.buffer);
    if (!out || capacity <= 0 || data.size() > static_cast<size_t>(capacity)) return false;
    std::memcpy(out, data.data(), data.size());
    const auto now = std::chrono::steady_clock::now().time_since_epoch();
    const auto pts = std::chrono::duration_cast<std::chrono::microseconds>(now).count();
    const uint32_t flags = config ? AVCODEC_BUFFER_FLAGS_CODEC_DATA :
        (sync ? AVCODEC_BUFFER_FLAGS_SYNC_FRAME : AVCODEC_BUFFER_FLAGS_NONE);
    const OH_AVCodecBufferAttr attr{pts, static_cast<int32_t>(data.size()), 0, flags};
    return OH_AVBuffer_SetBufferAttr(slot.buffer, &attr) == AV_ERR_OK &&
           OH_VideoDecoder_PushInputBuffer(codec_, slot.index) == AV_ERR_OK;
}

bool Decoder::Render(Slot slot)
{
    OH_AVCodecBufferAttr attr{};
    if (!slot.buffer || OH_AVBuffer_GetBufferAttr(slot.buffer, &attr) != AV_ERR_OK ||
        (attr.flags & (AVCODEC_BUFFER_FLAGS_EOS | AVCODEC_BUFFER_FLAGS_CODEC_DATA))) {
        return OH_VideoDecoder_FreeOutputBuffer(codec_, slot.index) == AV_ERR_OK;
    }
    if (OH_VideoDecoder_RenderOutputBuffer(codec_, slot.index) != AV_ERR_OK) return false;
    if (++rendered_ == 1) {
        OH_LOG_Print(LOG_APP, LOG_INFO, kDomain, kTag, "First frame submitted to the Flutter surface");
    }
    return true;
}

} // namespace fusion
