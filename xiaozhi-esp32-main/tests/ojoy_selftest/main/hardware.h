#pragma once

#include <array>
#include <atomic>
#include "board_pins.h"
#include "driver/i2c_master.h"
#include "driver/i2s_std.h"
#include "esp_codec_dev.h"
#include "esp_codec_dev_defaults.h"
#include "esp_lcd_panel_io.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "test_math.h"

namespace ojoy {
class Devices {
public:
    esp_err_t Init();
    void Scan();
    bool Read(uint8_t address, uint8_t reg, uint8_t* out, size_t size);
    bool Write(uint8_t address, uint8_t reg, uint8_t value);
    TouchPoint Touch();
    bool ReadTouch(TouchPoint& point, int timeout_ms = 6);
    bool present(uint8_t address) const { return present_[address]; }
    bool imu_ok() const { return imu_ok_; }
    uint8_t imu_address() const { return imu_address_; }
    i2c_master_bus_handle_t main_bus() const { return main_bus_; }

private:
    i2c_master_bus_handle_t main_bus_ = nullptr;
    i2c_master_bus_handle_t touch_bus_ = nullptr;
    std::array<i2c_master_dev_handle_t, 128> devices_{};
    std::array<bool, 128> present_{};
    i2c_master_dev_handle_t touch_ = nullptr;
    uint8_t imu_address_ = 0;
    bool imu_ok_ = false;
};

class Screen {
public:
    esp_err_t Init();
    void Clear(uint16_t color);
    void Rect(int x, int y, int w, int h, uint16_t color);
    void Text(int x, int y, const char* text, uint16_t color, int scale = 2);
    esp_err_t Flush();
    // Synchronous partial RGB565 transfer used by the independent LVGL UI.
    esp_err_t Blit(int x, int y, int width, int height, const uint16_t* pixels, int stride_pixels = 0);
    esp_err_t Brightness(uint8_t value);
    bool ready() const { return pixels_ != nullptr && io_ != nullptr && ready_; }

private:
    esp_err_t Command(uint8_t command, const void* data, size_t size);
    static bool ColorDone(esp_lcd_panel_io_handle_t, esp_lcd_panel_io_event_data_t*, void*);
    esp_lcd_panel_io_handle_t io_ = nullptr;
    SemaphoreHandle_t done_ = nullptr;
    uint16_t* pixels_ = nullptr;
    uint16_t* bounce_ = nullptr;
    bool ready_ = false;
};

enum class AudioPhase { Missing, Meter, Tone, Recording, Playback, Failed };
class Audio {
public:
    esp_err_t Init(i2c_master_bus_handle_t bus);
    void Run();  // Sole owner of I2S reads/writes after initialization.
    bool Request(bool record);
    // For the independent voice firmware; it must not start Run() concurrently.
    esp_err_t ReadPcm(int16_t* data, int samples) { return Transfer(true, data, samples); }
    esp_err_t WritePcm(int16_t* data, int samples) { return Transfer(false, data, samples); }
    void SetVolume(int value) { volume.store(value); }
    esp_err_t ApplyVolume() { return esp_codec_dev_set_out_vol(codec_, volume.load()) == 0 ? ESP_OK : ESP_FAIL; }
    std::atomic<AudioPhase> phase{AudioPhase::Missing};
    std::atomic<int> rms{0}, peak{0}, clipped{0}, progress{0}, volume{45}, loops{0};
    std::atomic<int> last_error{0};
    std::atomic<int> request{0};

private:
    esp_err_t Transfer(bool input, int16_t* pcm, int samples);
    esp_err_t Tones();
    esp_err_t RecordPlayback();
    void FinishOutput();
    esp_codec_dev_handle_t codec_ = nullptr;
    i2s_chan_handle_t tx_ = nullptr;
    i2s_chan_handle_t rx_ = nullptr;
    int16_t* recording_ = nullptr;
};
}  // namespace ojoy
