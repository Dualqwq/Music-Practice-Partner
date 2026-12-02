#pragma once
#include <filesystem>
#include <stdexcept>
#include <string>
#include "miniaudio.h"

#ifdef _WIN32
#define XY extern "C" __declspec(dllexport)
#else
#define XY extern "C" __attribute__((visibility("default")))
#endif

extern thread_local std::string xy_error;
inline void check_audio(ma_result result) {
  if (result != MA_SUCCESS) throw std::runtime_error(ma_result_description(result));
}
class Decoder {
 public:
  ma_decoder decoder{};
  Decoder(const char* path, unsigned channels, unsigned sample_rate) {
    auto config = ma_decoder_config_init(ma_format_f32, channels, sample_rate);
#ifdef _WIN32
    check_audio(ma_decoder_init_file_w(std::filesystem::u8path(path).c_str(), &config, &decoder));
#else
    check_audio(ma_decoder_init_file(path, &config, &decoder));
#endif
  }
  ~Decoder() { ma_decoder_uninit(&decoder); }
  Decoder(const Decoder&) = delete;
  int64_t length() {
    ma_uint64 result = 0;
    check_audio(ma_decoder_get_length_in_pcm_frames(&decoder, &result));
    return static_cast<int64_t>(result);
  }
  size_t read(float* dest, size_t frames) {
    ma_uint64 count = 0;
    auto status = ma_decoder_read_pcm_frames(&decoder, dest, frames, &count);
    if (status != MA_AT_END) check_audio(status);
    return static_cast<size_t>(count);
  }
};
