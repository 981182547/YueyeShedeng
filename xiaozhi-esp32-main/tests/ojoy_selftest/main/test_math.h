#pragma once

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>

namespace ojoy {
struct TouchPoint {
    bool down = false;
    int x = 0;
    int y = 0;
};

inline TouchPoint DecodeTouch(const uint8_t* data, size_t length) {
    if (length != 3 || (data[0] & 3) == 0)
        return {};
    const int x = ((data[0] & 0x40) << 2) | data[1];
    const int y = ((data[0] & 0x80) << 1) | data[2];
    if (x >= 480 || y >= 480)
        return {};
    return {true, x, y};
}

struct AudioLevel {
    int rms = 0;  // AC RMS: removes DC offset before measuring microphone activity.
    int peak = 0;
    int clipped = 0;
};

inline AudioLevel MeasureAudio(const int16_t* pcm, size_t count) {
    if (count == 0)
        return {};
    int64_t sum = 0;
    for (size_t i = 0; i < count; ++i)
        sum += pcm[i];
    const double mean = static_cast<double>(sum) / count;
    double squares = 0;
    AudioLevel out;
    for (size_t i = 0; i < count; ++i) {
        const double sample = pcm[i] - mean;
        squares += sample * sample;
        out.peak = std::max(out.peak, std::abs(static_cast<int>(pcm[i])));
        if (std::abs(static_cast<int>(pcm[i])) >= 32700)
            ++out.clipped;
    }
    out.rms = static_cast<int>(std::sqrt(squares / count));
    return out;
}

inline int16_t SignedLe16(const uint8_t* p) {
    return static_cast<int16_t>(static_cast<uint16_t>(p[0]) | (static_cast<uint16_t>(p[1]) << 8));
}

inline int DecodeBcd(uint8_t value) {
    if ((value & 15) > 9 || (value >> 4) > 9)
        return -1;
    return (value >> 4) * 10 + (value & 15);
}

// Rectangular hit areas are deliberately larger than their text labels.
inline int HitButton(int x, int y) {
    if (x < 60 || x >= 420 || y < 286 || y >= 398)
        return -1;
    if (y >= 336 && y < 348)
        return -1;
    return (y >= 348 ? 2 : 0) + (x >= 240 ? 1 : 0);
}
}  // namespace ojoy
