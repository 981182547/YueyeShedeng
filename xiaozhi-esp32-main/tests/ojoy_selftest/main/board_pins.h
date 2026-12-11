#pragma once

#include "driver/gpio.h"

// Sources: oj_ojoy/board.json and OJoy_tests/{ES8311,QMI8658C,PCF85063}_test.
namespace ojoy {
constexpr int kWidth = 480;
constexpr int kHeight = 480;
constexpr int kSampleRate = 16000;
constexpr gpio_num_t kSda = GPIO_NUM_5;
constexpr gpio_num_t kScl = GPIO_NUM_4;
constexpr gpio_num_t kMclk = GPIO_NUM_6;
constexpr gpio_num_t kBclk = GPIO_NUM_14;
constexpr gpio_num_t kWs = GPIO_NUM_12;
constexpr gpio_num_t kDout = GPIO_NUM_11;  // ESP -> ES8311 DSDIN, not GPIO13.
constexpr gpio_num_t kDin = GPIO_NUM_13;   // ES8311 ASDOUT -> ESP.
constexpr gpio_num_t kAmp = GPIO_NUM_9;    // AW8010 active HIGH; default muted.
constexpr gpio_num_t kLcdCs = GPIO_NUM_45;
constexpr gpio_num_t kLcdClk = GPIO_NUM_17;
constexpr gpio_num_t kLcdD0 = GPIO_NUM_8;
constexpr gpio_num_t kLcdD1 = GPIO_NUM_16;
constexpr gpio_num_t kLcdD2 = GPIO_NUM_15;
constexpr gpio_num_t kLcdD3 = GPIO_NUM_18;
constexpr gpio_num_t kLcdReset = GPIO_NUM_7;
constexpr gpio_num_t kTouchSda = GPIO_NUM_21;
constexpr gpio_num_t kTouchScl = GPIO_NUM_47;
constexpr gpio_num_t kTouchReset = GPIO_NUM_48;
constexpr gpio_num_t kTouchInt = GPIO_NUM_10;
constexpr gpio_num_t kBoot = GPIO_NUM_0;
constexpr gpio_num_t kButton = GPIO_NUM_46;
// GPIO46 is input-only, with no software pull-up/down on ESP32-S3.
// Observe its actual idle level at startup; do not drive it as an output.
constexpr uint8_t kCodecAddress = 0x18;
constexpr uint8_t kTouchAddress = 0x2e;
constexpr uint8_t kRtcAddress = 0x51;
constexpr uint8_t kGaugeAddress = 0x55;
}  // namespace ojoy
