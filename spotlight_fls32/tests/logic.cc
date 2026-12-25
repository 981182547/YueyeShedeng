#include "../main/geometry.h"
#include "../main/signals.h"
#include <cassert>
using namespace fls32;

int main() {
    assert(command_byte(0x67) == 'g' && command_byte('G') == 'g');
    assert(command_byte('?') == '?' && command_byte('R') == 'r');
    assert(command_byte('\r') == 0 && command_byte('\n') == 0);
    assert(command_byte(0xff) == '!');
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
    const uint8_t packet[12] = {0,16,0,240,0,0,0,64,0,192,0,128};
    const auto m = decode_motion(packet);
    assert(m.ax == 1 && m.ay == -1 && m.az == 0);
    assert(m.gx == 256 && m.gy == -256 && m.gz == -512);
    Meter dc{}, wave{}, extremes{};
    for (int i = 0; i < 32000; ++i) {
        dc.add(18000);
        wave.add(i % 2 ? -900 : 1100);
        extremes.add(i % 2 ? -32768 : 32767);
    }
    assert(dc.rms() == 0 && wave.rms() == 1000);
    assert(extremes.rms() == 32767 && extremes.clipped == 32000);
}
