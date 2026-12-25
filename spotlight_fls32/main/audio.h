#pragma once
#include "driver/i2c_master.h"

namespace fls32 {
void prepare_audio(i2c_master_dev_handle_t codec);
void request_audio(char cmd);
}  // namespace fls32
