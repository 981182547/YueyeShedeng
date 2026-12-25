#pragma once
#include <algorithm>
#include <cstdint>

namespace fls32 {
constexpr char command_byte(uint8_t b) {
    if (b == '\r' || b == '\n' || b == '\t' || b == ' ') return 0;
    if (b >= 'A' && b <= 'Z') return char(b + 'a' - 'A');
    return b >= 33 && b < 127 ? char(b) : '!';
}
constexpr int kSize = 466, kGap = 6, kRows = 16;
struct Point { int x, y; };
struct Rect { int x, y, w, h; };  // logical, half open
constexpr int rows(int remaining) { return std::min(remaining, kRows); }
constexpr bool inside(Rect r) {
    return r.x >= 0 && r.y >= 0 && r.w > 0 && r.h > 0 &&
           r.w <= kSize - r.x && r.h <= kSize - r.y;
}
constexpr int column(int x) { return x + kGap; }
static_assert(column(kSize - 1) == 0x1d7 && rows(kSize % kRows) == 2);

enum class Touch { Released, Contact, Invalid };
inline Touch decode(const uint8_t (&data)[15], Point &p) {
    if (data[2] == 0) return Touch::Released;
    if (data[2] != 1) return Touch::Invalid;
    const int x = ((data[3] & 15) << 8) | data[4];
    const int y = ((data[5] & 15) << 8) | data[6];
    if (x >= kSize || y >= kSize) return Touch::Invalid;
    p = {x, y};
    return Touch::Contact;
}

constexpr int transition(int prev, int next) {
    // Adjacent Gray-code edges only. Bounce reverses the preceding edge.
    constexpr int delta[] = {0,1,-1,0, -1,0,0,1, 1,0,0,-1, 0,-1,1,0};
    return delta[prev * 4 + next];
}
constexpr int battery_mv(int adc_mv) { return (adc_mv * 32 + 5) / 10; }
}  // namespace fls32
