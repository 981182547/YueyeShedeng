#include "port.h"
#include "esp_heap_caps.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "esp_intr_alloc.h"
#include "freertos/task.h"
#include "input_policy.h"
#include "refresh_policy.h"
#include <mutex>

namespace spotlight {
namespace {
ojoy::Screen *screen_;
ojoy::Devices *devices_;
bool flush_ok_ = true;
uint32_t flush_count_ = 0, last_count_ = 0;
TouchEvents touches_;
std::mutex touch_mutex_;
std::function<void()> on_release_;
void IRAM_ATTR TouchInterrupt(void *context) {
  BaseType_t woke = pdFALSE;
  vTaskNotifyGiveFromISR(static_cast<TaskHandle_t>(context), &woke);
  if (woke)
    portYIELD_FROM_ISR();
}
void TouchTask(void *) {
  auto error = gpio_install_isr_service(ESP_INTR_FLAG_IRAM);
  if (error == ESP_OK || error == ESP_ERR_INVALID_STATE) {
    error = gpio_set_intr_type(ojoy::kTouchInt, GPIO_INTR_NEGEDGE);
    if (error == ESP_OK)
      error = gpio_isr_handler_add(ojoy::kTouchInt, TouchInterrupt,
                                   xTaskGetCurrentTaskHandle());
    if (error == ESP_OK)
      error = gpio_intr_enable(ojoy::kTouchInt);
  }
  ESP_LOGI("SPOTLIGHT-UI", "Touch core=%d GPIO10 IRQ=%s, fallback=%u ms",
           xPortGetCoreID(), esp_err_to_name(error), unsigned(kTouchPollMs));
  while (true) {
    ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(kTouchPollMs));
    ojoy::TouchPoint point{};
    const bool valid = devices_->ReadTouch(point);
    bool released;
    {
      std::lock_guard<std::mutex> guard(touch_mutex_);
      released = touches_.Sample(valid, point, esp_timer_get_time() / 1000);
    }
    // No LVGL/network work here. Voice release must not wait for a screen DMA.
    if (released && on_release_)
      on_release_();
  }
}
} // namespace
bool InitUiPort(ojoy::Screen &screen, ojoy::Devices &devices,
                std::function<void()> on_release) {
  screen_ = &screen;
  devices_ = &devices;
  on_release_ = std::move(on_release);
  lv_init();
  lv_tick_set_cb([]() -> uint32_t { return esp_timer_get_time() / 1000; });
  auto *display = lv_display_create(480, 480);
  if (!display)
    return false;
  void *buffer =
      heap_caps_malloc(kUiBufferBytes, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
  if (!buffer)
    return false;
  ConfigureDisplayRefresh(display, buffer);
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
  ConfigureTouchInput(input);
  lv_indev_set_read_cb(input, [](lv_indev_t *, lv_indev_data_t *data) {
    std::lock_guard<std::mutex> guard(touch_mutex_);
    ReportTouch(data, touches_.Read(lv_tick_get()));
  });
  return xTaskCreatePinnedToCore(TouchTask, "touch", 4096, nullptr, 4, nullptr,
                                 0) == pdPASS;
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
