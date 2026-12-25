#include "board.h"
#include "audio.h"
#include "signals.h"
#include "panel.h"
#include "driver/i2c_master.h"
#include "driver/usb_serial_jtag.h"
#include "driver/usb_serial_jtag_vfs.h"
#include "esp_adc/adc_cali.h"
#include "esp_adc/adc_cali_scheme.h"
#include "esp_adc/adc_oneshot.h"
#include "esp_flash.h"
#include "esp_log.h"
#include "esp_psram.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

namespace {
using namespace fls32;
constexpr char tag[] = "FLS32";
// Xtensa does not guarantee lock-free std::atomic<int>. Keep the shared
// section limited to GPIO counters, never bus transfers or log output.
portMUX_TYPE irq_lock = portMUX_INITIALIZER_UNLOCKED;
struct Counters {
    unsigned te, touch;
    int edges;
};
Counters pending{};

Counters sample_counters() {
    portENTER_CRITICAL(&irq_lock);
    const Counters sample = pending;
    pending.edges = 0;
    portEXIT_CRITICAL(&irq_lock);
    return sample;
}

int previous;
i2c_master_bus_handle_t bus;
i2c_master_dev_handle_t motion;
adc_oneshot_unit_handle_t adc;
adc_cali_handle_t cal;

void output_low(gpio_num_t pin) {
    ESP_ERROR_CHECK(gpio_set_level(pin, 0));
    ESP_ERROR_CHECK(gpio_set_direction(pin, GPIO_MODE_OUTPUT));
}

int ab() { return (gpio_get_level(kEncA) << 1) | gpio_get_level(kEncB); }
void encoder_isr(void*) {
    const int next = ab();
    portENTER_CRITICAL_ISR(&irq_lock);
    pending.edges += transition(previous, next);
    previous = next;
    portEXIT_CRITICAL_ISR(&irq_lock);
}
void count_isr(void* arg) {
    portENTER_CRITICAL_ISR(&irq_lock);
    ++*static_cast<unsigned*>(arg);
    portEXIT_CRITICAL_ISR(&irq_lock);
}

i2c_master_dev_handle_t device(int addr) {
    i2c_device_config_t cfg{};
    cfg.dev_addr_length = I2C_ADDR_BIT_LEN_7;
    cfg.device_address = addr;
    cfg.scl_speed_hz = 400000;
    i2c_master_dev_handle_t handle;
    ESP_ERROR_CHECK(i2c_master_bus_add_device(bus, &cfg, &handle));
    return handle;
}

bool read_reg(i2c_master_dev_handle_t dev, uint8_t reg, uint8_t &value) {
    return i2c_master_transmit_receive(dev, &reg, 1, &value, 1, 25) == ESP_OK;
}

void check_chips() {
    auto codec = device(kCodec);
    uint8_t hi = 0, lo = 0;
    const bool ok = read_reg(codec, 0xfd, hi) && read_reg(codec, 0xfe, lo);
    ESP_LOGI(tag, "ES8311 ID=0x%02X%02X %s, PA muted", hi, lo,
             ok && hi == 0x83 && lo == 0x11 ? "OK" : "CHECK");
    if (ok && hi == 0x83 && lo == 0x11) prepare_audio(codec);
    else ESP_ERROR_CHECK(i2c_master_bus_rm_device(codec));
    for (int addr : {kImu, 0x6a}) {
        if (i2c_master_probe(bus, addr, 25) != ESP_OK) continue;
        auto imu = device(addr);
        uint8_t who = 0;
        bool found = read_reg(imu, 0, who) && who == 5;
        ESP_LOGI(tag, "QMI8658C address=0x%02X WHO_AM_I=0x%02X %s", addr, who,
                 found ? "OK" : "CHECK");
        if (found) {
            motion = imu;
            return;
        }
        ESP_ERROR_CHECK(i2c_master_bus_rm_device(imu));
    }
    ESP_LOGW(tag, "QMI8658C not identified");
}

bool enable_motion(bool enable) {
    if (!motion) {
        ESP_LOGW(tag, "QMI8658C unavailable");
        return false;
    }
    // Disable before configuration. Auto-increment, 8 g, 512 dps, both filters.
    constexpr uint8_t init[][2] = {{8,0},{2,0x40},{3,0x24},{4,0x54},{6,0x11},{8,3}};
    for (const auto &pair : init) {
        if (i2c_master_transmit(motion, pair, 2, 30) != ESP_OK) {
            ESP_LOGW(tag, "IMU config failed reg=%02X", pair[0]);
            return false;
        }
        if (!enable) break;
    }
    ESP_LOGI(tag, "IMU %s", enable ? "ON" : "OFF");
    return enable;
}

bool report_motion() {
    const uint8_t start = 0x35;
    uint8_t data[12]{};
    if (i2c_master_transmit_receive(motion, &start, 1, data, sizeof(data), 30) != ESP_OK) {
        ESP_LOGW(tag, "IMU read failed");
        return false;
    }
    const Motion m = decode_motion(data);
    const float norm = std::sqrt(m.ax*m.ax + m.ay*m.ay + m.az*m.az);
    ESP_LOGI(tag, "[IMU] A(g) %.2f %.2f %.2f |A|=%.2f G(dps) %.1f %.1f %.1f",
             m.ax,m.ay,m.az,norm,m.gx,m.gy,m.gz);
    return true;
}

bool start_console() {
    // The default console can print via the USB FIFO without an RX ring.
    // Use one owner for both directions; do not mix stdin with direct RX.
    if (!usb_serial_jtag_is_driver_installed()) {
        usb_serial_jtag_driver_config_t cfg{};
        cfg.tx_buffer_size = 2048;
        cfg.rx_buffer_size = 512;
        const esp_err_t err = usb_serial_jtag_driver_install(&cfg);
        if (err != ESP_OK) {
            ESP_LOGE(tag, "USB RX init failed: %s", esp_err_to_name(err));
            return false;
        }
    }
    usb_serial_jtag_vfs_use_driver();
    return true;
}

void help() {
    ESP_LOGI(tag, "FLS32 CHECK 0.2.1 | t tone | m mic | r record+play | p replay | g IMU fast/off | ? help");
}

void init_adc() {
    adc_oneshot_unit_init_cfg_t unit{};
    adc_unit_t id;
    adc_channel_t channel;
    ESP_ERROR_CHECK(adc_oneshot_io_to_channel(kBattery, &id, &channel));
    ESP_ERROR_CHECK(id == ADC_UNIT_1 && channel == ADC_CHANNEL_2 ? ESP_OK : ESP_ERR_INVALID_ARG);
    unit.unit_id = id;
    ESP_ERROR_CHECK(adc_oneshot_new_unit(&unit, &adc));
    adc_oneshot_chan_cfg_t cfg{};
    cfg.atten = ADC_ATTEN_DB_6;
    cfg.bitwidth = ADC_BITWIDTH_DEFAULT;
    ESP_ERROR_CHECK(adc_oneshot_config_channel(adc, channel, &cfg));
    adc_cali_curve_fitting_config_t fit{};
    fit.unit_id = id;
    fit.chan = channel;
    fit.atten = cfg.atten;
    fit.bitwidth = cfg.bitwidth;
    if (adc_cali_create_scheme_curve_fitting(&fit, &cal) != ESP_OK) cal = nullptr;
}

void battery() {
    int sum = 0, value = 0, mv = 0;
    for (int i = 0; i < 16; ++i) {
        if (adc_oneshot_read(adc, ADC_CHANNEL_2, &value) != ESP_OK) {
            ESP_LOGW(tag, "ADC read failed");
            return;
        }
        sum += value;
    }
    if (!cal || adc_cali_raw_to_voltage(cal, sum / 16, &mv) != ESP_OK) {
        ESP_LOGW(tag, "ADC raw=%d (uncalibrated)", sum / 16);
    } else if (mv < 100) {
        ESP_LOGI(tag, "ADC=%d mV, VBAT_SW unavailable or switched off", mv);
    } else {
        ESP_LOGI(tag, "ADC=%d mV, VBAT_SW estimate=%d mV", mv, battery_mv(mv));
    }
}
}  // namespace

