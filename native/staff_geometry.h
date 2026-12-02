#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <deque>
#include <numeric>
#include <utility>
#include <vector>

namespace staff {
using Floats = std::vector<float>;
inline int nearest(float x) { return static_cast<int>(std::lround(x)); }
inline float median(Floats a) {
  auto it = a.begin() + a.size() / 2;
  std::nth_element(a.begin(), it, a.end());
  return *it;
}
inline float sample(const Floats& v, float x) {
  if (x < 0 || x > v.size() - 1) return 0;
  int i = static_cast<int>(x);
  return v[i] + (x - i) * (v[std::min(i + 1, int(v.size()) - 1)] - v[i]);
}
struct Image {
  int w, h;
  Floats data;
  Image(int width, int height) : w(width), h(height), data(w * h) {}
  float& at(int x, int y) { return data[y * w + x]; }
  float at(int x, int y) const { return data[y * w + x]; }
  float pixel(float x, float y) const {
    if (x < 0 || y < 0 || x >= w - 1 || y >= h - 1) return 0;
    int ix = int(x), iy = int(y);
    float a = at(ix, iy) + (x - ix) * (at(ix + 1, iy) - at(ix, iy));
    float b = at(ix, iy + 1) + (x - ix) * (at(ix + 1, iy + 1) - at(ix, iy + 1));
    return a + (y - iy) * (b - a);
  }
};
// Separable local paper maximum compensates for shadows and pencil annotations.
inline Image contrast(const uint8_t* gray, int w, int h) {
  std::vector<uint8_t> tmp(w * h), paper(w * h);
  auto filter = [](const uint8_t* in, uint8_t* out, int n, int stride) {
    std::deque<int> q;
    for (int i = 0; i < n + 12; i++) {
      if (i < n) {
        while (!q.empty() && in[q.back() * stride] <= in[i * stride])
          q.pop_back();
        q.push_back(i);
      }
      while (!q.empty() && q.front() < i - 24) q.pop_front();
      if (i >= 12) out[(i - 12) * stride] = in[q.front() * stride];
    }
  };
  for (int y = 0; y < h; y++) filter(gray + y * w, tmp.data() + y * w, w, 1);
  for (int x = 0; x < w; x++) filter(tmp.data() + x, paper.data() + x, h, w);
  Image im(w, h);
  for (int i = 0; i < w * h; i++)
    im.data[i] = std::clamp(
        (paper[i] - gray[i]) / std::max(55.f, paper[i] * .64f), 0.f, 1.f);
  return im;
}
inline float comb(const Floats& p, int y, float g, bool refine) {
  float low = 2, second = 2, sum = 0, spaces = 0;
  for (int k = -2; k <= 2; k++) {
    float a = sample(p, y + k * g);
    sum += a;
    if (a < low) {
      second = low;
      low = a;
    } else if (a < second)
      second = a;
    if (k < 2) spaces += sample(p, y + (k + .5f) * g);
  }
  return refine ? .47f * low + .22f * second + .062f * sum - .2075f * spaces
                : .68f * second + .064f * sum - .1875f * spaces;
}
struct Track {
  Floats mid, gap;
  int l, r;
  float unit;
};
struct Point {
  int i, y;
  float g, s;
};
inline std::vector<Track> traceRules(const Image& im, bool faint) {
  int w = im.w, h = im.h;
  // Narrower strips avoid smearing thin, sloping rules against the paper.
  const int dx = faint ? std::max(7, nearest(w / 105.f))
                       : std::max(10, nearest(w / 64.f));
  std::vector<int> xs;
  std::vector<Floats> profiles;
  std::vector<std::vector<Point>> strands;
  for (int x = dx / 2; x < w; x += dx) {
    int ix = int(xs.size());
    xs.push_back(x);
    profiles.emplace_back(h);
    auto& p = profiles.back();
    int l = std::max(0, x - dx / 2), r = std::min(w, x + dx / 2 + 1);
    for (int y = 0; y < h; y++)
      p[y] = std::accumulate(im.data.begin() + y * w + l,
                             im.data.begin() + y * w + r, 0.f) /
             (r - l);
    Floats best(h), gap(h);
    for (float g = std::max(3.f, w / 430.f); g < std::min(24.f, w / 60.f);
         g += .25f)
      for (int y = int(2 * g); y < h - 2 * g; y++) {
        float v = comb(p, y, g, false);
        if (v > best[y]) {
          best[y] = v;
          gap[y] = g;
        }
      }
    std::vector<Point> peaks, taken;
    for (int y = 1; y < h - 1; y++)
      if (best[y] > (faint ? .085f : .145f) && best[y] > best[y - 1] &&
          best[y] >= best[y + 1])
        peaks.push_back({ix, y, gap[y], best[y]});
    std::sort(peaks.begin(), peaks.end(),
              [](Point a, Point b) { return a.s > b.s; });
    for (auto a : peaks) {
      if (std::any_of(taken.begin(), taken.end(), [&](Point b) {
            return std::abs(b.y - a.y) < 2.8f * std::max(a.g, b.g);
          }))
        continue;
      taken.push_back(a);
      int which = -1;
      float distance = 1e5f;
      for (int j = 0; j < int(strands.size()); j++) {
        auto b = strands[j].back();
        int elapsed = ix - b.i;
        if (elapsed <= 0 || elapsed > 4 || std::abs(a.g - b.g) > .29f * b.g)
          continue;
        float d = std::abs(float(a.y - b.y));
        if (d < std::max(5.f, .78f * b.g) * elapsed && d < distance) {
          which = j;
          distance = d;
        }
      }
      if (which < 0)
        strands.push_back({a});
      else
        strands[which].push_back(a);
    }
  }
  auto rank = [](const auto& s) {
    float t = 0;
    for (auto p : s) t += p.s;
    return t;
  };
  std::sort(strands.begin(), strands.end(),
            [&](const auto& a, const auto& b) { return rank(a) > rank(b); });
  std::vector<Track> rows;
  for (auto& s : strands) {
    int n = int(xs.size());
    if (s.size() < n * (faint ? .19f : .27f)) continue;
    Floats sy, sg;
    for (auto p : s) {
      sy.push_back(float(p.y));
      sg.push_back(p.g);
    }
    float center = median(sy), unit = median(sg);
    if (std::any_of(rows.begin(), rows.end(), [&](const auto& r) {
          return std::abs(center - r.mid[w / 2]) < 4.6f * r.unit;
        }))
      continue;
    int lo =
        std::max(2, int(*std::min_element(sy.begin(), sy.end()) - 4 * unit));
    int hi = std::min(h - 2,
                      int(*std::max_element(sy.begin(), sy.end()) + 4 * unit)),
        count = hi - lo + 1;
    std::vector<Floats> gs(n, Floats(count)), strength(n, Floats(count, -1));
    std::vector<std::vector<int>> parent(n, std::vector<int>(count));
    Floats prev(count), next(count);
    for (int j = 0; j < n; j++) {
      for (float g = unit * .83f; g < unit * 1.18f; g += .18f)
        for (int y = 0; y < count; y++) {
          float v = comb(profiles[j], lo + y, g, true);
          if (v > strength[j][y]) {
            strength[j][y] = v;
            gs[j][y] = g;
          }
        }
      for (int y = 0; y < count; y++) {
        float v = -1e9f;
        int from = y;
        int range = faint ? 7 : 5;
        for (int k = std::max(0, y - range);
             k <= std::min(count - 1, y + range); k++) {
          float t = prev[k] - (faint ? .014f : .026f) * std::abs(k - y);
          if (t > v) {
            v = t;
            from = k;
          }
        }
        parent[j][y] = from;
        next[y] = v + strength[j][y];
      }
      prev.swap(next);
    }
    int at = int(std::max_element(prev.begin(), prev.end()) - prev.begin());
    Floats mids(n), gaps(n);
    std::vector<int> good;
    for (int j = n - 1; j >= 0; j--) {
      mids[j] = float(lo + at);
      gaps[j] = gs[j][at];
      if (strength[j][at] > (faint ? .07f : .16f)) good.push_back(j);
      at = parent[j][at];
    }
    std::reverse(good.begin(), good.end());
    int a = 0, b = 0;
    for (int i = 0; i < int(good.size());) {
      int end = i + 1;
      while (end < int(good.size()) && good[end] - good[end - 1] <= 4) end++;
      if (end - i > b - a) {
        a = i;
        b = end;
      }
      i = end;
    }
    if (b - a < n * (faint ? .33f : .36f)) continue;
    int first = good[a], last = good[b - 1];
    Floats smooth = gaps;
    for (int j = first + 1; j < last; j++)
      smooth[j] = median({gaps[j - 1], gaps[j], gaps[j + 1]});
    Track t{Floats(w), Floats(w), std::max(0, xs[first] - dx),
            std::min(w - 1, xs[last] + dx), unit};
    // Refit the centers of all five rules to subpixel accuracy.
    std::array<Floats, 5> rules;
    for (auto& rule : rules) rule.resize(w);
    for (int x = 0; x < w; x++) {
      float index =
          std::clamp((x - xs[0]) / float(dx), float(first), float(last));
      float m = sample(mids, index), g = sample(smooth, index);
      for (int k = -2; k <= 2; k++) {
        int y = nearest(m + k * g);
        float v[5], floor = 2;
        int l = std::max(0, x - dx / 2), r = std::min(w, x + dx / 2 + 1);
        for (int j = -2; j <= 2; j++) {
          auto begin = im.data.begin() + std::clamp(y + j, 0, h - 1) * w;
          v[j + 2] = std::accumulate(begin + l, begin + r, 0.f) / (r - l);
          floor = std::min(floor, v[j + 2]);
        }
        float sum = 0, mom = 0;
        for (int j = -2; j <= 2; j++) {
          float d = v[j + 2] - floor;
          sum += d * d;
          mom += j * d * d;
        }
        rules[k + 2][x] = y + mom / std::max(.001f, sum);
      }
    }
    for (int x = 0; x < w; x++)
      for (int k = -2; k <= 2; k++) {
        int l = std::max(0, x - dx / 4), r = std::min(w, x + dx / 4 + 1);
        float y = std::accumulate(rules[k + 2].begin() + l,
                                  rules[k + 2].begin() + r, 0.f) /
                  (r - l);
        t.mid[x] += y / 5;
        t.gap[x] += k * y / 10;
      }
    t.unit = median(Floats(t.gap.begin() + t.l, t.gap.begin() + t.r));
    for (auto& g : t.gap) g = std::clamp(g, t.unit * .85f, t.unit * 1.15f);
    rows.push_back(std::move(t));
  }
  if (rows.size() >= 3) {
    Floats units;
    for (auto& t : rows) units.push_back(t.unit);
    float typical = median(units);
    rows.erase(std::remove_if(rows.begin(), rows.end(),
                              [&](const auto& t) {
                                return t.unit < typical * .54f ||
                                       t.unit > typical * 1.9f;
                              }),
               rows.end());
  }
  std::sort(rows.begin(), rows.end(), [&](const auto& a, const auto& b) {
    return a.mid[w / 2] < b.mid[w / 2];
  });
  return rows;
}
// A real extension still shows dark rules alternating with lighter spaces.
// Page edges and shadows can be dark at every sampled height.
inline bool continuesRules(const Image& im, const Track& t, int l, int r) {
  if (r - l < 1.7f * t.unit) return false;
  Floats contrasts;
  for (int x = l; x < r; x++) {
    std::array<float, 5> rules;
    const float px = static_cast<float>(x);
    for (int k = -2; k <= 2; k++) {
      const float y = t.mid[x] + k * t.gap[x], offset = .43f * t.gap[x];
      rules[k + 2] = im.pixel(px, y) -
                     .5f * (im.pixel(px, y - offset) + im.pixel(px, y + offset));
    }
    std::sort(rules.begin(), rules.end());
    contrasts.push_back(rules[1]);
  }
  return median(std::move(contrasts)) > .065f;
}
inline std::vector<Track> tracks(const Image& im) {
  auto rows = traceRules(im, false);
  for (auto& candidate : traceRules(im, true)) {
    auto found = std::find_if(rows.begin(), rows.end(), [&](const Track& row) {
      const int x =
          (std::max(row.l, candidate.l) + std::min(row.r, candidate.r)) / 2;
      return std::abs(row.mid[x] - candidate.mid[x]) <
             2 * std::min(row.unit, candidate.unit);
    });
    if (found == rows.end()) {
      if (continuesRules(im, candidate, candidate.l, candidate.r)) {
        rows.push_back(std::move(candidate));
      }
    } else if (candidate.r - candidate.l >= found->r - found->l - found->unit &&
               (continuesRules(im, candidate, candidate.l, found->l) ||
                continuesRules(im, candidate, found->r, candidate.r))) {
      *found = std::move(candidate);
    }
  }
  std::sort(rows.begin(), rows.end(), [&](const Track& a, const Track& b) {
    return a.mid[im.w / 2] < b.mid[im.w / 2];
  });
  return rows;
}
inline Image straighten(const Image& im, const Track& t) {
  Image flat(nearest((t.r - t.l) * 12 / t.unit), 160);
  for (int x = 0; x < flat.w; x++) {
    float px = t.l + x * t.unit / 12, m = sample(t.mid, px),
          g = sample(t.gap, px);
    for (int y = 0; y < flat.h; y++)
      flat.at(x, y) = im.pixel(px, m + (y - 80) * g / 12.f);
  }
  return flat;
}
inline std::pair<int, int> edges(const Image& im) {
  Floats darkness(im.w);
  for (int x = 0; x < im.w; x++) {
    std::array<float, 5> d;
    for (int k = 0; k < 5; k++) d[k] = im.at(x, 56 + 12 * k);
    std::sort(d.begin(), d.end());
    darkness[x] = d[1];
  }
  int first = 0, last = im.w - 1, best = 0, n = 0, start = 0, end = 0;
  for (int x = 0; x < im.w; x++) {
    if (median(Floats(darkness.begin() + std::max(0, x - 7),
                      darkness.begin() + std::min(im.w, x + 8))) <= .24f)
      continue;
    if (!n || x - end > 65) {
      n = 0;
      start = x;
    }
    end = x;
    n++;
    if (n > best) {
      best = n;
      first = start;
      last = end;
    }
  }
  return {std::max(0, first - 6), std::min(im.w, last + 7)};
}
}  // namespace staff
