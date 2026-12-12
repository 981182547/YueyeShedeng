#pragma once
#include <atomic>
#include <cstdint>
#include <string>

namespace spotlight {
// Publish a gesture in one atomic operation: audio must never observe half of a
// press/abort transition. Generation separates a new press from an old reply.
class TalkRequest {
public:
  uint32_t Press() { return Next(1); }
  void Release() {
    auto old = request_.load();
    while (!request_.compare_exchange_weak(old, old & ~uint32_t(1))) {
    }
  }
  void Cancel() { Next(2); }
  // Local invalidation only. Unlike an explicit exit, opening/losing a
  // connection must never send an abort before the mandatory hello.
  void ResetLink() { Next(0); }
  bool ReleaseIf(uint32_t generation) {
    auto old = request_.load();
    while (Generation(old) == generation && !Cancelled(old)) {
      if (request_.compare_exchange_weak(old, old & ~uint32_t(1)))
        return true;
    }
    return false;
  }
  uint32_t Get() const { return request_.load(); }
  // Generation is also the wire turn. Press/Cancel invalidate replies
  // immediately, even before capture observes the request. Released turns still
  // accept replies.
  bool AcceptsTurn(int turn) const {
    const auto current = Get();
    return turn > 0 && Generation(current) == uint32_t(turn) &&
           !Cancelled(current);
  }
  static bool Held(uint32_t value) { return value & 1; }
  static bool Cancelled(uint32_t value) { return value & 2; }
  static uint32_t Generation(uint32_t value) { return value >> 2; }

private:
  uint32_t Next(uint32_t state) {
    auto old = request_.load();
    uint32_t next;
    do {
      next = ((old + 4) & ~uint32_t(3)) | state;
    } while (!request_.compare_exchange_weak(old, next));
    return next;
  }
  std::atomic<uint32_t> request_{0};
};

// Single-owner retries. New attempts are separated by 1/2/4/8 seconds.
// A completed server hello removes the backoff, including after long outages.
class VoiceRetry {
public:
  bool Due(int64_t now) const { return now >= due_; }
  void Attempt(int64_t now) {
    due_ = now + delay_;
    if (delay_ < 8000000) delay_ *= 2;
  }
  void Ready() { due_ = 0; delay_ = 1000000; }
private:
  int64_t due_ = 0, delay_ = 1000000;
};

// Guard with the application's voice mutex together with gesture/RPC mutations.
// An epoch identifies one transport connection, including automatic reconnects.
class VoiceSession {
public:
  void Open(uint32_t epoch) {
    epoch_ = epoch;
    session_.clear();
  }
  void Close() {
    epoch_ = 0;
    session_.clear();
  }
  bool Hello(uint32_t epoch, const std::string &session) {
    if (!epoch || epoch != epoch_ || session.empty() || !session_.empty())
      return false;
    session_ = session;
    return true;
  }
  bool Matches(uint32_t epoch, const std::string &session) const {
    return epoch && epoch == epoch_ && !session_.empty() && session == session_;
  }
  bool Accepts(uint32_t epoch, const std::string &session, int turn,
               const TalkRequest &talk) const {
    return Matches(epoch, session) && talk.AcceptsTurn(turn);
  }

private:
  uint32_t epoch_ = 0;
  std::string session_;
};
} // namespace spotlight
