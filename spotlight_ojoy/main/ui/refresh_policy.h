#pragma once
#include "display_transfer.h"
#include "lvgl.h"
#include <cstddef>

namespace spotlight {
// Shared with the host renderer: same mode, buffer size, invalidation rounding.
constexpr size_t kUiBufferBytes = ojoy::display::kWidth * 48 * sizeof(uint16_t);
inline void ConfigureDisplayRefresh(lv_display_t *display, void *buffer) {
  lv_display_set_color_format(display, LV_COLOR_FORMAT_RGB565);
  lv_display_set_buffers(display, buffer, nullptr, kUiBufferBytes,
                         LV_DISPLAY_RENDER_MODE_PARTIAL);
  lv_display_add_event_cb(
      display,
      [](lv_event_t *e) {
        auto *area = static_cast<lv_area_t *>(lv_event_get_param(e));
        ojoy::display::RoundArea(area->x1, area->y1, area->x2, area->y2);
      },
      LV_EVENT_INVALIDATE_AREA, nullptr);
}
} // namespace spotlight
