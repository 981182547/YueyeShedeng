#include "../main/light_state.h"
#include <cassert>
#include <iostream>
int main() {
  spotlight::LightState state;
  state.Group(8, 1);
  assert(state.mask == 0x1000);
  state.Group(1, 3);
  assert(state.mask == 0x1004);
  state.Group(8, 4);
  assert(state.flash == 8 && state.mask == 0x1004);
  state.Group(8, 2);
  assert(state.flash == 0 && state.mask == 0x2004);
  state.Group(0x80, 5);
  assert(state.dim == 0x80 && state.mask == 0x30002004);
  state.Group(255, 0);
  assert(state.mask == 0 && state.flash == 0 && state.dim == 0);
  state.Group(255, 1);
  assert(state.mask == 0x11111111);
  auto before = state.mask;
  state.Group(255, 8);
  assert(state.mask == before);
  state.party = true;
  state.Toggle(3, 3);
  assert(!state.party && state.mask == 0x11114111);
  state.Toggle(3, 3);
  assert(state.mask == 0x11110111);
  state.Group(128, 4);
  state.ToggleChannel(30);
  assert(!state.flash && (state.mask >> 28) == 5);
  state.ToggleChannel(31);
  assert((state.mask >> 28) == 5);
  std::cout << "LIGHT_STATE_TESTS_PASSED\n";
}
