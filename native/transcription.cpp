#include "inference.h"
#include <algorithm>
#include <atomic>
#include <cmath>
#include <complex>
#include <fstream>
#include <iomanip>
#include <limits>
#include <numeric>

namespace {
constexpr int rate = 44100, fft_size = 4096, hop = 1024, frames = 512, bins = 1024;
constexpr int border = 16, body_frames = frames - 2 * border, body = body_frames * hop;
constexpr double pi = 3.14159265358979323846;
constexpr size_t spec_size = 2 * frames * bins;
using Complex = std::complex<float>;
std::atomic<bool> cancelled{false};
std::atomic<int> progress{0};
const std::array<const char*, 5> stems{"vocals", "bass", "piano", "other", "drums"};

void checkpoint() {
  if (cancelled.load()) throw std::runtime_error("cancelled");
}

class Fourier {
  std::array<int, fft_size> reversed{};
  std::array<Complex, fft_size / 2> roots{};
 public:
  std::array<float, fft_size> window{};
  Fourier() {
    for (int i = 0; i < fft_size; ++i) {
      reversed[i] = (reversed[i / 2] >> 1) | ((i & 1) * fft_size / 2);
      window[i] = static_cast<float>(0.5 - 0.5 * std::cos(2 * pi * i / fft_size));
    }
    for (int i = 0; i < fft_size / 2; ++i)
      roots[i] = std::polar(1.f, static_cast<float>(-2 * pi * i / fft_size));
  }
  void transform(std::vector<Complex>& data, bool inverse) const {
    for (int i = 0; i < fft_size; ++i) if (i < reversed[i]) std::swap(data[i], data[reversed[i]]);
    for (int length = 2; length <= fft_size; length *= 2) {
      int half = length / 2, step = fft_size / length;
      for (int j = 0; j < half; ++j) {
        Complex root = inverse ? std::conj(roots[j * step]) : roots[j * step];
        for (int i = j; i < fft_size; i += length) {
          Complex a = data[i], b = root * data[i + half];
          data[i] = a + b;
          data[i + half] = a - b;
        }
      }
    }
    if (inverse) for (auto& value : data) value /= static_cast<float>(fft_size);
  }
};

// Read time-aligned chunks, including silence outside the track at either edge.
void read_at(Decoder& stream, int64_t start, int channels, std::vector<float>& dst) {
  std::fill(dst.begin(), dst.end(), 0.f);
  int64_t skip = std::max<int64_t>(0, -start);
  int64_t count = static_cast<int64_t>(dst.size()) / channels - skip;
  if (count <= 0) return;
  check_audio(ma_decoder_seek_to_pcm_frame(&stream.decoder, std::max<int64_t>(0, start)));
  stream.read(dst.data() + skip * channels, static_cast<size_t>(count));
}

// Keep enough waveform on either side of the retained beat logits for the transformer's context.
void write_beats(const std::filesystem::path& models, const char* path, double duration, std::ostream& out) {
  Decoder decoder(path, 1, 22050);
  Model mel(models / "logmel.onnx"), tracker(models / "beat-small.onnx");
  const int total = static_cast<int>(std::ceil(duration * 50));
  std::vector<float> beats(total, -100), downbeats(total, -100);
  constexpr int stride = 1300, context = 100;
  for (int first = 0; first < total; first += stride) {
    checkpoint();
    int start = std::max(0, first - context), end = std::min(total, first + stride + context);
    int length = std::clamp(end - start, 32, 1500);
    // Centered STFT with hop 441 returns 1 + floor(samples / 441) frames.
    std::vector<float> audio(length * 441 - 1);
    read_at(decoder, int64_t(start) * 441, 1, audio);
    auto features = mel.run(audio.data(), audio.size(), {1, static_cast<int64_t>(audio.size())});
    auto items = features[0].GetTensorTypeAndShapeInfo().GetElementCount();
    int n = static_cast<int>(items / 128);
    auto logits = tracker.run(features[0].GetTensorMutableData<float>(), items, {1, n, 128},
                              {"beat_logits", "downbeat_logits"});
    for (int frame = first; frame < std::min({total, first + stride, start + n}); ++frame) {
      beats[frame] = logits[0].GetTensorData<float>()[frame - start];
      downbeats[frame] = logits[1].GetTensorData<float>()[frame - start];
    }
    progress.store(1 + static_cast<int>(14.0 * std::min(total, first + stride) / total));
  }
  // Local max + positive logit, then align each downbeat to its nearest beat.
  auto peaks = [](const std::vector<float>& scores) {
    std::vector<int> result;
    for (int i = 0; i < static_cast<int>(scores.size()); ++i) {
      if (scores[i] <= 0) continue;
      auto a = scores.begin() + std::max(0, i - 3);
      auto b = scores.begin() + std::min(static_cast<int>(scores.size()), i + 4);
      if (scores.begin() + i == std::max_element(a, b)) {
        if (!result.empty() && i - result.back() < 5) {
          if (scores[i] > scores[result.back()]) result.back() = i;
        } else result.push_back(i);
      }
    }
    return result;
  };
  auto beat = peaks(beats);
  std::vector<int> bar;
  for (int d : peaks(downbeats)) {
    auto after = std::lower_bound(beat.begin(), beat.end(), d);
    int nearest = after == beat.end() ? d + 1000 : *after;
    if (after != beat.begin() && d - *(after - 1) < std::abs(d - nearest)) nearest = *(after - 1);
    if (std::abs(nearest - d) > 4) { nearest = d; beat.insert(after, d); }
    if (bar.empty() || nearest != bar.back()) bar.push_back(nearest);
  }
  for (int b : beat) out << "B\t" << b / 50.0 << '\n';
  for (int b : bar) out << "M\t" << b / 50.0 << '\n';
}

struct Active {
  int count = 0, missing = 0;
  double start = 0, last = 0, sum_midi = 0, sum_score = 0;
  std::vector<std::pair<double, float>> contour;
};

class Notes {
  std::array<Active, 88> active;
  std::array<float, 88> previous_onset{};
  int track;
  std::ostream& out;
 public:
  Notes(int index, std::ostream& output) : track(index), out(output) {}
  void close(int key, double end) {
    auto& a = active[key];
    if (a.count >= 6 && end > a.start) {
      out << "N\t" << track << '\t' << a.start << '\t' << end << '\t' << key + 21
          << '\t' << a.sum_midi / a.count << '\t' << a.sum_score / a.count << '\t';
      for (auto& point : a.contour) out << point.first << ',' << point.second << ' ';
      out << '\n';
    }
    a = Active{};
  }
  void frame(double t, const float* note, const float* onset, const float* contour, float rms) {
    for (int k = 0; k < 88; ++k) {
      auto& a = active[k];
      bool begins = onset[k] > .55f && onset[k] - previous_onset[k] > .16f;
      previous_onset[k] = onset[k];
      if (begins && a.count > 8) close(k, t);
      if (rms < .0015f || note[k] < (a.count ? .24f : .36f)) {
        if (a.count && ++a.missing > 3) close(k, a.last + 256.0 / 22050);
        continue;
      }
      int center = k * 3, left = std::max(0, center - 2), right = std::min(263, center + 2);
      int peak = static_cast<int>(std::max_element(contour + left, contour + right + 1) - contour);
      float refined = static_cast<float>(peak);
      if (peak > 0 && peak < 263) {
        float d = 2 * contour[peak] - contour[peak - 1] - contour[peak + 1];
        if (d > 1e-5f) refined += std::clamp(.5f * (contour[peak + 1] - contour[peak - 1]) / d, -.5f, .5f);
      }
      float pitch = contour[peak] > .08f ? 21 + refined / 3.f : static_cast<float>(k + 21);
      if (!a.count) a.start = t;
      a.last = t;
      a.missing = 0;
      a.count++;
      a.sum_midi += pitch;
      a.sum_score += note[k];
      if (a.contour.empty() || t - a.contour.back().first >= .05) a.contour.emplace_back(t, pitch);
    }
  }
  void finish(double duration) {
    for (int k = 0; k < 88; ++k)
      if (active[k].count) close(k, std::min(duration, active[k].last + 256.0 / 22050));
  }
};

class SeparationWindow {
  const Fourier& fft;
  std::vector<Complex> spec = std::vector<Complex>(spec_size);
  std::array<std::vector<float>, 5> masks;
 public:
  // Waveform reconstructed by WOLA is indexed from first FFT window's first sample.
  static constexpr int wave_size = (frames - 1) * hop + fft_size;
  SeparationWindow(const Fourier& fourier, const std::vector<float>& stereo, const std::filesystem::path& models)
      : fft(fourier) {
    std::vector<float> magnitudes(spec_size);
    std::vector<Complex> buf(fft_size);
    for (int ch = 0; ch < 2; ++ch) {
      for (int f = 0; f < frames; ++f) {
        for (int k = 0; k < fft_size; ++k) buf[k] = stereo[(f * hop + k) * 2 + ch] * fft.window[k];
        fft.transform(buf, false);
        size_t offset = (ch * frames + f) * bins;
        std::copy_n(buf.data(), bins, spec.data() + offset);
        for (int k = 0; k < bins; ++k) magnitudes[offset + k] = std::abs(buf[k]);
      }
    }
    for (int s = 0; s < 5; ++s) {
      checkpoint();
      // Release the session after each stem to bound peak RAM on phones.
      Model model(models / (std::string(stems[s]) + ".onnx"));
      auto output = model.run(magnitudes.data(), spec_size, {1, 2, frames, bins});
      auto p = output[0].GetTensorData<float>();
      masks[s].assign(p, p + spec_size);
    }
    // Squared softmax ratio masks equal softmax(2 * logits).
    for (size_t i = 0; i < spec_size; ++i) {
      float mx = masks[0][i], sum = 0;
      for (int s = 1; s < 5; ++s) mx = std::max(mx, masks[s][i]);
      for (auto& mask : masks) { mask[i] = std::exp(2 * (mask[i] - mx)); sum += mask[i]; }
      for (auto& mask : masks) mask[i] /= sum;
    }
  }
  std::vector<float> waveform_22050(int stem) const {
    // The network covers the lower 1024 bins (< 11.025 kHz), already band-limited for 2:1 decimation.
    std::vector<float> wave((wave_size + 1) / 2);
    std::vector<Complex> buf(fft_size);
    for (int f = 0; f < frames; ++f) {
      std::fill(buf.begin(), buf.end(), Complex{});
      for (int k = 0; k < bins; ++k) {
        int l = f * bins + k, r = l + frames * bins;
        buf[k] = .5f * (spec[l] * masks[stem][l] + spec[r] * masks[stem][r]);
        if (k) buf[fft_size - k] = std::conj(buf[k]);
      }
      fft.transform(buf, true);
      for (int k = 0; k < fft_size; k += 2)
        wave[(f * hop + k) / 2] += buf[k].real() * fft.window[k] / 1.5f;
    }
    return wave;
  }
};

void transcribe_segment(Model& model, Notes& notes, const std::vector<float>& wave,
                        int64_t first_sample, int samples, int data_start) {
  constexpr int margin = 21, stride = 128, pitch_hop = 256;
  std::vector<float> input(43844);
  for (int offset = 0; offset < samples; offset += stride * pitch_hop) {
    checkpoint();
    int start = data_start + offset - margin * pitch_hop;
    // The final partial input window can extend beyond the available right context.
    int available = std::clamp(static_cast<int>(wave.size()) - start, 0, static_cast<int>(input.size()));
    std::copy_n(wave.data() + start, available, input.begin());
    std::fill(input.begin() + available, input.end(), 0.f);
    auto output = model.run(input.data(), input.size(), {1, 43844, 1},
                            {"StatefulPartitionedCall:1", "StatefulPartitionedCall:2", "StatefulPartitionedCall:0"});
    for (int i = 0; i < stride && offset + i * pitch_hop < samples; ++i) {
      int f = i + margin, index = f * pitch_hop;
      double energy = 0;
      for (int j = 0; j < pitch_hop; ++j) energy += input[index + j] * input[index + j];
      double time = (first_sample + offset + i * pitch_hop) / 22050.0;
      notes.frame(time, output[0].GetTensorData<float>() + f * 88,
                  output[1].GetTensorData<float>() + f * 88, output[2].GetTensorData<float>() + f * 264,
                  static_cast<float>(std::sqrt(energy / pitch_hop)));
    }
  }
}

void transcribe_demucs(const std::filesystem::path& models, Decoder& source, int64_t samples,
                       Model& pitch, std::ostream& out) {
  constexpr int segment = 343980, stride = 262144, context = (segment - stride) / 2;
  // The retained region has 0.93 seconds of context on both sides. Boundaries are
  // on the pitch frame grid, so a held note is carried across consecutive windows.
  Model separator(models / "demucs-6s.onnx");
  std::array<Notes, 5> notes{Notes(0,out),Notes(1,out),Notes(2,out),Notes(3,out),Notes(4,out)};
  constexpr std::array<int, 5> map{3, 1, 5, 2, 4};  // vocals, bass, piano, other, guitar
  std::array<float, 31> kernel{};
  for (int i = -15; i <= 15; ++i) {
    double ideal = i == 0 ? .47 : std::sin(pi * .47 * i) / (pi * i);
    kernel[i + 15] = static_cast<float>(ideal * (.54 + .46 * std::cos(pi * i / 15)));
  }
  float gain = std::accumulate(kernel.begin(), kernel.end(), 0.f);
  for (auto& weight : kernel) weight /= gain;
  std::vector<float> stereo(segment * 2), input(segment * 2), mono(segment), wave(segment / 2);
  for (int64_t start = 0; start < samples; start += stride) {
    checkpoint();
    read_at(source, start - context, 2, stereo);
    for (int i = 0; i < segment; ++i) {
      input[i] = stereo[i * 2]; input[segment + i] = stereo[i * 2 + 1];
    }
    auto stems_out = separator.run(input.data(), input.size(), {1, 2, segment});
    const auto* all = stems_out[0].GetTensorData<float>();
    int count = static_cast<int>(std::min<int64_t>(stride, samples - start));
    for (int s = 0; s < 5; ++s) {
      checkpoint();
      const float* left = all + map[s] * 2 * segment;
      for (int i = 0; i < segment; ++i) mono[i] = .5f * (left[i] + left[segment + i]);
      for (int i = 16; i < segment-16; i += 2)
        wave[i / 2] = std::inner_product(kernel.begin(), kernel.end(), mono.begin() + i-15, 0.f);
      transcribe_segment(pitch, notes[s], wave, start / 2, (count+1)/2, context/2);
      progress.store(15 + static_cast<int>(84*(start+(s+1)*count/5.0)/samples));
    }
  }
  for (auto& n : notes) n.finish(static_cast<double>(samples) / rate);
}
} // namespace

