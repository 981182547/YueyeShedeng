#pragma once
#include "test_math.h"
#include <array>
#include <cstdint>

namespace spotlight {
struct TouchEvent {
  ojoy::TouchPoint point;
  uint32_t timestamp = 0;
  bool more = false;
};

// The sampler and UI caller serialize access. Preserve short taps across a slow
// display transfer, and preserve the last physical coordinate on finger-up.
class TouchEvents {
public:
  static constexpr size_t kCapacity = 32;
  static constexpr uint32_t kFaultReleaseMs = 50;
  bool Sample(bool valid, ojoy::TouchPoint point, uint32_t now) {
    if (!valid) {
      if (latest_.point.down &&
          uint32_t(now - last_valid_) >= kFaultReleaseMs) {
        blocked_ = true;
        point = latest_.point;
        point.down = false;
      } else
        return false;
    } else {
      last_valid_ = now;
      if (blocked_) {
        if (!point.down)
          blocked_ = false;
        return false;
      }
    }
    if (!point.down) {
      point.x = latest_.point.x;
      point.y = latest_.point.y;
    }
    const bool released = latest_.point.down && !point.down;
    const bool changed = point.down != latest_.point.down ||
                         point.x != latest_.point.x ||
                         point.y != latest_.point.y;
    latest_ = {point, now, false};
    if (!changed)
      return false;
    if (size_ == kCapacity) {
      // Overload must release an active gesture, never replay stale clicks or
      // leave a microphone held indefinitely. Wait for a real lift afterwards.
      ++overflows_;
      head_ = size_ = 0;
      latest_ = reported_;
      latest_.point.down = false;
      latest_.timestamp = now;
      blocked_ = point.down;
      Push(latest_);
      return true;
    }
    Push(latest_);
    return released;
  }
  TouchEvent Read(uint32_t now) {
    if (size_) {
      reported_ = queue_[head_];
      head_ = (head_ + 1) % kCapacity;
      --size_;
    } else
      reported_.timestamp = now;
    auto result = reported_;
    result.more = size_ != 0;
    return result;
  }
  uint32_t overflows() const { return overflows_; }

private:
  void Push(TouchEvent event) {
    queue_[(head_ + size_) % kCapacity] = event;
    ++size_;
  }
  std::array<TouchEvent, kCapacity> queue_{};
  size_t head_ = 0, size_ = 0;
  TouchEvent latest_{}, reported_{};
  uint32_t last_valid_ = 0, overflows_ = 0;
  bool blocked_ = false;
};
} // namespace spotlight
