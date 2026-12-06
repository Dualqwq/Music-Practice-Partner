#include "shared.h"
#include "capture_buffer.h"
#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <vector>
#include <fstream>
#include <cstring>
#include <memory>
#include <mutex>
#ifdef _WIN32
#include <windows.h>
#include <commdlg.h>
#endif

thread_local std::string xy_error;
XY const char* xy_last_error() { return xy_error.c_str(); }

namespace {
CaptureBuffer capture;
ma_device mic{}, speaker{};
bool recording = false, output_open = false;
std::unique_ptr<Decoder> playing;
std::atomic<int64_t> remaining{0};

// A dedicated output stream lets the click continue while another tab plays
// reference tones. All beat times use the same sample clock as the waveform.
ma_device click_device{};
bool click_open = false;
constexpr int click_rate = 48000;
struct ClickClock {
  int bpm = 80, subdivisions = 1, count = 4, secondary = 0;
  int64_t sample = 0, tick = 0, onset = 0, next = 0;
  int beat = 0;
} click;
std::atomic<int> displayed_beat{-1};
void click_callback(ma_device*, void* output, const void*, ma_uint32 frames) {
  auto* dst = static_cast<float*>(output);
  for (unsigned i = 0; i < frames; ++i, ++click.sample) {
    if (click.sample == click.next) {
      click.beat = static_cast<int>(click.tick % click.count);
      displayed_beat.store(click.beat, std::memory_order_relaxed);
      click.onset = click.sample;
      const int divisor = click.bpm * click.subdivisions;
      click.next = (++click.tick * 60 * click_rate + divisor / 2) / divisor;
    }
    const int age = static_cast<int>(click.sample - click.onset);
    const bool strong = click.beat == 0;
    const bool secondary = (click.secondary & (1 << click.beat)) != 0;
    const double hz = strong ? 1560 : secondary ? 1120 : 790;
    dst[i] = age >= 1920 ? 0.0f : static_cast<float>(
        (strong ? .62 : secondary ? .43 : .29) * std::sin(6.28318530718 * hz * age / click_rate)
        * std::exp(-age / 320.0) * std::min(1.0, age / 38.0));
  }
}

void input_callback(ma_device*, void*, const void* input, ma_uint32 count) {
  if (!input) return;
  capture.append(static_cast<const float*>(input), count);
}
void output_callback(ma_device*, void* output, const void*, ma_uint32 count) {
  std::memset(output, 0, count * 2 * sizeof(float));
  auto available = remaining.load();
  if (available <= 0 || !playing) return;
  ma_uint64 got = 0;
  auto want = static_cast<ma_uint64>(std::min<int64_t>(count, available));
  ma_result status = ma_decoder_read_pcm_frames(&playing->decoder, output, want, &got);
  if (got < want || (status != MA_SUCCESS && status != MA_AT_END)) remaining.store(0);
  else remaining.fetch_sub(static_cast<int64_t>(got));
}
}

XY void xy_click_stop() {
  if (click_open) ma_device_uninit(&click_device);
  click_open = false;
  displayed_beat.store(-1);
}
XY int xy_click_beat() { return displayed_beat.load(std::memory_order_relaxed); }
XY int xy_click_start(int bpm, int count, int subdivisions, int secondary) {
  xy_click_stop();
  if (bpm < 20 || bpm > 300 || count < 1 || count > 16 || subdivisions < 1 || subdivisions > 4) {
    xy_error = "Invalid meter"; return 0;
  }
  click = {bpm, subdivisions, count, secondary};
  auto config = ma_device_config_init(ma_device_type_playback);
  config.playback.format = ma_format_f32;
  config.playback.channels = 1;
  config.sampleRate = click_rate;
  config.dataCallback = click_callback;
  try {
    check_audio(ma_device_init(nullptr, &config, &click_device));
    click_open = true;
    check_audio(ma_device_start(&click_device));
    return 1;
  } catch (const std::exception& e) { xy_click_stop(); xy_error = e.what(); return 0; }
}
XY int xy_mic_start() {
  if (recording) return 1;
  auto config = ma_device_config_init(ma_device_type_capture);
  config.capture.format = ma_format_f32;
  config.capture.channels = 1;
  config.sampleRate = CaptureBuffer::rate;
  config.dataCallback = input_callback;
  config.periodSizeInMilliseconds = 10;
  config.wasapi.noAutoConvertSRC = MA_FALSE;
  try {
    check_audio(ma_device_init(nullptr, &config, &mic));
    capture.start();
    auto status = ma_device_start(&mic);
    if (status != MA_SUCCESS) { ma_device_uninit(&mic); check_audio(status); }
    recording = true;
    return 1;
  } catch (const std::exception& e) { capture.stop(); xy_error = e.what(); return 0; }
}
XY int xy_mic_read(float* buffer, int count) {
  return capture.latest(buffer, count);
}
XY uint64_t xy_mic_session() { return capture.session(); }
XY int xy_mic_next(float* buffer, int count, uint64_t session, uint64_t* cursor) {
  return capture.next(buffer, count, session, *cursor);
}
XY void xy_mic_stop() {
  capture.stop();
  if (recording) ma_device_uninit(&mic);
  recording = false;
}
XY void xy_stop() {
  if (output_open) ma_device_uninit(&speaker);
  output_open = false;
  remaining.store(0);
  playing.reset();
}
XY int xy_is_playing() { return remaining.load() > 0; }
XY int xy_export_clip(const char* input, const char* target, double start, double seconds) {
  try {
    if (seconds <= 0 || seconds > 20.001 || start < 0) throw std::runtime_error("Invalid clip bounds");
    constexpr int rate = 24000;
    Decoder source(input, 1, rate);
    check_audio(ma_decoder_seek_to_pcm_frame(&source.decoder, static_cast<ma_uint64>(std::llround(start * rate))));
    std::vector<float> pcm(static_cast<size_t>(std::ceil(seconds * rate)));
    const auto count = source.read(pcm.data(), pcm.size());
    if (count == 0) throw std::runtime_error("Empty audio clip");
    std::ofstream wav(std::filesystem::u8path(target), std::ios::binary);
    const auto u32 = [&](uint32_t v) { for (int i=0; i<4; ++i) wav.put(static_cast<char>(v >> (8*i))); };
    const auto u16 = [&](uint16_t v) { wav.put(static_cast<char>(v)); wav.put(static_cast<char>(v >> 8)); };
    wav.write("RIFF",4); u32(36+static_cast<uint32_t>(count)*2); wav.write("WAVEfmt ",8);
    u32(16); u16(1); u16(1); u32(rate); u32(rate*2); u16(2); u16(16);
    wav.write("data",4); u32(static_cast<uint32_t>(count)*2);
    for (size_t i=0; i<count; ++i) u16(static_cast<uint16_t>(static_cast<int16_t>(std::lround(std::clamp(pcm[i],-1.f,1.f)*32767))));
    wav.close();
    if (!wav) throw std::runtime_error("Could not write audio clip");
    return 1;
  } catch (const std::exception& e) { xy_error=e.what(); return 0; }
}
XY int xy_play(const char* path, double start_seconds, double seconds) {
  xy_stop();
  try {
    playing = std::make_unique<Decoder>(path, 2, 44100);
    auto start = static_cast<ma_uint64>(std::max(0.0, start_seconds) * 44100);
    if (start) check_audio(ma_decoder_seek_to_pcm_frame(&playing->decoder, start));
    remaining.store(seconds > 0 ? static_cast<int64_t>(seconds * 44100) : INT64_MAX);
    auto config = ma_device_config_init(ma_device_type_playback);
    config.playback.format = ma_format_f32;
    config.playback.channels = 2;
    config.sampleRate = 44100;
    config.dataCallback = output_callback;
    check_audio(ma_device_init(nullptr, &config, &speaker));
    output_open = true;
    check_audio(ma_device_start(&speaker));
    return 1;
  } catch (const std::exception& e) { xy_stop(); xy_error = e.what(); return 0; }
}

