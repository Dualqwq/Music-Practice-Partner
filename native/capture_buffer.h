#pragma once
#include <algorithm>
#include <array>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <mutex>

// Capture callbacks can deliver arbitrary block sizes. Frame boundaries use the
// resampled input clock, so device and desktop timer jitter do not move a hop.
class CaptureBuffer {
 public:
  static constexpr unsigned rate = 24000;
  static constexpr unsigned hop = rate / 100;
  void start() {
    std::lock_guard<std::mutex> lock(mutex_);
    ++session_;
    total_ = legacy_cursor_ = 0;
    open_ = true;
  }
  void stop() {
    { std::lock_guard<std::mutex> lock(mutex_); open_ = false; }
    available_.notify_all();
  }
  uint64_t session() {
    std::lock_guard<std::mutex> lock(mutex_);
    return open_ ? session_ : 0;
  }
  void append(const float* data, unsigned count) {
    {
      std::lock_guard<std::mutex> lock(mutex_);
      if (!open_) return;
      for (unsigned i = 0; i < count; ++i) ring_[total_++ % ring_.size()] = data[i];
    }
    available_.notify_one();
  }
  int latest(float* out, int size) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!open_ || size <= 0 || unsigned(size) > ring_.size() || total_ < unsigned(size)) return 0;
    const auto end = valid(size) ? total_ - (total_ - size) % hop : total_;
    if (legacy_cursor_ == end) return 0;
    copy(out, size, end);
    legacy_cursor_ = end;
    return size;
  }
  // Blocks only the analysis isolate. Drains short delivery bursts in order.
  // If the consumer stalls, resume within 70 ms of the newest complete frame.
  int next(float* out, int size, uint64_t session, uint64_t& cursor) {
    if (!valid(size)) return -1;
    std::unique_lock<std::mutex> lock(mutex_);
    auto end = cursor ? cursor + hop : uint64_t(size);
    available_.wait_for(lock, std::chrono::milliseconds(35), [&] {
      return !open_ || session_ != session || total_ >= end;
    });
    if (!open_ || session_ != session) return -1;
    if (total_ < end) return 0;
    const auto latest = total_ - (total_ - size) % hop;
    const auto backlog = std::min<uint64_t>(7 * hop, ((ring_.size() - size) / hop) * hop);
    if (latest - end > backlog) end = latest - backlog;
    copy(out, size, end);
    cursor = end;
    return size;
  }
 private:
  bool valid(int size) const { return size > 0 && unsigned(size) <= ring_.size() - hop; }
  void copy(float* out, int size, uint64_t end) {
    const auto start = (end - size) % ring_.size();
    const auto first = std::min<size_t>(size, ring_.size() - start);
    std::copy_n(ring_.data() + start, first, out);
    std::copy_n(ring_.data(), size - first, out + first);
  }
  std::array<float, 8192> ring_{};
  std::mutex mutex_;
  std::condition_variable available_;
  uint64_t total_ = 0, legacy_cursor_ = 0, session_ = 0;
  bool open_ = false;
};
