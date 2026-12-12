#include "port.h"
#include "esp_heap_caps.h"
#include "esp_log.h"
#include "esp_timer.h"

namespace spotlight {
namespace {
ojoy::Screen *screen_;
ojoy::Devices *devices_;
bool flush_ok_ = true;
uint32_t flush_count_ = 0, last_count_ = 0;
} // namespace
bool InitUiPort(ojoy::Screen &screen, ojoy::Devices &devices) {
  screen_ = &screen;
  devices_ = &devices;
  lv_init();
  lv_tick_set_cb([]() -> uint32_t { return esp_timer_get_time() / 1000; });
  auto *display = lv_display_create(480, 480);
  if (!display)
    return false;
  constexpr size_t bytes = 480 * 48 * 2;
  void *buffer = heap_caps_malloc(bytes, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
  if (!buffer)
    return false;
  lv_display_set_color_format(display, LV_COLOR_FORMAT_RGB565);
  lv_display_set_buffers(display, buffer, nullptr, bytes,
                         LV_DISPLAY_RENDER_MODE_PARTIAL);
  lv_display_set_flush_cb(
      display, [](lv_display_t *d, const lv_area_t *a, uint8_t *map) {
        const auto error =
            screen_->Blit(a->x1, a->y1, a->x2 - a->x1 + 1, a->y2 - a->y1 + 1,
                          reinterpret_cast<uint16_t *>(map),
                          lv_display_get_buf_active(d)->header.stride / 2);
        if (error != ESP_OK) {
          flush_ok_ = false;
          ESP_LOGE("SPOTLIGHT-UI", "Display transfer failed: %s",
                   esp_err_to_name(error));
        }
        ++flush_count_;
        if (lv_display_flush_is_last(d))
          ++last_count_;
        lv_display_flush_ready(d);
      });
  auto *input = lv_indev_create();
  if (!input)
    return false;
  lv_indev_set_type(input, LV_INDEV_TYPE_POINTER);
  lv_indev_set_read_cb(input, [](lv_indev_t *, lv_indev_data_t *data) {
    auto point = devices_->Touch();
    data->state = point.down ? LV_INDEV_STATE_PRESSED : LV_INDEV_STATE_RELEASED;
    data->point.x = point.x;
    data->point.y = point.y;
  });
  return true;
}
void UiTick() { lv_timer_handler(); }
bool RefreshUiNow() {
  if (!screen_ || !screen_->ready())
    return false;
  auto *active = lv_screen_active();
  if (!active)
    return false;
  // A successful empty refresh is not evidence that this page reached the LCD.
  // Force a full frame; Blit waits for each DMA completion before returning.
  lv_obj_invalidate(active);
  const auto before = flush_count_, last = last_count_;
  flush_ok_ = true;
  lv_refr_now(nullptr);
  return flush_ok_ && screen_->ready() && flush_count_ > before &&
         last_count_ > last;
}
} // namespace spotlight
