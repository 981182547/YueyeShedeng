#pragma once
#include "hardware.h"
#include "ui.h"

namespace spotlight {
bool InitUiPort(ojoy::Screen &screen, ojoy::Devices &devices);
void UiTick();
bool RefreshUiNow();
} // namespace spotlight
