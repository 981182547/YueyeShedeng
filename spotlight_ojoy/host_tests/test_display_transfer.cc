#include "../../xiaozhi-esp32-main/tests/ojoy_selftest/main/display_transfer.h"
#include <array>
#include <cassert>
#include <cstdio>
#include <vector>

int main() {
  using namespace ojoy::display;
  for (int y = 0; y < kHeight; ++y) {
    for (int x = 0; x < kWidth; ++x) {
      int32_t x1 = x, y1 = y, x2 = x, y2 = y;
      RoundArea(x1, y1, x2, y2);
      assert(x1 <= x && x2 >= x && y1 <= y && y2 >= y);
      assert(AlignedWindow(x1, y1, x2 - x1 + 1, y2 - y1 + 1, x2 - x1 + 1));
    }
  }
  assert(!AlignedWindow(155, 159, 170, 170, 170)); // Odd gauge/label origin.
  assert(!AlignedWindow(154, 158, 171, 170, 172));
  assert(!AlignedWindow(154, 158, 170, 171, 170));
  assert(!AlignedWindow(0, 0, 480, 480, 479));
  assert(!AlignedWindow(0, 0, 482, 480, 482));
  uint32_t random = 0x13613;
  auto next = [&] {
    random = random * 1664525u + 1013904223u;
    return random;
  };
  size_t strips = 0;
  for (int test = 0; test < 512; ++test) {
    int32_t x1 = next() % 480, y1 = next() % 480;
    int32_t x2 = x1 + next() % (480 - x1), y2 = y1 + next() % (480 - y1);
    RoundArea(x1, y1, x2, y2);
    const int width = x2 - x1 + 1, height = y2 - y1 + 1;
    const int stride =
        width + test % 7; // Including odd/padded source row strides.
    std::vector<uint16_t> source(size_t(stride) * height);
    for (int y = 0; y < height; ++y)
      for (int x = 0; x < stride; ++x)
        source[y * stride + x] = uint16_t((x * 73) ^ (y * 911) ^ test);
    std::array<uint16_t, kWidth * kStripRows + 2> dma{};
    for (int row = 0; row < height; row += kStripRows) {
      const int rows = std::min(kStripRows, height - row);
      assert(AlignedWindow(x1, y1 + row, width, rows, stride));
      dma.fill(0xdead);
      PackStrip(source.data(), stride, 0, row, width, rows, dma.data() + 1);
      assert(dma.front() == 0xdead && dma[1 + width * rows] == 0xdead);
      for (int y = 0; y < rows; ++y)
        for (int x = 0; x < width; ++x) {
          auto pixel = source[(row + y) * stride + x];
          assert(dma[1 + y * width + x] ==
                 uint16_t((pixel >> 8) | (pixel << 8)));
        }
      ++strips;
    }
  }
  std::printf("CH13613_TRANSFER_TESTS_PASSED single_pixels=230400 "
              "random_windows=512 strips=%zu\n",
              strips);
}
