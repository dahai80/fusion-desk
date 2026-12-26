#include "video_decoder.h"
#include <napi/native_api.h>
#include <memory>

namespace {

napi_value Null(napi_env env)
{
    napi_value result = nullptr;
    napi_get_null(env, &result);
    return result;
}

// The wrapper lives until GC. Explicit close releases only its payload, so
// repeated close and late frame queries cannot touch a destroyed decoder.
using DecoderHandle = std::unique_ptr<fusion::Decoder>;

fusion::Decoder *GetDecoder(napi_env env, napi_value handle)
{
    void *ptr = nullptr;
    if (napi_unwrap(env, handle, &ptr) != napi_ok || !ptr) return nullptr;
    return static_cast<DecoderHandle *>(ptr)->get();
}

void Finalize(napi_env, void *ptr, void *)
{
    delete static_cast<DecoderHandle *>(ptr);
}

napi_value Open(napi_env env, napi_callback_info info)
{
    size_t count = 4;
    napi_value args[4]{};
    int64_t surface = 0;
    int32_t width = 0, height = 0;
    bool hevc = false;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) != napi_ok || count != 4 ||
        napi_get_value_int64(env, args[0], &surface) != napi_ok || surface <= 0 ||
        napi_get_value_int32(env, args[1], &width) != napi_ok ||
        napi_get_value_int32(env, args[2], &height) != napi_ok ||
        napi_get_value_bool(env, args[3], &hevc) != napi_ok) {
        return Null(env);
    }
    auto decoder = std::make_unique<DecoderHandle>(std::make_unique<fusion::Decoder>());
    napi_value handle = nullptr;
    if (!(*decoder)->Open(static_cast<uint64_t>(surface), width, height, hevc) ||
        napi_create_object(env, &handle) != napi_ok ||
        napi_wrap(env, handle, decoder.get(), Finalize, nullptr, nullptr) != napi_ok) {
        return Null(env);
    }
    decoder.release();
    return handle;
}

napi_value Submit(napi_env env, napi_callback_info info)
{
    size_t count = 2;
    napi_value args[2]{};
    fusion::Decoder *decoder = nullptr;
    void *data = nullptr;
    size_t size = 0;
    napi_typedarray_type type{};
    const bool accepted = napi_get_cb_info(env, info, &count, args, nullptr, nullptr) == napi_ok && count == 2 &&
        (decoder = GetDecoder(env, args[0])) != nullptr &&
        napi_get_typedarray_info(env, args[1], &type, &size, &data, nullptr, nullptr) == napi_ok &&
        type == napi_uint8_array && decoder->Submit(static_cast<uint8_t *>(data), size);
    napi_value result = nullptr;
    napi_get_boolean(env, accepted, &result);
    return result;
}

napi_value Rendered(napi_env env, napi_callback_info info)
{
    size_t count = 1;
    napi_value handle = nullptr;
    uint32_t frames = 0;
    if (napi_get_cb_info(env, info, &count, &handle, nullptr, nullptr) == napi_ok && count == 1) {
        if (auto *decoder = GetDecoder(env, handle)) frames = decoder->Rendered();
    }
    napi_value result = nullptr;
    napi_create_uint32(env, frames, &result);
    return result;
}

napi_value Close(napi_env env, napi_callback_info info)
{
    size_t count = 1;
    napi_value handle = nullptr;
    void *ptr = nullptr;
    if (napi_get_cb_info(env, info, &count, &handle, nullptr, nullptr) == napi_ok && count == 1 &&
        napi_unwrap(env, handle, &ptr) == napi_ok && ptr) {
        static_cast<DecoderHandle *>(ptr)->reset();
    }
    return Null(env);
}

napi_value Init(napi_env env, napi_value exports)
{
    const napi_property_descriptor properties[] = {
        {"open", nullptr, Open, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"submit", nullptr, Submit, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rendered", nullptr, Rendered, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"close", nullptr, Close, nullptr, nullptr, nullptr, napi_default, nullptr}
    };
    napi_define_properties(env, exports, sizeof(properties) / sizeof(properties[0]), properties);
    return exports;
}

napi_module module = {1, 0, nullptr, Init, "fusion_video", nullptr, {nullptr}};

} // namespace

extern "C" __attribute__((constructor)) void RegisterFusionVideo()
{
    napi_module_register(&module);
}
