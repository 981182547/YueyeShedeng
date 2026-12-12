#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>

namespace spotlight {
struct Gravity {
  float x = 0, y = 0, z = 1;
  float Dot(Gravity v) const { return x * v.x + y * v.y + z * v.z; }
  Gravity Scale(float k) const { return {x * k, y * k, z * k}; }
  Gravity Add(Gravity v) const { return {x + v.x, y + v.y, z + v.z}; }
  Gravity Cross(Gravity v) const {
    return {y * v.z - z * v.y, z * v.x - x * v.z, x * v.y - y * v.x};
  }
  float Length() const { return std::sqrt(Dot(*this)); }
  bool Unit() const { return std::abs(Length() - 1.f) < 0.002f; }
  Gravity Normal() const { return Scale(1.f / Length()); }
};
struct Pose {
  float roll = 0, pitch = 0;
  bool valid = false;
};
enum class LevelStatus { Ready, Sampling, Saved, Moving, Missing, WriteFailed };
inline const char *LevelName(LevelStatus s) {
  const char *names[] = {"ready",  "sampling", "saved",
                         "moving", "missing",  "write_failed"};
  return names[static_cast<int>(s)];
}
// The same gravity reference is used by the OLED and the phone. Rotate the
// measured vector into the mount's level frame, including vertical mounts.
class Attitude {
  Gravity zero_, filtered_;
  bool fresh_ = false;
  int count_ = 0;
  Gravity first_, sum_;

public:
  LevelStatus status = LevelStatus::Ready;
  void Restore(Gravity zero) {
    if (zero.Unit())
      zero_ = zero;
  }
  void Begin() {
    count_ = 0;
    sum_ = {0, 0, 0};
    status = LevelStatus::Sampling;
  }
  void Missing() {
    fresh_ = false;
    if (status == LevelStatus::Sampling)
      status = LevelStatus::Missing;
  }
  template <class Save> Pose Sample(Gravity g, Gravity gyro, Save save) {
    const float mag = g.Length();
    if (!(mag > 0.1f && mag < 4.f)) {
      Missing();
      return {};
    }
    const auto v = g.Normal();
    if (status == LevelStatus::Sampling) {
      if (!count_)
        first_ = v;
      if (std::abs(mag - 1.f) > 0.10f || gyro.Length() > 3.f ||
          first_.Dot(v) < 0.99985f)
        status = LevelStatus::Moving;
      else {
        sum_ = sum_.Add(v);
        if (++count_ == 32) {
          const auto desired = sum_.Normal();
          if (save(desired)) {
            zero_ = desired;
            status = LevelStatus::Saved;
            fresh_ = false;
          } else
            status = LevelStatus::WriteFailed;
        }
      }
    }
    filtered_ = fresh_ ? filtered_.Scale(.70f).Add(v.Scale(.30f)) : v;
    if (filtered_.Length() < .05f) filtered_ = v;
    fresh_ = true;
    const auto normal = filtered_.Normal();
    // Orthonormal tangent basis using a stable sign near the south pole.
    const float sign = zero_.z >= 0 ? 1.f : -1.f;
    const float a = -1.f / (sign + zero_.z), b = zero_.x * zero_.y * a;
    const Gravity right{1 + sign * zero_.x * zero_.x * a, sign * b,
                        -sign * zero_.x};
    const auto forward = zero_.Cross(right);
    const float x = normal.Dot(right), y = normal.Dot(forward),
                z = normal.Dot(zero_);
    const auto degrees = [](float r) {
      const float d = r * 57.2957795f;
      return std::abs(d) < .15f ? 0.f : std::round(d * 10) / 10;
    };
    return {degrees(std::atan2(y, z)),
            degrees(std::atan2(-x, std::hypot(y, z))), true};
  }
};
} // namespace spotlight
