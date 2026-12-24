cmake_minimum_required(VERSION 3.16)
project(fusion_video LANGUAGES CXX)
add_library(fusion_video SHARED napi_init.cpp video_decoder.cpp)
target_compile_features(fusion_video PRIVATE cxx_std_17)
target_compile_options(fusion_video PRIVATE -Wall -Wextra -Werror -Wno-unused-command-line-argument)
target_link_libraries(fusion_video PRIVATE
    libace_napi.z.so libhilog_ndk.z.so libnative_window.so
    libnative_media_codecbase.so libnative_media_core.so libnative_media_vdec.so)
