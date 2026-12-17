#pragma once
#include "driver/gpio.h"

// SCH 旋钮 1.73 FLS32_3, U5 GPIO numbers (not module pad numbers).
namespace fls32 {
constexpr auto kEncA = GPIO_NUM_1, kEncB = GPIO_NUM_2;
constexpr auto kBattery = GPIO_NUM_3;  // ADC1_CH2, R8 / R35
constexpr auto kSda = GPIO_NUM_41, kScl = GPIO_NUM_42;
constexpr auto kCs = GPIO_NUM_9, kClk = GPIO_NUM_17, kTe = GPIO_NUM_10;
constexpr auto kD0 = GPIO_NUM_16, kD1 = GPIO_NUM_15, kD2 = GPIO_NUM_8, kD3 = GPIO_NUM_18;
constexpr auto kLcdReset = GPIO_NUM_47, kTouchReset = GPIO_NUM_45, kTouchInt = GPIO_NUM_39;
constexpr auto kMclk = GPIO_NUM_6, kBclk = GPIO_NUM_14, kWs = GPIO_NUM_12;
constexpr auto kDout = GPIO_NUM_11, kDin = GPIO_NUM_13, kAmp = GPIO_NUM_38;
constexpr auto kAsrTx = GPIO_NUM_5, kAsrRx = GPIO_NUM_21;  // ESP perspective
constexpr auto kUsbDm = GPIO_NUM_19, kUsbDp = GPIO_NUM_20;
constexpr auto kConsoleTx = GPIO_NUM_43, kConsoleRx = GPIO_NUM_44, kBoot = GPIO_NUM_0;
constexpr int kTouch = 0x15, kCodec = 0x18, kImu = 0x6b;

constexpr bool unique_pins() {
    constexpr gpio_num_t pins[] = {
        kEncA, kEncB, kBattery, kSda, kScl, kCs, kClk, kTe, kD0, kD1, kD2, kD3,
        kLcdReset, kTouchReset, kTouchInt, kMclk, kBclk, kWs, kDout, kDin, kAmp,
        kAsrTx, kAsrRx, kUsbDm, kUsbDp, kConsoleTx, kConsoleRx, kBoot};
    unsigned long long mask = 0;
    for (auto pin : pins) {
        if (pin >= 26 && pin <= 37) return false;  // reserved on N16R8
        const auto bit = 1ULL << pin;
        if (mask & bit) return false;
        mask |= bit;
    }
    return true;
}
static_assert(unique_pins(), "Check FLS32 pin assignment");
}  // namespace fls32
