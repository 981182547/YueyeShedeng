#pragma once
#include "lvgl.h"
#include "touch_events.h"

namespace spotlight {
constexpr uint32_t kTouchPollMs = 5;
inline void ConfigureTouchInput(lv_indev_t *input) {
  lv_indev_set_type(input, LV_INDEV_TYPE_POINTER);
  lv_timer_set_period(lv_indev_get_read_timer(input), kTouchPollMs);
}
inline void ReportTouch(lv_indev_data_t *data, const TouchEvent &event) {
  data->point.x = event.point.x;
  data->point.y = event.point.y;
  data->state =
      event.point.down ? LV_INDEV_STATE_PRESSED : LV_INDEV_STATE_RELEASED;
  data->timestamp = event.timestamp;
  data->continue_reading = event.more;
}
} // namespace spotlight
