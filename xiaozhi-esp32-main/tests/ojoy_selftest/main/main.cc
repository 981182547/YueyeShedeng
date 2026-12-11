#include "hardware.h"

#include <fcntl.h>
#include <unistd.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include "esp_flash.h"
#include "esp_heap_caps.h"
#include "esp_log.h"
#include "esp_psram.h"
#include "esp_timer.h"

namespace {
using namespace ojoy;
constexpr char kTag[] = "SELFTEST";
constexpr uint16_t kWhite = 0xffff, kGreen = 0x07e0, kRed = 0xf800;
constexpr uint16_t kCyan = 0x07ff, kGray = 0x8410, kBlue = 0x001f, kYellow = 0xffe0;
Devices devices;
Screen screen;
Audio audio;
bool psram_pass = false;
uint32_t flash_bytes = 0;
int touch_count = 0, boot_count = 0, button_count = 0;
TouchPoint last_touch;
bool touch_was_down = false;
int64_t color_started = -1;
int brightness_step = 1;

bool MemoryTest() {
    constexpr size_t kWords = 64 * 1024;
    auto* scratch =
        static_cast<uint32_t*>(heap_caps_malloc(kWords * 4, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT));
    if (!scratch)
        return false;
    volatile uint32_t* words = scratch;  // Force physical writes/readback in optimized builds.
    bool okay = true;
    for (uint32_t pattern : {0x55aa55aaU, 0xaa55aa55U}) {
        for (size_t i = 0; i < kWords; ++i)
            words[i] = pattern ^ static_cast<uint32_t>(i);
        for (size_t i = 0; i < kWords; ++i) {
            if (words[i] != (pattern ^ static_cast<uint32_t>(i))) {
                okay = false;
                break;
            }
        }
    }
    heap_caps_free(scratch);
    return okay;
}

void Help() {
    ESP_LOGI(kTag,
             "Commands: t=tone, r=record/play 3s, c=RGB screen, i=I2C rescan, b=brightness, "
             "+/-=volume, h=help");
    ESP_LOGI(kTag,
             "BOOT(GPIO0)=tone; BTN(GPIO46)=record/play. Screen buttons: TONE / REC PLAY / RGB / "
             "RESCAN");
    ESP_LOGI(kTag,
             "No WiFi/BLE/cloud; no light/motor outputs. Do not judge speaker/mic PASS from I2C "
             "ACK alone.");
}

void Command(char command) {
    if (command == 't' || command == 'r') {
        if (!audio.Request(command == 'r'))
            ESP_LOGW(kTag, "Audio unavailable or busy; wait for METER, or inspect audio error");
    } else if (command == 'c') {
        color_started = esp_timer_get_time();
    } else if (command == 'i') {
        devices.Scan();
    } else if (command == '+' || command == '-') {
        const int volume = std::clamp(audio.volume.load() + (command == '+' ? 10 : -10), 5, 75);
        audio.SetVolume(volume);
        ESP_LOGI(kTag, "Output volume=%d (applied to next playback)", volume);
    } else if (command == 'b') {
        constexpr uint8_t levels[]{32, 128, 224};
        brightness_step = (brightness_step + 1) % 3;
        ESP_LOGI(kTag, "Screen brightness=%u result=%s", levels[brightness_step],
                 esp_err_to_name(screen.Brightness(levels[brightness_step])));
    } else if (command == 'h') {
        Help();
    }
}

struct ButtonState {
    gpio_num_t pin;
    int idle;
    int stable;
    int raw;
    int64_t changed = 0;
    int count = 0;

