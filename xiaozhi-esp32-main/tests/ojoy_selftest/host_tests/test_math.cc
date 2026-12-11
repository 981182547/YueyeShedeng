#include "../main/test_math.h"
#include <cassert>
#include <iostream>

using namespace ojoy;

int main() {
    const uint8_t no_touch[]{0, 12, 34};
    assert(!DecodeTouch(no_touch, 3).down);
    assert(!DecodeTouch(no_touch, 2).down);
    const uint8_t corner[]{0xc1, 223, 222};  // 479,478: both high bits must survive.
    const auto point = DecodeTouch(corner, 3);
    assert(point.down && point.x == 479 && point.y == 478);
    const uint8_t invalid[]{0xc1, 255, 255};
    assert(!DecodeTouch(invalid, 3).down);  // Reject invalid coordinates, no false button presses.

    const int16_t silence[]{0, 0, 0, 0};
    assert(MeasureAudio(silence, 4).rms == 0);
    const int16_t dc[]{4000, 4000, 4000, 4000};
    assert(MeasureAudio(dc, 4).rms == 0);  // A stuck/DC input must not look like speech.
    const int16_t wave[]{-1000, 1000, -1000, 1000};
    assert(MeasureAudio(wave, 4).rms == 1000);
    const int16_t clipped[]{-32768, 32767};
    const auto level = MeasureAudio(clipped, 2);
    assert(level.clipped == 2 && level.peak == 32768 && level.rms == 32767);
    assert(MeasureAudio(nullptr, 0).rms == 0);

    const uint8_t negative[]{0, 0x80}, positive[]{0xff, 0x7f};
    assert(SignedLe16(negative) == -32768 && SignedLe16(positive) == 32767);
    assert(DecodeBcd(0x59) == 59 && DecodeBcd(0x00) == 0);
    assert(DecodeBcd(0x6a) == -1 && DecodeBcd(0xa0) == -1);

    assert(HitButton(60, 286) == 0 && HitButton(239, 335) == 0);
    assert(HitButton(240, 286) == 1 && HitButton(419, 335) == 1);
    assert(HitButton(60, 348) == 2 && HitButton(419, 397) == 3);
    assert(HitButton(60, 336) == -1 && HitButton(60, 347) == -1);
    assert(HitButton(59, 300) == -1 && HitButton(420, 300) == -1);
    assert(HitButton(80, 398) == -1 && HitButton(-1, -1) == -1);
    std::cout << "OJOY_HOST_TESTS_PASSED\n";
}
