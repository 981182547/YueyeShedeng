#include "../main/ui/touch_events.h"
#include <cassert>
#include <cstdio>

int main() {
  using spotlight::TouchEvents;
  TouchEvents touch;
  assert(!touch.Sample(true, {true, 340, 235}, 10));
  assert(touch.Sample(true, {false, 0, 0}, 20));
  auto press = touch.Read(100), release = touch.Read(100);
  assert(press.point.down && press.more && press.timestamp == 10);
  assert(!release.point.down && !release.more && release.timestamp == 20);
  assert(release.point.x == 340 && release.point.y == 235);
  assert(touch.Read(105).point.x == 340);
  touch.Sample(true, {true, 170, 235}, 110);
  touch.Read(110);
  assert(!touch.Sample(false, {}, 120));
  assert(touch.Read(120).point.down); // A single bus error is not a finger-up.
  assert(touch.Sample(false, {}, 160));
  assert(
      !touch.Read(160).point.down); // Failed reads cannot latch a microphone.
  touch.Sample(true, {true, 170, 235}, 170);
  assert(!touch.Read(170).point.down); // Recovery requires a real lift.
  touch.Sample(true, {false, 0, 0}, 180);
  touch.Sample(true, {true, 170, 235}, 190);
  assert(touch.Read(190).point.down);
  for (int i = 0; i < 40; ++i)
    touch.Sample(true, {true, 171 + i, 235}, 200 + i);
  assert(touch.overflows() == 1);
  assert(!touch.Read(250).point.down);
  touch.Sample(true, {true, 300, 235}, 255);
  assert(!touch.Read(255).point.down);
  touch.Sample(true, {false, 0, 0}, 260);
  touch.Sample(true, {true, 300, 235}, 270);
  assert(touch.Read(270).point.down);
  touch.Sample(true, {false, 0, 0}, 280);
  assert(!touch.Read(280).point.down);
  TouchEvents wrap;
  wrap.Sample(true, {true, 10, 20}, 0xfffffff0u);
  wrap.Read(0xfffffff0u);
  assert(!wrap.Sample(false, {}, 10));
  assert(wrap.Sample(false, {}, 40)); // Timeout also works across tick wrap.
  assert(!wrap.Read(40).point.down);
  std::puts("TOUCH_EVENTS_TESTS_PASSED");
}
