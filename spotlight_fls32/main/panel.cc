#include "panel.h"
#include "board.h"
#include <cstdlib>
#include "driver/spi_master.h"
#include "esp_heap_caps.h"
#include "esp_lcd_panel_io.h"
#include "esp_lcd_io_spi.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"

namespace fls32 {
namespace {
esp_lcd_panel_io_handle_t io;
SemaphoreHandle_t done;
uint16_t *tile;
Point last{-1,-1};

bool complete(esp_lcd_panel_io_handle_t, esp_lcd_panel_io_event_data_t*, void*) {
    BaseType_t woke = pdFALSE;
    xSemaphoreGiveFromISR(done, &woke);
    return woke == pdTRUE;
}

void command(int cmd, const void *data = nullptr, size_t len = 0) {
    ESP_ERROR_CHECK(esp_lcd_panel_io_tx_param(io, 0x02000000 | (cmd << 8), data, len));
}
void reg(int cmd, uint8_t data) { command(cmd, &data, 1); }
void window(int cmd, int first, int end) {
    const uint8_t addr[] = {uint8_t(first >> 8), uint8_t(first),
                            uint8_t(end >> 8), uint8_t(end)};
    command(cmd, addr, sizeof(addr));
}

// The two rings reveal alignment, the amber index marks the top.
// Left to right: red, green, blue. The marker persists after release.
uint16_t pixel(int x, int y, Point p) {
    const int dx = 2*x - (kSize-1), dy = 2*y - (kSize-1);
    const int r2 = dx*dx + dy*dy;
    if (p.x >= 0) {
        const int u = std::abs(x - p.x), v = std::abs(y - p.y);
        const int d = u*u + v*v;
        if ((d >= 196 && d <= 256) || (u <= 1 && v <= 10) || (v <= 1 && u <= 10))
            return 0xffff;
        if (d >= 169 && d <= 289) return 0x0000;
    }
    if (r2 > 462*462) return 0;
    if (r2 >= 456*456 || (r2 >= 420*420 && r2 <= 422*422)) return 0x267b;
    if (dy < -372 && std::abs(dx) < -dy-371) return 0xfd03;
    if (std::abs(dy) < 56 && std::abs(dx) < 300) {
        if (dx < -104) return 0xf800;
        if (std::abs(dx) < 96) return 0x07e0;
        if (dx > 104) return 0x001f;
    }
    if (std::abs(dx) < 3 || std::abs(dy) < 3) return 0x8451;
    if (x % 58 == 0 || y % 58 == 0) return 0x21a7;
    return 0x0863;
}

void paint(Rect rect, Point p) {
    ESP_ERROR_CHECK(inside(rect) ? ESP_OK : ESP_ERR_INVALID_ARG);
    for (int y = rect.y; y < rect.y + rect.h;) {
        const int n = rows(rect.y + rect.h - y);
        uint16_t *out = tile;
        for (int j = y; j < y+n; ++j)
            for (int x = rect.x; x < rect.x + rect.w; ++x)
                *out++ = __builtin_bswap16(pixel(x, j, p));
        window(0x2a, column(rect.x), column(rect.x + rect.w - 1));
        window(0x2b, y, y+n-1);
        ESP_ERROR_CHECK(esp_lcd_panel_io_tx_color(io, 0x32002c00, tile,
                                                  rect.w * n * sizeof(uint16_t)));
        // A timeout must never let a second transfer overwrite an owned tile.
        ESP_ERROR_CHECK(xSemaphoreTake(done, pdMS_TO_TICKS(250)) == pdTRUE
                        ? ESP_OK : ESP_ERR_TIMEOUT);
        y += n;
    }
}

void patch(Point center, Point marker) {
    // Align both ends to even pixels for DMA, including at the right edge.
    const int x = std::max(0, center.x - 17) & ~1;
    const int y = std::max(0, center.y - 17);
    const int end = std::min(kSize, center.x + 19) & ~1;
    paint({x,y,end-x,std::min(kSize, center.y+18)-y}, marker);
}
}  // namespace

void mark(Point p) {
    if (!inside({p.x,p.y,1,1}) || (last.x == p.x && last.y == p.y)) return;
    if (last.x >= 0) patch(last, p);
    patch(p, p);
    last = p;
}

void set_brightness(int level) {
    reg(0x51, uint8_t(std::clamp(level, 24, 160)));
}

void start_panel() {
    done = xSemaphoreCreateBinary();
    constexpr size_t bytes = kSize * kRows * sizeof(uint16_t);
    tile = static_cast<uint16_t*>(heap_caps_malloc(bytes, MALLOC_CAP_INTERNAL | MALLOC_CAP_DMA));
    ESP_ERROR_CHECK(done && tile ? ESP_OK : ESP_ERR_NO_MEM);
    spi_bus_config_t b{};
    b.sclk_io_num = kClk;
    b.data0_io_num = kD0;
    b.data1_io_num = kD1;
    b.data2_io_num = kD2;
    b.data3_io_num = kD3;
    b.max_transfer_sz = bytes;
    ESP_ERROR_CHECK(spi_bus_initialize(SPI2_HOST, &b, SPI_DMA_CH_AUTO));
    esp_lcd_panel_io_spi_config_t cfg{};
    cfg.cs_gpio_num = kCs;
    cfg.dc_gpio_num = GPIO_NUM_NC;
    cfg.spi_mode = 0;
    cfg.pclk_hz = 40000000;
    cfg.trans_queue_depth = 1;
    cfg.lcd_cmd_bits = 32;
    cfg.lcd_param_bits = 8;
    cfg.flags.quad_mode = true;
    cfg.on_color_trans_done = complete;
    ESP_ERROR_CHECK(esp_lcd_new_panel_io_spi(SPI2_HOST, &cfg, &io));

    // RST was asserted by app_main before bus setup.
    ESP_ERROR_CHECK(gpio_set_level(kLcdReset, 1));
    vTaskDelay(pdMS_TO_TICKS(120));
    reg(0xfe, 0);
    command(0x11);
    vTaskDelay(pdMS_TO_TICKS(120));
    reg(0x35, 0);
    reg(0xfe, 0);
    reg(0xc4, 0x80);
    reg(0x3a, 0x55);
    reg(0x53, 0x20);
    reg(0x63, 0xff);
    set_brightness(80);
    reg(0x58, 0x07);
    vTaskDelay(pdMS_TO_TICKS(10));
    paint({0,0,kSize,kSize}, last);
    command(0x29);
    ESP_LOGI("FLS32", "QSPI sent 466x466; check rings and RGB visually");
}
}  // namespace fls32
