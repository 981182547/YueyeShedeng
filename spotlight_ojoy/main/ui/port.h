#pragma once
#include "hardware.h"
#include "ui.h"

namespace spotlight {
bool InitUiPort(ojoy::Screen &screen, ojoy::Devices &devices,
                std::function<void()> on_release = {});
void UiTick();
bool RefreshUiNow();
} // namespace spotlight
