#include "audio.h"
#include "board.h"
#include "signals.h"
#include <algorithm>
#include <cmath>
#include "driver/i2s_std.h"
#include "esp_check.h"
#include "esp_heap_caps.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/task.h"

namespace fls32 {
namespace {
constexpr char tag[] = "AUDIO";
constexpr int rate = 16000, block = 160, frames = 3 * rate;
i2c_master_dev_handle_t chip;
i2s_chan_handle_t tx, rx;
TaskHandle_t worker;
SemaphoreHandle_t idle;
int16_t samples[2 * block];
int16_t *recording;
bool ready, recorded;

esp_err_t start_i2s() {
    i2s_chan_config_t ch = I2S_CHANNEL_DEFAULT_CONFIG(I2S_NUM_0, I2S_ROLE_MASTER);
    ch.auto_clear_after_cb = true;
    ch.dma_desc_num = 6;
    ch.dma_frame_num = block;
    ESP_RETURN_ON_ERROR(i2s_new_channel(&ch, &tx, &rx), tag, "I2S allocation");
    i2s_std_config_t c{};
    c.clk_cfg = I2S_STD_CLK_DEFAULT_CONFIG(rate);
    c.clk_cfg.mclk_multiple = I2S_MCLK_MULTIPLE_256;
    c.slot_cfg = I2S_STD_PHILIPS_SLOT_DEFAULT_CONFIG(I2S_DATA_BIT_WIDTH_16BIT, I2S_SLOT_MODE_STEREO);
    c.gpio_cfg.mclk = kMclk;
    c.gpio_cfg.bclk = kBclk;
    c.gpio_cfg.ws = kWs;
    c.gpio_cfg.dout = kDout;
    c.gpio_cfg.din = kDin;
    ESP_RETURN_ON_ERROR(i2s_channel_init_std_mode(tx, &c), tag, "init TX");
    ESP_RETURN_ON_ERROR(i2s_channel_init_std_mode(rx, &c), tag, "init RX");
    ESP_RETURN_ON_ERROR(i2s_channel_enable(tx), tag, "enable TX");
    ESP_RETURN_ON_ERROR(i2s_channel_enable(rx), tag, "enable RX");
    vTaskDelay(pdMS_TO_TICKS(30));
    return ESP_OK;
}

bool reg(uint8_t addr, uint8_t value) {
    const uint8_t data[] = {addr, value};
    const auto err = i2c_master_transmit(chip, data, sizeof(data), 40);
    if (err != ESP_OK) ESP_LOGE(tag, "ES8311 reg %02X: %s", addr, esp_err_to_name(err));
    return err == ESP_OK;
}

bool configure() {
    if (!reg(0, 0x1f)) return false;
    vTaskDelay(pdMS_TO_TICKS(20));
    // FLS32 Knob173Check: external MCLK 4.096 MHz, slave, Philips 16-bit,
    // analog MIC1, ADC gain +12 dB, DAC muted at -12 dB.
    constexpr uint8_t init[][2] = {
        {0x00,0x00},{0x00,0x80},{0x01,0x3f},{0x02,0x00},
        {0x03,0x10},{0x04,0x10},{0x05,0x00},{0x06,0x03},
        {0x07,0x00},{0x08,0xff},{0x09,0x0c},{0x0a,0x0c},
        {0x31,0x60},{0x32,0xa7},{0x0d,0x01},{0x0e,0x02},
        {0x12,0x00},{0x13,0x10},{0x1c,0x6a},{0x37,0x08},
        {0x14,0x1a},{0x16,0x02},{0x17,0xbf}
    };
    for (const auto &pair : init)
        if (!reg(pair[0], pair[1])) return false;
    vTaskDelay(pdMS_TO_TICKS(280));
    return true;
}

bool transfer(bool output) {
    size_t bytes = 0;
    auto err = output ? i2s_channel_write(tx, samples, sizeof(samples), &bytes, 250)
                      : i2s_channel_read(rx, samples, sizeof(samples), &bytes, 250);
    if (err == ESP_OK && bytes == sizeof(samples)) return true;
    ESP_LOGE(tag, "I2S %s %s bytes=%u", output ? "TX" : "RX", esp_err_to_name(err), unsigned(bytes));
    return false;
}

bool record() {
    recorded = false;
    if (!recording) {
        recording = static_cast<int16_t*>(heap_caps_malloc(2 * frames * sizeof(int16_t),
                                                         MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT));
        if (!recording) {
            ESP_LOGE(tag, "No PSRAM recording buffer");
            return false;
        }
    }
    if (!reg(0x31, 0x60)) return false;
    for (int n = 0; n < 14; ++n) if (!transfer(false)) return false;
    ESP_LOGI(tag, "[QUIET] 1 s");
    Meter quiet[2]{}, speech[2]{};
    for (int pos = 0; pos < frames; pos += block) {
        if (pos == rate) ESP_LOGI(tag, "[SPEAK] MIC1 now, 2 s");
        if (!transfer(false)) return false;
        std::copy_n(samples, 2 * block, recording + 2 * pos);
        for (int i = 0; i < 2 * block; ++i)
            (pos < rate ? quiet : speech)[i % 2].add(samples[i]);
    }
    const int left = speech[0].rms(), right = speech[1].rms();
    const int slot = left > 0 ? 0 : 1;
    const int base = quiet[slot].rms(), talk = speech[slot].rms();
    ESP_LOGI(tag, "[MIC] slot=%c quiet=%d speech=%d RMS L=%d R=%d clipped=%d",
             slot ? 'R' : 'L', base, talk, left, right, speech[slot].clipped);
    if (!talk || speech[slot].clipped > rate / 5) {
        ESP_LOGW(tag, "No AC signal or heavy clipping, no replay. Check MIC1 and I2S DIN.");
        return false;
    }
    if (talk <= base * 2) ESP_LOGW(tag, "Weak contrast. Retry in a quiet room.");
    // Convert in place. Both source slots are at or beyond the write position.
    const int dc = int(speech[slot].sum / speech[slot].n);
    const int gain = std::clamp(2000 / talk, 1, 12);
    for (int i = 0; i < frames; ++i)
        recording[i] = int16_t(std::clamp((recording[2*i+slot] - dc) * gain, -15500, 15500));
    recorded = true;
    return true;
}

bool silence(int blocks) {
    std::fill_n(samples, 2*block, 0);
    for (int i = 0; i < blocks; ++i) if (!transfer(true)) return false;
    return true;
}

bool play(bool tone) {
    if (!tone && !recorded) {
        ESP_LOGW(tag, "No recording. Use m or r first.");
        return false;
    }
    if (!silence(8) || !reg(0x31, 0)) return false;
    ESP_LOGI(tag, "[PLAY] %s", tone ? "660 Hz / 880 Hz" : "MIC1");
    if (gpio_set_level(kAmp, 1) != ESP_OK || !silence(12)) return false;
    const int length = tone ? rate * 7 / 10 : frames;
    for (int pos = 0; pos < length; pos += block) {
        for (int i = 0; i < block; ++i) {
            const int t = pos + i;
            int16_t v = 0;
            if (tone) {
                const int n = t % 6400;
                if (n < 4800) {
                    const double env = std::min({1., n / 160., (4800-n) / 160.});
                    v = int16_t(5200 * env * std::sin(6.283185307 * (t < 6400 ? 660 : 880) * n / rate));
                }
            } else {
                v = recording[t];
            }
            samples[2*i] = samples[2*i+1] = v;
        }
        if (!transfer(true)) return false;
    }
    return silence(12);
}

void audio_task(void*) {
    for (;;) {
        uint32_t cmd = 0;
        if (xTaskNotifyWait(0, UINT32_MAX, &cmd, portMAX_DELAY) != pdTRUE) continue;
        // Start both clocks once, only after an explicit serial command.
        static const bool clocks = start_i2s() == ESP_OK;
        if (!clocks) {
            ESP_LOGE(tag, "I2S unavailable. Reset to retry.");
            xSemaphoreGive(idle);
            continue;
        }
        if (!ready) ready = configure();
        bool ok = ready;
        if (ok && (cmd == 'r' || cmd == 'm')) ok = record();
        if (ok && cmd != 'm') ok = play(cmd == 't');
        // Always drop PA_EN, including short I2S writes and I2C failures.
        ESP_ERROR_CHECK(gpio_set_level(kAmp, 0));
        if (!reg(0x31, 0x60)) ready = ok = false;
        ESP_LOGI(tag, "%s, PA off", ok ? "Transfer done" : "Check audio");
        xSemaphoreGive(idle);
    }
}
}  // namespace

void prepare_audio(i2c_master_dev_handle_t codec) {
    chip = codec;
    idle = xSemaphoreCreateBinary();
    if (!idle || xTaskCreate(audio_task, "audio_check", 6144, nullptr, 4, &worker) != pdPASS) {
        ESP_LOGE(tag, "Audio task unavailable");
        return;
    }
    xSemaphoreGive(idle);
}
void request_audio(char cmd) {
    if (!worker) {
        ESP_LOGW(tag, "Audio unavailable, check ES8311 ID and reset");
        return;
    }
    if (xSemaphoreTake(idle, 0) != pdTRUE) {
        ESP_LOGW(tag, "Busy, wait for PA off");
        return;
    }
    xTaskNotify(worker, uint32_t(cmd), eSetValueWithOverwrite);
}
}  // namespace fls32