    void Poll(int64_t now, char action) {
        const int level = gpio_get_level(pin);
        if (level != raw) {
            raw = level;
            changed = now;
        }
        if (raw != stable && now - changed >= 40000) {
            stable = raw;
            ESP_LOGI(kTag, "BUTTON GPIO%d level=%d", pin, stable);
            if (stable != idle) {
                ++count;
                Command(action);
            }
        }
    }
};

void Sensors(char* rtc, size_t rtc_size, char* imu, size_t imu_size, char* battery,
             size_t battery_size) {
    uint8_t clock[7]{};
    if (devices.Read(kRtcAddress, 0x04, clock, sizeof(clock))) {
        const int second = DecodeBcd(clock[0] & 0x7f);
        const int minute = DecodeBcd(clock[1] & 0x7f);
        const int hour = DecodeBcd(clock[2] & 0x3f);
        if (clock[0] & 0x80)
            std::snprintf(rtc, rtc_size, "RTC OSC STOP/UNSET");
        else if (second < 0 || second > 59 || minute < 0 || minute > 59 || hour < 0 || hour > 23)
            std::snprintf(rtc, rtc_size, "RTC INVALID BCD");
        else
            std::snprintf(rtc, rtc_size, "RTC %02d:%02d:%02d", hour, minute, second);
    } else
        std::snprintf(rtc, rtc_size, "RTC MISSING/READ ERR");

    uint8_t motion[12]{};
    if (devices.imu_ok() && devices.Read(devices.imu_address(), 0x35, motion, sizeof(motion))) {
        const double x = SignedLe16(motion) / 4096.0;
        const double y = SignedLe16(motion + 2) / 4096.0;
        const double z = SignedLe16(motion + 4) / 4096.0;
        static unsigned report = 0;
        if ((report++ % 4) == 0) {
            ESP_LOGI(kTag, "IMU accel[g]=%.3f,%.3f,%.3f gyro[dps]=%.2f,%.2f,%.2f", x, y, z,
                     SignedLe16(motion + 6) / 64.0, SignedLe16(motion + 8) / 64.0,
                     SignedLe16(motion + 10) / 64.0);
        }
        const double norm = std::sqrt(x * x + y * y + z * z);
        if (norm < 0.01)
            std::snprintf(imu, imu_size, "IMU NO ACCEL DATA");
        else {
            const double roll = std::atan2(y, z) * 57.2957795;
            const double pitch = std::atan2(-x, std::sqrt(y * y + z * z)) * 57.2957795;
            std::snprintf(imu, imu_size, "IMU R%+.0f P%+.0f", roll, pitch);
        }
    } else
        std::snprintf(imu, imu_size, "IMU MISSING/READ ERR");

    uint8_t soc[2]{}, volts[2]{};
    if (devices.Read(kGaugeAddress, 0x2c, soc, 2) && devices.Read(kGaugeAddress, 0x08, volts, 2)) {
        const unsigned percentage = soc[0] | (soc[1] << 8);
        const unsigned mv = volts[0] | (volts[1] << 8);
        if (percentage <= 100 && mv >= 2000 && mv <= 5000)
            std::snprintf(battery, battery_size, "BAT %u%% %uMV", percentage, mv);
        else
            std::snprintf(battery, battery_size, "BAT GAUGE UNREADY");
    } else
        std::snprintf(battery, battery_size, "BAT MISSING/READ ERR");
}

const char* AudioStatus() {
    switch (audio.phase.load()) {
        case AudioPhase::Meter:
            return "MIC LIVE";
        case AudioPhase::Tone:
            return "TONE: LISTEN";
        case AudioPhase::Recording:
            return "RECORD: SPEAK NOW";
        case AudioPhase::Playback:
            return "PLAY: YOUR VOICE";
        case AudioPhase::Failed:
            return "AUDIO ERROR";
        default:
            return "AUDIO MISSING";
    }
}

void Draw(const char* rtc, const char* imu, const char* battery, const TouchPoint& touch) {
    if (!screen.ready())
        return;
    if (color_started >= 0) {
        constexpr uint16_t colors[]{kRed, kGreen, kBlue, kWhite, 0, kGray};
        const int step = (esp_timer_get_time() - color_started) / 700000;
        if (step < 6) {
            screen.Clear(colors[step]);
            return;
        }
        color_started = -1;
    }
    screen.Clear(0);
    screen.Text(105, 44, "OJOY SELFTEST", kCyan, 3);
    char line[64];
    std::snprintf(line, sizeof(line), "FLASH %luM PSRAM %s",
                  static_cast<unsigned long>(flash_bytes / (1024 * 1024)),
                  psram_pass ? "OK" : "ERR");
    screen.Text(78, 80, line, psram_pass && flash_bytes == 16 * 1024 * 1024 ? kGreen : kYellow);
    screen.Text(78, 105, rtc, kWhite);
    screen.Text(78, 130, imu, kWhite);
    screen.Text(78, 155, battery, kWhite);
    screen.Text(78, 184, AudioStatus(), audio.phase == AudioPhase::Failed ? kRed : kCyan);
    std::snprintf(line, sizeof(line), "RMS %d PEAK %d", audio.rms.load(), audio.peak.load());
    screen.Text(78, 207, line, kWhite);
    screen.Rect(78, 230, 324, 12, 0x2104);
    const int bar = static_cast<int>(
        std::clamp(20.0 * std::log10(1.0 + audio.rms.load()) / 80.0, 0.0, 1.0) * 324);
    screen.Rect(78, 230, bar, 12, audio.clipped.load() ? kRed : kGreen);
    std::snprintf(line, sizeof(line), "VOL %d LOOP %d %s", audio.volume.load(), audio.loops.load(),
                  audio.clipped.load() ? "CLIP" : "");
    screen.Text(78, 253, line, kGray);
    constexpr const char* labels[]{"TONE", "REC PLAY", "RGB", "RESCAN"};
    for (int i = 0; i < 4; ++i) {
        const int x = 60 + (i % 2) * 180, y = 286 + (i / 2) * 62;
        screen.Rect(x, y, 174, 50, 0x19ad);
        screen.Text(x + (174 - static_cast<int>(std::strlen(labels[i])) * 12) / 2, y + 18,
                    labels[i], kWhite);
    }
    std::snprintf(line, sizeof(line), "TOUCH %d B0 %d B46 %d", touch_count, boot_count,
                  button_count);
    screen.Text(90, 413, line, kGray, 1);
    if (last_touch.down) {
        std::snprintf(line, sizeof(line), "X%d Y%d", last_touch.x, last_touch.y);
        screen.Text(180, 432, line, kCyan, 1);
    }
    if (!devices.present(kTouchAddress))
        screen.Text(144, 432, "TOUCH MISSING", kRed, 1);
    if (touch.down) {
        screen.Rect(touch.x - 9, touch.y - 1, 18, 3, kYellow);
        screen.Rect(touch.x - 1, touch.y - 9, 3, 18, kYellow);
    }
}
}  // namespace

