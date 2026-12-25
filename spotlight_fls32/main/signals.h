#pragma once
#include <cmath>
#include <cstdint>

namespace fls32 {
inline int signed_le(const uint8_t *p) {
    const int word = p[0] | (p[1] << 8);
    return word >= 32768 ? word - 65536 : word;
}
struct Motion {
    float ax, ay, az, gx, gy, gz;
};
inline Motion decode_motion(const uint8_t (&b)[12]) {
    return {signed_le(b) / 4096.f, signed_le(b+2) / 4096.f, signed_le(b+4) / 4096.f,
            signed_le(b+6) / 64.f, signed_le(b+8) / 64.f, signed_le(b+10) / 64.f};
}

// AC RMS removes DC offset. With up to 32000 samples, 64-bit sums suffice.
struct Meter {
    int64_t sum = 0, squares = 0;
    int n = 0, clipped = 0;
    void add(int16_t value) {
        sum += value;
        squares += int64_t(value) * value;
        ++n;
        if (value >= 32760 || value <= -32760) ++clipped;
    }
    int rms() const {
        if (!n) return 0;
        return int(std::sqrt(double(squares * n - sum * sum)) / n);
    }
};
}  // namespace fls32
