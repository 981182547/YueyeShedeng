#pragma once
#include <cstdint>

namespace spotlight {
struct LightState {
  uint32_t mask = 0;
  uint8_t flash = 0, dim = 0, brightness = 100;
  bool party = false;
  void Toggle(int group, int mode) {
    if (group < 0 || group >= 8) return;
    const bool lit = (mask >> (group * 4)) & 7;
    Group(1 << group, lit && !party ? 0 : mode);
  }
  void ToggleChannel(int channel) {
    if (channel < 0 || channel >= 32 || channel % 4 == 3) return;
    mask ^= uint32_t(1) << channel;
    flash &= ~(1 << (channel / 4));
    dim &= ~(1 << (channel / 4));
    party = false;
  }
  void Group(uint8_t groups, int act) {
    if (act < 0 || act > 5)
      return;
    for (int g = 0; g < 8; ++g) {
      if (!(groups & (1 << g)))
        continue;
      mask &= ~(uint32_t(7) << (g * 4));
      flash &= ~(1 << g);
      dim &= ~(1 << g);
      if (act)
        mask |= uint32_t(act == 2 ? 2 : (act == 3 ? 4 : act == 5 ? 3 : 1)) << (g * 4);
      if (act == 4)
        flash |= 1 << g;
      if (act == 5)
        dim |= 1 << g;
    }
    party = false;
  }
};
} // namespace spotlight
