#pragma once
#include <algorithm>
#include <cstddef>
#include <cstdint>

namespace ojoy::display {
// CH13613: even starts, odd inclusive ends; every DMA strip must preserve it.
constexpr int kWidth = 480, kHeight = 480, kStripRows = 16;
inline void RoundArea(int32_t& x1, int32_t& y1, int32_t& x2, int32_t& y2) {
    x1 = std::clamp<int32_t>(x1, 0, kWidth - 1) & ~int32_t(1);
    y1 = std::clamp<int32_t>(y1, 0, kHeight - 1) & ~int32_t(1);
    x2 = std::clamp<int32_t>(x2, 0, kWidth - 1) | int32_t(1);
    y2 = std::clamp<int32_t>(y2, 0, kHeight - 1) | int32_t(1);
}
inline bool AlignedWindow(int x, int y, int width, int height, int stride) {
    return x >= 0 && y >= 0 && width > 0 && height > 0 && width <= kWidth && height <= kHeight &&
           x <= kWidth - width && y <= kHeight - height && !((x | y | width | height) & 1) &&
           stride >= width;
}
inline void PackStrip(const uint16_t* source, int stride, int source_x, int source_y, int width,
                      int rows, uint16_t* destination) {
    for (int row = 0; row < rows; ++row) {
        const auto* line = source + size_t(source_y + row) * stride + source_x;
        for (int col = 0; col < width; ++col) {
            const uint16_t pixel = line[col];
            *destination++ = uint16_t((pixel >> 8) | (pixel << 8));
        }
    }
}
}  // namespace ojoy::display
