#include <iomanip>
#include <locale>
#include <sstream>

#include "inference.h"
#include "staff_geometry.h"
#include "staff_vocabulary.h"

namespace staff {
struct Token {
  int rhythm, pitch, lift, slur, art;
  float x, confidence;
};
using Sequence = std::vector<Token>;
struct Reader {
  Ort::Session encoder{nullptr}, decoder{nullptr};
  Ort::MemoryInfo memory =
      Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
  std::vector<std::string> inputs, outputs;
  std::vector<const char*> in, out;
  explicit Reader(const std::filesystem::path& dir) {
    auto& env = ort_env();
    Ort::SessionOptions options;
    options.SetIntraOpNumThreads(3);
    options.SetInterOpNumThreads(1);
    options.AddConfigEntry("session.intra_op.allow_spinning", "0");
    encoder = Ort::Session(env, (dir / "staff-encoder.onnx").c_str(), options);
    decoder = Ort::Session(env, (dir / "staff-decoder.onnx").c_str(), options);
    inputs = {"rhythms", "pitchs",  "lifts",    "articulations",
              "slurs",   "context", "cache_len"};
    outputs = {"out_rhythms",       "out_pitchs", "out_lifts", "out_positions",
               "out_articulations", "out_slurs",  "attention"};
    for (int i = 0; i < 32; i++) {
      inputs.push_back("cache_in" + std::to_string(i));
      outputs.push_back("cache_out" + std::to_string(i));
    }
    for (auto& s : inputs) in.push_back(s.c_str());
    for (auto& s : outputs) out.push_back(s.c_str());
  }
  Sequence predict(const Image& image, int l, int r, int top, int bottom,
                   int pad, float gain, int headerStart = 0,
                   int headerEnd = 0) {
    const int head = std::max(0, headerEnd - headerStart), join = head ? 10 : 0;
    int width = r - l + head + join + 2 * pad;
    if (width < 20) return {};
    float scale = std::min(1280.f / width, 256.f / (bottom - top));
    int nh = nearest((bottom - top) * scale), nw = nearest(width * scale),
        y0 = (256 - nh) / 2;
    Floats canvas(256 * 1280, (1.f - .7931f) / .1738f);
    auto mapX = [&](float x) {
      if (x < head) return headerStart + x;
      if (x < head + join) return -100.f;
      return l + x - head - join;
    };
    for (int x = 0; x < std::min(1280, nw); x++) {
      float u = (x + .5f) / scale - .5f - pad;
      if (u < 0 || u >= width - 2 * pad) continue;
      float px = mapX(u);
      for (int y = 0; y < nh; y++) {
        float ink = image.pixel(px, top + (y + .5f) / scale - .5f);
        canvas[(y0 + y) * 1280 + x] =
            (1.f - std::min(1.f, gain * ink) - .7931f) / .1738f;
      }
    }
    std::array<int64_t, 4> shape = {1, 1, 256, 1280};
    auto tensor = Ort::Value::CreateTensor<float>(
        memory, canvas.data(), canvas.size(), shape.data(), 4);
    const char* encIn = "input";
    const char* encOut = "output";
    auto encoded =
        encoder.Run(Ort::RunOptions{nullptr}, &encIn, &tensor, 1, &encOut, 1);
    auto cs = encoded[0].GetTensorTypeAndShapeInfo().GetShape();
    float* context = encoded[0].GetTensorMutableData<float>();
    const size_t fullCount = cs[1] * cs[2];
    std::array<int64_t, 4> cacheShape = {1, 8, 0, 64};
    float dummy = 0;
    std::vector<Ort::Value> cache;
    for (int i = 0; i < 32; i++)
      cache.push_back(Ort::Value::CreateTensor<float>(memory, &dummy, 0,
                                                      cacheShape.data(), 4));
    std::array<int64_t, 5> state = {1, 0, 0, 0, 0};
    std::array<int64_t, 2> one = {1, 1};
    Sequence result;
    for (int64_t step = 0; step < 608; step++) {
      std::vector<Ort::Value> feed;
      feed.reserve(39);
      for (auto& id : state)
        feed.push_back(
            Ort::Value::CreateTensor<int64_t>(memory, &id, 1, one.data(), 2));
      if (step) cs[1] = 1;
      feed.push_back(Ort::Value::CreateTensor<float>(
          memory, context, step ? cs[2] : fullCount, cs.data(), 3));
      feed.push_back(
          Ort::Value::CreateTensor<int64_t>(memory, &step, 1, one.data(), 1));
      for (auto& val : cache) feed.push_back(std::move(val));
      cache.clear();
      auto logits =
          decoder.Run(Ort::RunOptions{nullptr}, in.data(), feed.data(),
                      feed.size(), out.data(), out.size());
      float confidence = 1.f;
      std::array<int, 5> heads = {0, 1, 2, 4, 5};
      for (int j = 0; j < 5; j++) {
        auto& v = logits[heads[j]];
        const float* p = v.GetTensorData<float>();
        size_t count = v.GetTensorTypeAndShapeInfo().GetElementCount();
        int id = int(std::max_element(p, p + count) - p);
        state[j] = id;
        if (j < 3) {
          float sum = 0;
          for (size_t k = 0; k < count; k++) sum += std::exp(p[k] - p[id]);
          confidence = std::min(confidence, 1.f / sum);
        }
      }
      if (state[0] == 2) break;
      float u = (logits[6].GetTensorData<float>()[0] + .5f) / scale - .5f - pad;
      result.push_back({int(state[0]), int(state[1]), int(state[2]),
                        int(state[4]), int(state[3]), mapX(u), confidence});
      for (size_t i = 7; i < logits.size(); i++)
        cache.push_back(std::move(logits[i]));
    }
    return result;
  }
};
inline bool barToken(const std::string& s) {
  return s.find("barline") != std::string::npos || s.rfind("repeat", 0) == 0;
}
// Accept only actual bars covering the five rules; the attention center of a
// predicted bar can lie tens of pixels from the thin printed stroke.
float barStrength(const Image& im, int x) {
  float best = 0;
  for (float skew : {-.15f, -.08f, 0.f, .08f, .15f}) {
    float sum = 0;
    int ink = 0;
    for (int y = 56; y <= 104; y++) {
      float v = im.pixel(x + (y - 80) * skew, float(y));
      sum += v;
      ink += v > .30f;
    }
    best = std::max(best, sum / 49 * (ink / 49.f));
  }
  return best;
}
std::pair<int, int> restCount(const Image& f, int x0, int x1) {
  // An H rest has a broad black center and two short vertical end caps.
  int longest = 0, start = -1, stop = -1, run = -1, last = -20;
  Floats excess(f.w + 1), centerInk(f.w + 1);
  for (int x = 0; x < f.w; x++) {
    auto thickness = [&](int y) {
      float v = 0;
      for (int j = -4; j <= 4; j++) v += f.at(x, y + j);
      return v;
    };
    std::array<float, 4> rules = {thickness(56), thickness(68), thickness(92),
                                  thickness(104)};
    std::sort(rules.begin(), rules.end());
    float mass = thickness(80);
    centerInk[x + 1] = centerInk[x] + mass;
    excess[x + 1] = excess[x] + mass - (rules[1] + rules[2]) * .5f;
  }
  for (int x = std::max(4, x0); x < std::min(f.w - 4, x1); x++) {
    bool heavy = excess[x + 5] - excess[x - 4] > 9 * 1.65f &&
                 centerInk[x + 5] - centerInk[x - 4] > 9 * 3.85f;
    if (heavy) {
      if (run < 0) run = x;
      last = x;
    }
    if (run >= 0 && (x - last >= 10 || x + 1 == x1)) {
      if (last - run > longest) {
        longest = last - run;
        start = run;
        stop = last;
      }
      run = -1;
    }
  }
  if (longest < 36) return {0, 0};
  int cx = (start + stop) / 2;
  auto cap = [&](int edge) {
    float best = 0;
    for (int x = std::max(0, edge - 11); x <= std::min(f.w - 1, edge + 11);
         x++) {
      float d = 0;
      for (int y = 70; y < 91; y++) d += f.at(x, y);
      best = std::max(best, d / 21);
    }
    return best;
  };
  if (cap(start) < .45f || cap(stop) < .45f) return {0, 0};
  int left = std::max(0, cx - 34), right = std::min(f.w - 1, cx + 34);
  std::vector<bool> seen((right - left + 1) * 42);
  std::vector<std::pair<int, int>> digits;
  for (int y = 12; y < 54; y++)
    for (int x = left; x <= right; x++) {
      auto id = [&](int xp, int yp) {
        return (yp - 12) * (right - left + 1) + xp - left;
      };
      if (seen[id(x, y)] || f.at(x, y) < .48f) continue;
      std::vector<std::pair<int, int>> q = {{x, y}};
      seen[id(x, y)] = true;
      int l = x, r = x, t = y, b = y;
      for (size_t i = 0; i < q.size(); i++) {
        auto [xx, yy] = q[i];
        l = std::min(l, xx);
        r = std::max(r, xx);
        t = std::min(t, yy);
        b = std::max(b, yy);
        for (int v = yy - 1; v <= yy + 1; v++)
          for (int u = xx - 1; u <= xx + 1; u++)
            if (u >= left && u <= right && v >= 12 && v < 54 &&
                !seen[id(u, v)] && f.at(u, v) >= .48f) {
              seen[id(u, v)] = true;
              q.push_back({u, v});
            }
      }
      if (r - l < 2 || r - l > 20 || b - t < 8 || b - t > 25 || q.size() < 17)
        continue;
      int pick = 0;
      float error = 1e9f;
      for (size_t k = 0; k < sizeof(digitMasks) / sizeof(digitMasks[0]); k++) {
        float e = 0;
        for (int v = 0; v < 16; v++)
          for (int u = 0; u < 12; u++) {
            float d = f.pixel(l + u * (r - l) / 11.f, t + v * (b - t) / 15.f) -
                      digitMasks[k][v * 12 + u] / 255.f;
            e += d * d;
          }
        if (e < error) {
          error = e;
          pick = int(k % 10);
        }
      }
      digits.emplace_back(l, pick);
    }
  std::sort(digits.begin(), digits.end());
  int count = 0;
  for (auto p : digits) count = count * 10 + p.second;
  return count >= 2 && count <= 99 ? std::make_pair(cx, count)
                                   : std::make_pair(0, 0);
}
void writeSequence(std::ostream& out, const Sequence& seq, const Track& t,
                   int w) {
  out << '[';
  bool comma = false;
  for (auto a : seq) {
    if (comma) out << ',';
    comma = true;
    out << "[\"" << rhythms[a.rhythm] << "\",\"" << pitches[a.pitch] << "\",\""
        << lifts[a.lift] << "\",\"" << slurs[a.slur] << "\",\""
        << articulations[a.art] << "\"," << (t.l + a.x * t.unit / 12) / w << ','
        << a.confidence << ']';
  }
  out << ']';
}
std::string read(const uint8_t* gray, int w, int h, const char* dir) {
  if (w < 100 || h < 70) return "[]";
  auto im = contrast(gray, w, h);
  auto lines = tracks(im);
  if (lines.empty()) return "[]";
  ort_env();
  Reader model(std::filesystem::u8path(dir));
  std::ostringstream out;
  out.imbue(std::locale::classic());
  out << std::setprecision(7) << '[';
  for (size_t ri = 0; ri < lines.size(); ri++) {
    const auto& t = lines[ri];
    auto f = straighten(im, t);
    auto [l, r] = edges(f);
    if (ri) out << ',';
    out << "{\"mid\":[";
    for (int k = 0; k <= 64; k++) {
      if (k) out << ',';
      out << t.mid[(w - 1) * k / 64] / h;
    }
    out << "],\"gap\":" << t.unit / h
        << ",\"left\":" << (t.l + l * t.unit / 12) / w
        << ",\"right\":" << (t.l + r * t.unit / 12) / w << ",\"reads\":[";
    std::vector<Sequence> reads;
    reads.push_back(model.predict(f, 0, f.w, 8, 140, 0, 1.f));
    reads.push_back(model.predict(f, l, r, 12, 137, 8, 1.f));
    reads.push_back(model.predict(f, l, r, 0, 146, 16, 1.35f));
    for (size_t i = 0; i < reads.size(); i++) {
      if (i) out << ',';
      writeSequence(out, reads[i], t, w);
    }
    // Use the barlines recognized in independent views to locate enlarged local
    // rereads. Each crop retains the original clef and key signature.
    std::vector<float> firstNotes;
    std::vector<std::pair<int, int>> candidates;
    for (auto& seq : reads) {
      bool found = false;
      for (auto a : seq) {
        std::string s = rhythms[a.rhythm];
        if (!found && (s.rfind("note_", 0) == 0 || s.rfind("rest_", 0) == 0)) {
          firstNotes.push_back(a.x);
          found = true;
        }
        if (!barToken(s) || a.x < l + 110 || a.x > r - 26) continue;
        int target = nearest(a.x), best = target;
        float merit = 0;
        for (int x = std::max(l + 60, target - 44);
             x < std::min(r - 8, target + 45); x++) {
          float q = barStrength(f, x) - std::abs(x - target) * .003f;
          if (q > merit) {
            merit = q;
            best = x;
          }
        }
        if (merit > .36f) candidates.emplace_back(best, 1);
      }
    }
    std::sort(candidates.begin(), candidates.end());
    int have = l;
    std::vector<int> bars = {l};
    for (size_t i = 0; i < candidates.size();) {
      size_t j = i + 1;
      while (j < candidates.size() &&
             candidates[j].first - candidates[i].first < 15)
        j++;
      int b = candidates[(i + j - 1) / 2].first;
      if (j - i >= 2 && b - have > 60 && r - b > 65) {
        bars.push_back(b);
        have = b;
      }
      i = j;
    }
    bars.push_back(r);
    float firstNote = firstNotes.empty() ? l + 140 : median(firstNotes);
    int header = l + 52;
    // Find the quiet interval immediately after the printed key signature. The
    // first note may be separated from the key by a long multi-measure rest.
    std::vector<float> keys;
    for (auto& seq : reads)
      for (auto tok : seq)
        if (std::string(rhythms[tok.rhythm]).rfind("keySignature_", 0) == 0)
          keys.push_back(tok.x);
    if (!keys.empty())
      header = std::clamp(nearest(median(keys)) + 12, l + 45,
                          std::min(l + 160, r - 1));
    header = std::min(header, std::max(l + 42, nearest(firstNote) - 13));
    out << "],\"bars\":[";
    for (size_t i = 0; i + 1 < bars.size(); i++) {
      int a = bars[i], b = bars[i + 1];
      if (i) out << ',';
      auto rest = restCount(f, a, b);
      out << "{\"left\":" << (t.l + a * t.unit / 12) / w
          << ",\"right\":" << (t.l + b * t.unit / 12) / w
          << ",\"rest\":" << rest.second
          << ",\"x\":" << (t.l + rest.first * t.unit / 12) / w << ",\"read\":";
      if (rest.second)
        out << "[]";
      else
        writeSequence(out,
                      model.predict(f, i ? a + 3 : a, std::min(f.w, b + 2), 11,
                                    137, 9, 1.12f, i ? l : 0, i ? header : 0),
                      t, w);
      out << '}';
    }
    out << "]}";
  }
  out << ']';
  return out.str();
}
}  // namespace staff
XY const char* xy_read_staff(const uint8_t* gray, int w, int h,
                             const char* dir) {
  thread_local std::string result;
  try {
    result = staff::read(gray, w, h, dir);
  } catch (const std::exception& e) {
    result = std::string("!") + e.what();
  }
  return result.c_str();
}