extern "C" void app_main() {
    output_low(kAmp);
    output_low(kTouchReset);
    output_low(kLcdReset);
    uint32_t flash = 0;
    ESP_ERROR_CHECK(esp_flash_get_size(nullptr, &flash));
    ESP_LOGI(tag, "FLS32_3 N16R8 | Flash=%u MiB PSRAM=%u MiB",
             unsigned(flash >> 20), unsigned(esp_psram_get_size() >> 20));

    gpio_config_t input{};
    input.mode = GPIO_MODE_INPUT;
    input.pin_bit_mask = (1ULL << kEncA) | (1ULL << kEncB) |
                         (1ULL << kTouchInt) | (1ULL << kTe);
    ESP_ERROR_CHECK(gpio_config(&input));
    ESP_ERROR_CHECK(gpio_install_isr_service(0));
    previous = ab();
    for (auto pin : {kEncA, kEncB}) {
        ESP_ERROR_CHECK(gpio_set_intr_type(pin, GPIO_INTR_ANYEDGE));
        ESP_ERROR_CHECK(gpio_isr_handler_add(pin, encoder_isr, nullptr));
    }
    ESP_ERROR_CHECK(gpio_set_intr_type(kTe, GPIO_INTR_NEGEDGE));
    ESP_ERROR_CHECK(gpio_isr_handler_add(kTe, count_isr, &pending.te));
    ESP_ERROR_CHECK(gpio_set_intr_type(kTouchInt, GPIO_INTR_NEGEDGE));
    ESP_ERROR_CHECK(gpio_isr_handler_add(kTouchInt, count_isr, &pending.touch));

    i2c_master_bus_config_t cfg{};
    cfg.i2c_port = 0;
    cfg.sda_io_num = kSda;
    cfg.scl_io_num = kScl;
    cfg.clk_source = I2C_CLK_SRC_DEFAULT;
    cfg.glitch_ignore_cnt = 7;
    ESP_ERROR_CHECK(i2c_new_master_bus(&cfg, &bus));
    init_adc();
    vTaskDelay(pdMS_TO_TICKS(200));
    ESP_ERROR_CHECK(gpio_set_level(kTouchReset, 1));
    start_panel();  // panel reset and sleep-out waits also cover touch startup
    check_chips();
    ESP_LOGI(tag, "CST820 0x15 %s", i2c_master_probe(bus,kTouch,25) == ESP_OK
             ? "ACK" : "waiting for touch");
    const auto touch = device(kTouch);
    const bool console = start_console();
    help();
    // A slow sample remains visible even when the host has no working TX.
    int motion_ms = enable_motion(true) ? 3000 : 0;
    int64_t next_motion = esp_timer_get_time() / 1000 + 100;
    unsigned rx_bytes = 0;
    unsigned seen = 0, failures = 0, contacts = 0, last_te = 0;
    int level = 80, remainder = 0;
    int64_t next_sample = 0, next_report = 0, last_ok = 0, next_log = 0;
    bool down = false, retry = false;
    for (;;) {
        const int64_t now = esp_timer_get_time() / 1000;
        uint8_t byte = 0;
        if (console && usb_serial_jtag_read_bytes(&byte, 1, 0) == 1) {
            ++rx_bytes;
            const char cmd = command_byte(byte);
            if (cmd) ESP_LOGI(tag, "[RX] 0x%02X cmd=%c", unsigned(byte), cmd);
            switch (cmd) {
                case 0: break;
                case 't': case 'm': case 'r': case 'p': request_audio(cmd); break;
                case 'g':
                    if (motion_ms == 200) {
                        enable_motion(false);
                        motion_ms = 0;
                    } else if (motion_ms || enable_motion(true)) {
                        motion_ms = 200;
                        ESP_LOGI(tag, "IMU 5 Hz, send g to stop");
                    }
                    next_motion = now + 100;
                    break;
                default: help(); break;
            }
        }
        if (motion_ms && now >= next_motion) {
            if (!report_motion()) {
                enable_motion(false);
                motion_ms = 0;
            }
            next_motion = now + motion_ms;
        }
        const auto sample = sample_counters();
        const unsigned irq = sample.touch;
        if (now >= next_sample && (irq != seen || down || retry || !gpio_get_level(kTouchInt))) {
            seen = irq;
            next_sample = now + 12;
            uint8_t data[15]{}, reg = 0;
            Point point{};
            const auto status = i2c_master_transmit_receive(touch,&reg,1,data,sizeof(data),20);
            const auto event = status == ESP_OK ? decode(data,point) : Touch::Invalid;
            if (event == Touch::Invalid) {
                ++failures;
                retry = !retry;
                next_sample = now + (retry ? 15 : 80);
                if (now - last_ok > 100) down = false;
            } else {
                retry = false;
                last_ok = now;
                if (event == Touch::Contact) {
                    if (!down) ++contacts;
                    if (!down || now >= next_log) {
                        ESP_LOGI(tag, "TP x=%d y=%d", point.x, point.y);
                        next_log = now + 120;
                    }
                    mark(point);
                    down = true;
                } else {
                    down = false;
                }
            }
        }
        remainder += sample.edges;
        if (remainder >= 4 || remainder <= -4) {
            const int cycles = remainder / 4;
            remainder %= 4;
            level = std::clamp(level + 8 * cycles, 24, 160);
            set_brightness(level);
            ESP_LOGI(tag, "ENC %+d brightness=%d/255", cycles, level);
        }
        if (now >= next_report) {
            ESP_LOGI(tag, "v0.2.1 USB RX=%s bytes=%u", console ? "ready" : "failed", rx_bytes);
            ESP_LOGI(tag, "TE edges=%u GPIO10=%d TP IRQ=%u GPIO39=%d contacts=%u invalid=%u",
                     sample.te - last_te, gpio_get_level(kTe), irq,
                     gpio_get_level(kTouchInt), contacts, failures);
            last_te = sample.te;
            battery();
            next_report = now + 3000;
        }
        vTaskDelay(pdMS_TO_TICKS(4));
    }
}