extern "C" void app_main() {
    using namespace ojoy;
    // Only the amplifier control is driven initially; GPIO3/SD/RTC_INT stay untouched.
    gpio_set_direction(kAmp, GPIO_MODE_OUTPUT);
    gpio_set_level(kAmp, 0);
    gpio_set_direction(kBoot, GPIO_MODE_INPUT);
    gpio_set_pull_mode(kBoot, GPIO_PULLUP_ONLY);
    gpio_set_direction(kButton, GPIO_MODE_INPUT);
    gpio_set_pull_mode(kButton, GPIO_FLOATING);
    esp_err_t flash_error = esp_flash_get_size(nullptr, &flash_bytes);
    psram_pass = MemoryTest();
    ESP_LOGI(kTag, "OJoy independent hardware selftest v0.1.0");
    ESP_LOGI(kTag, "FLASH=%lu bytes (%s); PSRAM=%u bytes scratch=%s",
             static_cast<unsigned long>(flash_bytes), esp_err_to_name(flash_error),
             static_cast<unsigned>(esp_psram_get_size()), psram_pass ? "PASS" : "FAIL");
    const esp_err_t bus_error = devices.Init();
    ESP_LOGI(kTag, "I2C initialization: %s", esp_err_to_name(bus_error));
    const esp_err_t screen_error = screen.Init();
    ESP_LOGI(kTag, "Screen initialization: %s (confirm image/colors visually)",
             esp_err_to_name(screen_error));
    if (devices.present(kCodecAddress)) {
        const esp_err_t audio_error = audio.Init(devices.main_bus());
        if (audio_error == ESP_OK) {
            const BaseType_t started =
                xTaskCreate([](void*) { audio.Run(); }, "ojoy_audio", 6144, nullptr, 5, nullptr);
            if (started != pdPASS) {
                audio.phase = AudioPhase::Failed;
                audio.last_error = ESP_ERR_NO_MEM;
            }
        } else {
            audio.phase = AudioPhase::Failed;
            audio.last_error = audio_error;
            ESP_LOGE(kTag, "Audio init failed: %s", esp_err_to_name(audio_error));
        }
    }
    vTaskDelay(pdMS_TO_TICKS(100));
    // GPIO46's board.json gives no active polarity. Learn the released level.
    const int idle46 = gpio_get_level(kButton);
    ButtonState boot{kBoot, 1, gpio_get_level(kBoot), gpio_get_level(kBoot)};
    ButtonState button{kButton, idle46, idle46, idle46};
    ESP_LOGI(kTag, "Release BTN during boot; GPIO46 observed idle=%d", idle46);
    const bool console_ready = fcntl(STDIN_FILENO, F_SETFL, O_NONBLOCK) != -1;
    if (!console_ready)
        ESP_LOGW(kTag, "Nonblocking console unavailable; use touch/physical buttons");
    Help();
    color_started = esp_timer_get_time();
    int64_t next_draw = 0, next_sensors = 0, next_log = 0;
    char rtc[40] = "RTC WAIT", imu[40] = "IMU WAIT", battery[40] = "BAT WAIT";
    while (true) {
        const int64_t now = esp_timer_get_time();
        if (console_ready) {
            char input;
            if (read(STDIN_FILENO, &input, 1) == 1)
                Command(input);
        }
        boot.Poll(now, 't');
        button.Poll(now, 'r');
        boot_count = boot.count;
        button_count = button.count;
        const TouchPoint touch = devices.Touch();
        if (touch.down) {
            last_touch = touch;
            if (!touch_was_down) {
                ++touch_count;
                ESP_LOGI(kTag, "TOUCH #%d x=%d y=%d", touch_count, touch.x, touch.y);
                // A tap during color testing returns to the main screen only.
                if (color_started >= 0)
                    color_started = -1;
                else {
                    const int button_id = HitButton(touch.x, touch.y);
                    if (button_id >= 0)
                        Command("trci"[button_id]);
                }
            }
        }
        touch_was_down = touch.down;
        if (now >= next_sensors) {
            Sensors(rtc, sizeof(rtc), imu, sizeof(imu), battery, sizeof(battery));
            next_sensors = now + 500000;
        }
        if (now >= next_draw && screen.ready()) {
            Draw(rtc, imu, battery, touch);
            const auto error = screen.Flush();
            if (error != ESP_OK)
                ESP_LOGE(kTag, "Screen transfer failed: %s; serial tests remain available",
                         esp_err_to_name(error));
            next_draw = now + 120000;
        }
        if (now >= next_log) {
            ESP_LOGI(kTag, "%s | %s | %s | %s rms=%d peak=%d clip=%d progress=%d%% error=%d", rtc,
                     imu, battery, AudioStatus(), audio.rms.load(), audio.peak.load(),
                     audio.clipped.load(), audio.progress.load(), audio.last_error.load());
            next_log = now + 1000000;
        }
        vTaskDelay(pdMS_TO_TICKS(20));
    }
}
