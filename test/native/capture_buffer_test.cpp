#include "../../native/capture_buffer.h"
#include <future>
#include <stdexcept>
#include <vector>
int main() {
  CaptureBuffer capture;
  capture.start();
  const auto session = capture.session();
  uint64_t cursor = 0;
  int written = 0, received = 0;
  std::vector<float> frame(2048);
  // The driver can deliver one, two or four hops per callback.
  const int blocks[] = {240, 960, 480, 240};
  for (int i = 0; i < 200; ++i) {
    std::vector<float> chunk(blocks[i % 4]);
    for (auto& sample : chunk) sample = float(written++);
    capture.append(chunk.data(), unsigned(chunk.size()));
    while (written >= 2048 + received * 240) {
      if (capture.next(frame.data(), 2048, session, cursor) != 2048 ||
          cursor != uint64_t(2048 + received * 240)) throw std::runtime_error("lost or duplicate hop");
      for (int k = 0; k < 2048; ++k) {
        if (frame[k] != received * 240 + k) throw std::runtime_error("wrong overlapping samples");
      }
      ++received;
    }
  }
  auto pending = std::async(std::launch::async, [&] {return capture.next(frame.data(),2048,session,cursor);});
  capture.stop();
  if (pending.get() != -1) throw std::runtime_error("capture waiter did not stop");
  capture.start();
  if (capture.session() == session || capture.next(frame.data(),2048,session,cursor) != -1)
    throw std::runtime_error("stale microphone session accepted");
}
