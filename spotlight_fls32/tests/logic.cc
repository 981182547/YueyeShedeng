#include "../main/geometry.h"
#include <cassert>
using namespace fls32;

int main() {
    int count = 0, pixels = 0;
    for (int y = 0; y < kSize;) {
        int n = rows(kSize-y);
        assert(inside({0,y,kSize,n}));
        assert(n > 0 && n <= kRows);
        pixels += n*kSize;
        y += n;
        ++count;
    }
    assert(pixels == 217156 && count == 30);
    assert(!inside({0,464,kSize,16}) && inside({0,464,kSize,2}));
    assert(column(0) == 6 && column(465) == 471);
    uint8_t frame[15] = {0,0,1,0x81,0xd1,0x01,0xd1};
    Point p{};
    assert(decode(frame,p) == Touch::Contact && p.x == 465 && p.y == 465);
    ++frame[4];
    assert(decode(frame,p) == Touch::Invalid);
    frame[2] = 0;
    assert(decode(frame,p) == Touch::Released);
    frame[2] = 1;
    frame[3] = frame[4] = frame[5] = frame[6] = 0;
    assert(decode(frame,p) == Touch::Contact && p.x == 0 && p.y == 0);
    assert(transition(0,1)+transition(1,3)+transition(3,2)+transition(2,0) == 4);
    assert(transition(0,2)+transition(2,3)+transition(3,1)+transition(1,0) == -4);
    assert(transition(0,1)+transition(1,0) == 0 && transition(0,3) == 0);
    assert(battery_mv(1250) == 4000);
}
