#pragma once
#include <algorithm>
#include <cstdint>

namespace spotlight {
// Capture owns this gate. Each frame is 30 ms, 16 kHz mono.
// No listen.start or PCM leaves the board until speech is confirmed.
class ConversationGate {
 public:
  enum Event { Wait, Start, Stream, Stop, Exit };
  static constexpr int64_t kIdleUs = 30000000;
  void Reset(int64_t now) {
    deadline_ = now + kIdleUs;
    started_ = last_voice_ = 0;
    count_ = 0;
    active_ = false;
  }
  Event Feed(int64_t now, int rms) {
    const bool voiced = rms >= std::max(300, floor_ * 3);
    if (!active_) {
      if (now >= deadline_) return Exit;
      if (!voiced) floor_ = std::clamp((floor_ * 15 + rms) / 16, 20, 500);
      count_ = voiced ? count_ + 1 : std::max(0, count_ - 1);
      if (count_ < 3) return Wait;
      active_ = true;
      started_ = last_voice_ = now;
      return Start;
    }
    if (rms >= std::max(200, floor_ * 2)) last_voice_ = now;
    // Leave room for the pre-roll within the server's 15-second cap.
    if (now - last_voice_ >= 660000 || now - started_ >= 14400000) return Stop;
    return Stream;
  }
 private:
  int64_t deadline_ = 0, started_ = 0, last_voice_ = 0;
  int floor_ = 50, count_ = 0;
  bool active_ = false;
};
} // namespace spotlight