#ifdef _WIN32
static thread_local std::vector<std::string> selected_images;
XY const char* xy_image_at(int i) {
  return i >= 0 && static_cast<size_t>(i) < selected_images.size() ? selected_images[i].c_str() : nullptr;
}
static const char* file_dialog(int kind, const char* suggested_name) {
  static thread_local std::string selected;
  // 0 music, 1 score image, 2 UTF-8 text, 3 output WAV, 4 multiple images, 5 output score book.
  const wchar_t* filters[] = {
    L"Music (*.wav;*.mp3;*.flac)\0*.wav;*.mp3;*.flac\0\0",
    L"Score image (*.png;*.jpg;*.jpeg;*.bmp;*.webp)\0*.png;*.jpg;*.jpeg;*.bmp;*.webp\0\0",
    L"Text score (*.txt)\0*.txt\0\0", L"WAV (*.wav)\0*.wav\0\0",
    L"Score book (*.xianpu.txt)\0*.xianpu.txt\0\0",
    L"PNG (*.png)\0*.png\0\0", L"PDF (*.pdf)\0*.pdf\0\0", L"ZIP (*.zip)\0*.zip\0\0"
  };
  if (kind < 0 || kind > 8) return nullptr;
  selected_images.clear();
  std::array<wchar_t, 32768> name{};
  if (kind == 3) wcscpy_s(name.data(), name.size(), L"\u7434\u642d\u5b50-\u7ec3\u4e60.wav");
  const bool save = kind == 3 || kind >= 5;
  if (suggested_name) {
    const auto suggested = std::filesystem::u8path(suggested_name).filename().wstring();
    wcsncpy_s(name.data(), name.size(), suggested.c_str(), _TRUNCATE);
  }
  if (kind == 5) wcscpy_s(name.data(), name.size(), L"\u7434\u642d\u5b50-\u8c31\u672c.xianpu.txt");
  OPENFILENAMEW dialog{};
  dialog.lStructSize = sizeof(dialog);
  dialog.hwndOwner = GetActiveWindow();
  dialog.lpstrFilter = filters[kind == 4 ? 1 : kind >= 5 ? kind - 1 : kind];
  dialog.lpstrFile = name.data();
  dialog.nMaxFile = static_cast<DWORD>(name.size());
  const wchar_t* extensions[] = {nullptr, nullptr, nullptr, L"wav", nullptr, L"txt", L"png", L"pdf", L"zip"};
  dialog.lpstrDefExt = extensions[kind];
  dialog.Flags = OFN_EXPLORER | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR |
                 (save ? OFN_OVERWRITEPROMPT : OFN_FILEMUSTEXIST);
  if (kind == 4) dialog.Flags |= OFN_ALLOWMULTISELECT;
  if (!(save ? GetSaveFileNameW(&dialog) : GetOpenFileNameW(&dialog))) return nullptr;
  selected = std::filesystem::path(name.data()).u8string();
  if (kind == 4) {
    const wchar_t* item = name.data() + wcslen(name.data()) + 1;
    if (!*item) selected_images.push_back(selected);
    else for (; *item; item += wcslen(item) + 1) {
      selected_images.push_back((std::filesystem::path(name.data()) / item).u8string());
    }
  }
  return selected.c_str();
}
XY const char* xy_dialog(int kind) { return file_dialog(kind, nullptr); }
XY const char* xy_print_dialog(int kind, const char* suggested_name) {
  return kind >= 6 && kind <= 8 ? file_dialog(kind, suggested_name) : nullptr;
}
#endif