XY void xy_prepare_analysis() { cancelled.store(false); progress.store(0); }
XY void xy_cancel_analysis() { cancelled.store(true); }
XY int xy_progress() { return progress.load(); }
XY int xy_analyze(const char* path, const char* model_path, const char* result_path, int precise) {
  try {
    auto models = std::filesystem::u8path(model_path);
    Decoder source(path, 2, rate);
    int64_t samples = source.length();
    if (samples < rate / 4) throw std::runtime_error("audio is too short (minimum 0.25 s)");
    double duration = static_cast<double>(samples) / rate;
    std::ofstream out(std::filesystem::u8path(result_path), std::ios::binary);
    out.exceptions(std::ios::failbit | std::ios::badbit);
    out << std::fixed << std::setprecision(4) << "D\t" << duration << '\n';
    write_beats(models, path, duration, out);
    Fourier fft;
    Model pitch(models / "basic-pitch.onnx");
    if (precise) {
      transcribe_demucs(models, source, samples, pitch, out);
      out.close();
      progress.store(100);
      return 1;
    }
    std::array<Notes, 4> notes{Notes(0,out), Notes(1,out), Notes(2,out), Notes(3,out)};
    std::vector<float> stereo(SeparationWindow::wave_size * 2);
    for (int64_t start = 0; start < samples; start += body) {
      checkpoint();
      read_at(source, start - border * hop - fft_size / 2, 2, stereo);
      SeparationWindow window(fft, stereo, models);
      int count = static_cast<int>(std::min<int64_t>(body, samples - start));
      for (int s = 0; s < 4; ++s) {
        checkpoint();
        auto wave = window.waveform_22050(s);
        transcribe_segment(pitch, notes[s], wave, start / 2, (count + 1) / 2, (border * hop + fft_size/2)/2);
        progress.store(15 + static_cast<int>(84 * (start + (s + 1) * count / 4.0) / samples));
      }
    }
    for (auto& collector : notes) collector.finish(duration);
    out.close();
    progress.store(100);
    return 1;
  } catch (const std::exception& e) { xy_error = e.what(); return 0; }
}
