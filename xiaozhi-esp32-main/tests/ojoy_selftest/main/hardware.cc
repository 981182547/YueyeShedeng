#include "hardware.h"
#include "display_transfer.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include "driver/spi_master.h"
#include "esp_check.h"
#include "esp_heap_caps.h"
#include "esp_log.h"

namespace ojoy {
namespace {
constexpr char kTag[] = "OJOY";
constexpr int kRows = 16;
constexpr int kBlock = 320;
constexpr int kRecordSamples = 3 * kSampleRate;

esp_err_t NewBus(int port, gpio_num_t sda, gpio_num_t scl, i2c_master_bus_handle_t* out) {
    i2c_master_bus_config_t cfg{};
    cfg.i2c_port = port;
    cfg.sda_io_num = sda;
    cfg.scl_io_num = scl;
    cfg.clk_source = I2C_CLK_SRC_DEFAULT;
    cfg.glitch_ignore_cnt = 7;
    cfg.flags.enable_internal_pullup = true;
    return i2c_new_master_bus(&cfg, out);
}

esp_err_t AddDevice(i2c_master_bus_handle_t bus, uint8_t address, i2c_master_dev_handle_t* out) {
    i2c_device_config_t cfg{};
    cfg.dev_addr_length = I2C_ADDR_BIT_LEN_7;
    cfg.device_address = address;
    cfg.scl_speed_hz = 400000;
    return i2c_master_bus_add_device(bus, &cfg, out);
}

// Small, project-owned ASCII glyphs; test UI has no font download dependency.
struct Glyph {
    char code;
    uint8_t rows[7];
};
constexpr Glyph kGlyphs[] = {
    {'A', {14, 17, 17, 31, 17, 17, 17}}, {'B', {30, 17, 17, 30, 17, 17, 30}},
    {'C', {14, 17, 16, 16, 16, 17, 14}}, {'D', {30, 17, 17, 17, 17, 17, 30}},
    {'E', {31, 16, 16, 30, 16, 16, 31}}, {'F', {31, 16, 16, 30, 16, 16, 16}},
    {'G', {14, 17, 16, 23, 17, 17, 15}}, {'H', {17, 17, 17, 31, 17, 17, 17}},
    {'I', {14, 4, 4, 4, 4, 4, 14}},      {'J', {7, 2, 2, 2, 18, 18, 12}},
    {'K', {17, 18, 20, 24, 20, 18, 17}}, {'L', {16, 16, 16, 16, 16, 16, 31}},
    {'M', {17, 27, 21, 21, 17, 17, 17}}, {'N', {17, 25, 21, 19, 17, 17, 17}},
    {'O', {14, 17, 17, 17, 17, 17, 14}}, {'P', {30, 17, 17, 30, 16, 16, 16}},
    {'Q', {14, 17, 17, 17, 21, 18, 13}}, {'R', {30, 17, 17, 30, 20, 18, 17}},
    {'S', {15, 16, 16, 14, 1, 1, 30}},   {'T', {31, 4, 4, 4, 4, 4, 4}},
    {'U', {17, 17, 17, 17, 17, 17, 14}}, {'V', {17, 17, 17, 17, 17, 10, 4}},
    {'W', {17, 17, 17, 21, 21, 21, 10}}, {'X', {17, 17, 10, 4, 10, 17, 17}},
    {'Y', {17, 17, 10, 4, 4, 4, 4}},     {'Z', {31, 1, 2, 4, 8, 16, 31}},
    {'0', {14, 17, 19, 21, 25, 17, 14}}, {'1', {4, 12, 4, 4, 4, 4, 14}},
    {'2', {14, 17, 1, 2, 4, 8, 31}},     {'3', {30, 1, 1, 14, 1, 1, 30}},
    {'4', {2, 6, 10, 18, 31, 2, 2}},     {'5', {31, 16, 16, 30, 1, 1, 30}},
    {'6', {14, 16, 16, 30, 17, 17, 14}}, {'7', {31, 1, 2, 4, 8, 8, 8}},
    {'8', {14, 17, 17, 14, 17, 17, 14}}, {'9', {14, 17, 17, 15, 1, 1, 14}},
    {':', {0, 4, 4, 0, 4, 4, 0}},        {'.', {0, 0, 0, 0, 0, 6, 6}},
    {'-', {0, 0, 0, 31, 0, 0, 0}},       {'/', {1, 2, 2, 4, 8, 8, 16}},
    {'%', {25, 26, 2, 4, 8, 11, 19}},    {'+', {0, 4, 4, 31, 4, 4, 0}},
    {'?', {14, 17, 1, 2, 4, 0, 4}},      {'=', {0, 31, 0, 31, 0, 0, 0}},
};
}  // namespace

esp_err_t Devices::Init() {
    ESP_RETURN_ON_ERROR(NewBus(0, kSda, kScl, &main_bus_), kTag, "main I2C");
    esp_err_t touch_error = NewBus(1, kTouchSda, kTouchScl, &touch_bus_);
    if (touch_error != ESP_OK) {
        ESP_LOGE(kTag, "touch bus: %s", esp_err_to_name(touch_error));
    } else {
        gpio_set_direction(kTouchReset, GPIO_MODE_OUTPUT);
        gpio_set_level(kTouchReset, 0);
        vTaskDelay(pdMS_TO_TICKS(20));
        gpio_set_level(kTouchReset, 1);
        gpio_set_direction(kTouchInt, GPIO_MODE_INPUT);
        gpio_set_pull_mode(kTouchInt, GPIO_PULLUP_ONLY);
        vTaskDelay(pdMS_TO_TICKS(200));
    }
    Scan();
    return ESP_OK;
}

void Devices::Scan() {
    if (!main_bus_)
        return;
    for (int address = 1; address < 127; ++address) {
        present_[address] = i2c_master_probe(main_bus_, address, 30) == ESP_OK;
        if (present_[address]) {
            ESP_LOGI(kTag, "main I2C address=0x%02X ACK", address);
            if (!devices_[address]) {
                const auto err = AddDevice(main_bus_, address, &devices_[address]);
                if (err != ESP_OK)
                    ESP_LOGE(kTag, "I2C handle 0x%02X: %s", address, esp_err_to_name(err));
            }
        }
    }
    present_[kTouchAddress] =
        touch_bus_ && i2c_master_probe(touch_bus_, kTouchAddress, 30) == ESP_OK;
    if (present_[kTouchAddress] && !touch_) {
        if (AddDevice(touch_bus_, kTouchAddress, &touch_) != ESP_OK)
            present_[kTouchAddress] = false;
    }
    ESP_LOGI(kTag, "touch I2C 0x2E: %s", present_[kTouchAddress] ? "ACK" : "MISSING");
    imu_address_ = present_[0x6b] ? 0x6b : (present_[0x6a] ? 0x6a : 0);
    uint8_t who = 0;
    imu_ok_ = imu_address_ && Read(imu_address_, 0, &who, 1) && who == 5;
    if (imu_ok_) {
        imu_ok_ = Write(imu_address_, 0x02, 0x40) && Write(imu_address_, 0x03, 0x24) &&
                  Write(imu_address_, 0x04, 0x54) && Write(imu_address_, 0x06, 0x11) &&
                  Write(imu_address_, 0x08, 0x03);
    }
    ESP_LOGI(kTag, "QMI8658 WHO_AM_I=0x%02X init=%s", who, imu_ok_ ? "OK" : "MISSING/ERROR");
}

bool Devices::Read(uint8_t address, uint8_t reg, uint8_t* out, size_t size) {
    if (address >= devices_.size() || !devices_[address])
        return false;
    return i2c_master_transmit_receive(devices_[address], &reg, 1, out, size, 100) == ESP_OK;
}

bool Devices::Write(uint8_t address, uint8_t reg, uint8_t value) {
    if (address >= devices_.size() || !devices_[address])
        return false;
    uint8_t data[]{reg, value};
    return i2c_master_transmit(devices_[address], data, sizeof(data), 100) == ESP_OK;
}

TouchPoint Devices::Touch() {
    TouchPoint point{};
    ReadTouch(point, 30);
    return point;
}

bool Devices::ReadTouch(TouchPoint& point, int timeout_ms) {
    uint8_t reg = 0xe0, data[3]{};
    if (!touch_ || i2c_master_transmit_receive(touch_, &reg, 1, data, sizeof(data), timeout_ms) != ESP_OK)
        return false;
    point = DecodeTouch(data, sizeof(data));
    return !(data[0] & 3) || point.down;
}

bool Screen::ColorDone(esp_lcd_panel_io_handle_t, esp_lcd_panel_io_event_data_t*, void* context) {
    BaseType_t woke = pdFALSE;
    xSemaphoreGiveFromISR(static_cast<Screen*>(context)->done_, &woke);
    return woke == pdTRUE;
}

esp_err_t Screen::Command(uint8_t command, const void* data, size_t size) {
    return esp_lcd_panel_io_tx_param(io_, (0x02 << 24) | (command << 8), data, size);
}

esp_err_t Screen::Init() {
    done_ = xSemaphoreCreateBinary();
    pixels_ = static_cast<uint16_t*>(
        heap_caps_malloc(kWidth * kHeight * 2, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT));
    bounce_ = static_cast<uint16_t*>(
        heap_caps_malloc(kWidth * kRows * 2, MALLOC_CAP_INTERNAL | MALLOC_CAP_DMA));
    if (!done_ || !pixels_ || !bounce_)
        return ESP_ERR_NO_MEM;
    gpio_set_direction(kLcdReset, GPIO_MODE_OUTPUT);
    gpio_set_level(kLcdReset, 0);
    vTaskDelay(pdMS_TO_TICKS(20));
    gpio_set_level(kLcdReset, 1);
    vTaskDelay(pdMS_TO_TICKS(150));
    spi_bus_config_t bus{};
    bus.sclk_io_num = kLcdClk;
    bus.data0_io_num = kLcdD0;
    bus.data1_io_num = kLcdD1;
    bus.data2_io_num = kLcdD2;
    bus.data3_io_num = kLcdD3;
    bus.max_transfer_sz = kWidth * kRows * 2;
    ESP_RETURN_ON_ERROR(spi_bus_initialize(SPI2_HOST, &bus, SPI_DMA_CH_AUTO), kTag, "QSPI bus");
    esp_lcd_panel_io_spi_config_t cfg{};
    cfg.cs_gpio_num = kLcdCs;
    cfg.dc_gpio_num = GPIO_NUM_NC;
    cfg.pclk_hz = 40000000;
    cfg.trans_queue_depth = 1;
    cfg.lcd_cmd_bits = 32;
    cfg.lcd_param_bits = 8;
    cfg.flags.quad_mode = true;
    cfg.on_color_trans_done = ColorDone;
    cfg.user_ctx = this;
    ESP_RETURN_ON_ERROR(esp_lcd_new_panel_io_spi(SPI2_HOST, &cfg, &io_), kTag, "QSPI IO");
    struct InitCmd {
        uint8_t cmd;
        uint8_t bytes[4];
        uint8_t count;
        uint16_t delay;
    };
    // CH13613 init sequence from the local CH13613_AMOLED / screen manufacturer's example.
    static constexpr InitCmd init[] = {
        {0xfe, {0x00}, 1, 0},
        {0xf0, {0x50}, 1, 0},
        {0xb1, {0x78, 0x70}, 2, 0},
        {0xc4, {0x80}, 1, 0},
        {0x36, {0x00}, 1, 0},
        {0x3a, {0x55}, 1, 0},
        {0x53, {0x20}, 1, 0},
        {0x51, {0x80}, 1, 0},
        {0x63, {0xff}, 1, 0},
        {0x64, {0x10}, 1, 0},
        {0x67, {0x01}, 1, 0},
        {0x68, {0x31}, 1, 0},
        {0x2a, {0, 0, 1, 0xdf}, 4, 0},
        {0x2b, {0, 0, 1, 0xdf}, 4, 0},
        {0x11, {}, 0, 120},
        {0x29, {}, 0, 120},
    };
    for (const auto& cmd : init) {
        ESP_RETURN_ON_ERROR(Command(cmd.cmd, cmd.bytes, cmd.count), kTag, "CH13613 init");
        if (cmd.delay)
            vTaskDelay(pdMS_TO_TICKS(cmd.delay));
    }
    ready_ = true;
    Clear(0);
    return Flush();
}

void Screen::Clear(uint16_t color) {
    if (pixels_)
        std::fill(pixels_, pixels_ + kWidth * kHeight, color);
}

void Screen::Rect(int x, int y, int w, int h, uint16_t color) {
    if (!ready())
        return;
    const int x0 = std::max(0, x), x1 = std::min(kWidth, x + w);
    const int y0 = std::max(0, y), y1 = std::min(kHeight, y + h);
    if (x0 >= x1 || y0 >= y1)
        return;
    for (int row = y0; row < y1; ++row) {
        std::fill(pixels_ + row * kWidth + x0, pixels_ + row * kWidth + x1, color);
    }
}

void Screen::Text(int x, int y, const char* text, uint16_t color, int scale) {
    for (const char* p = text; *p; ++p, x += 6 * scale) {
        const char code = *p >= 'a' && *p <= 'z' ? *p - 'a' + 'A' : *p;
        for (const auto& glyph : kGlyphs) {
            if (glyph.code != code)
                continue;
            for (int row = 0; row < 7; ++row) {
                for (int col = 0; col < 5; ++col) {
                    if (glyph.rows[row] & (16 >> col))
                        Rect(x + col * scale, y + row * scale, scale, scale, color);
                }
            }
            break;
        }
    }
}

esp_err_t Screen::Flush() {
    static_assert(kWidth == display::kWidth && kHeight == display::kHeight && kRows == display::kStripRows);
    if (!ready())
        return ESP_ERR_INVALID_STATE;
    for (int y = 0; y < kHeight; y += kRows) {
        uint8_t columns[]{0, 0, 1, 0xdf};
        uint8_t rows[]{static_cast<uint8_t>(y >> 8), static_cast<uint8_t>(y),
                       static_cast<uint8_t>((y + kRows - 1) >> 8),
                       static_cast<uint8_t>(y + kRows - 1)};
        esp_err_t err = Command(0x2a, columns, 4);
        if (err == ESP_OK)
            err = Command(0x2b, rows, 4);
        if (err != ESP_OK) {
            ready_ = false;
            return err;
        }
        display::PackStrip(pixels_, kWidth, 0, y, kWidth, kRows, bounce_);
        err =
            esp_lcd_panel_io_tx_color(io_, (0x32 << 24) | (0x2c << 8), bounce_, kWidth * kRows * 2);
        if (err != ESP_OK) {
            ready_ = false;
            return err;
        }
        // Never recycle the DMA buffer before its completion callback.
        if (xSemaphoreTake(done_, pdMS_TO_TICKS(1000)) != pdTRUE) {
            ready_ = false;
            return ESP_ERR_TIMEOUT;
        }
    }
    return ESP_OK;
}

esp_err_t Screen::Brightness(uint8_t value) {
    return ready() ? Command(0x51, &value, 1) : ESP_ERR_INVALID_STATE;
}

esp_err_t Screen::Blit(int x, int y, int width, int height, const uint16_t* pixels, int stride_pixels) {
    if (!ready() || !pixels || x < 0 || y < 0 || width <= 0 || height <= 0 ||
        x + width > kWidth || y + height > kHeight)
        return ESP_ERR_INVALID_ARG;
    if (!stride_pixels) stride_pixels = width;
    if (!display::AlignedWindow(x, y, width, height, stride_pixels)) return ESP_ERR_INVALID_ARG;
    for (int row = 0; row < height; row += kRows) {
        const int count = std::min(kRows, height - row);
        uint8_t columns[]{uint8_t(x >> 8), uint8_t(x), uint8_t((x + width - 1) >> 8), uint8_t(x + width - 1)};
        uint8_t rows[]{uint8_t((y + row) >> 8), uint8_t(y + row), uint8_t((y + row + count - 1) >> 8), uint8_t(y + row + count - 1)};
        auto err = Command(0x2a, columns, 4);
        if (err == ESP_OK) err = Command(0x2b, rows, 4);
        if (err != ESP_OK) { ready_ = false; return err; }
        display::PackStrip(pixels, stride_pixels, 0, row, width, count, bounce_);
        err = esp_lcd_panel_io_tx_color(io_, (0x32 << 24) | (0x2c << 8), bounce_, width * count * 2);
        if (err != ESP_OK) { ready_ = false; return err; }
        if (xSemaphoreTake(done_, pdMS_TO_TICKS(1000)) != pdTRUE) {
            // Latch the fault. No later transfer may reuse a late completion or
            // touch the still-owned DMA buffer; recover only on a fresh boot.
            ready_ = false;
            return ESP_ERR_TIMEOUT;
        }
    }
    return ESP_OK;
}

esp_err_t Audio::Init(i2c_master_bus_handle_t bus) {
    if (!bus)
        return ESP_ERR_INVALID_STATE;
    i2s_chan_config_t channel = I2S_CHANNEL_DEFAULT_CONFIG(I2S_NUM_0, I2S_ROLE_MASTER);
    channel.dma_desc_num = 6;
    channel.dma_frame_num = kBlock;
    channel.auto_clear_after_cb = true;
    ESP_RETURN_ON_ERROR(i2s_new_channel(&channel, &tx_, &rx_), kTag, "I2S channels");
    i2s_std_config_t cfg{};
    cfg.clk_cfg = I2S_STD_CLK_DEFAULT_CONFIG(kSampleRate);
    cfg.slot_cfg =
        I2S_STD_PHILIPS_SLOT_DEFAULT_CONFIG(I2S_DATA_BIT_WIDTH_16BIT, I2S_SLOT_MODE_STEREO);
    cfg.gpio_cfg.mclk = kMclk;
    cfg.gpio_cfg.bclk = kBclk;
    cfg.gpio_cfg.ws = kWs;
    cfg.gpio_cfg.dout = kDout;
    cfg.gpio_cfg.din = kDin;
    ESP_RETURN_ON_ERROR(i2s_channel_init_std_mode(tx_, &cfg), kTag, "I2S TX init");
    ESP_RETURN_ON_ERROR(i2s_channel_init_std_mode(rx_, &cfg), kTag, "I2S RX init");
    ESP_RETURN_ON_ERROR(i2s_channel_enable(tx_), kTag, "I2S TX enable");
    ESP_RETURN_ON_ERROR(i2s_channel_enable(rx_), kTag, "I2S RX enable");
    audio_codec_i2s_cfg_t data_cfg{};
    data_cfg.port = I2S_NUM_0;
    data_cfg.rx_handle = rx_;
    data_cfg.tx_handle = tx_;
    const auto* data = audio_codec_new_i2s_data(&data_cfg);
    audio_codec_i2c_cfg_t control_cfg{};
    control_cfg.port = I2C_NUM_0;
    control_cfg.addr = ES8311_CODEC_DEFAULT_ADDR;  // Codec API expects 0x30, scan uses 7-bit 0x18.
    control_cfg.bus_handle = bus;
    const auto* control = audio_codec_new_i2c_ctrl(&control_cfg);
    const auto* gpio = audio_codec_new_gpio();
    if (!data || !control || !gpio)
        return ESP_ERR_NO_MEM;
    uint8_t reset = 0x1f;
    if (control->write_reg(control, 0, 1, &reset, 1) != 0)
        return ESP_FAIL;
    vTaskDelay(pdMS_TO_TICKS(5));
    es8311_codec_cfg_t codec_cfg{};
    codec_cfg.ctrl_if = control;
    codec_cfg.gpio_if = gpio;
    codec_cfg.codec_mode = ESP_CODEC_DEV_WORK_MODE_BOTH;
    codec_cfg.pa_pin = GPIO_NUM_NC;  // GPIO9 is explicitly muted outside playback.
    codec_cfg.use_mclk = true;
    codec_cfg.hw_gain.pa_voltage = 5.0;
    codec_cfg.hw_gain.codec_dac_voltage = 3.3;
    const auto* codec_if = es8311_codec_new(&codec_cfg);
    if (!codec_if)
        return ESP_FAIL;
    esp_codec_dev_cfg_t dev_cfg{};
    dev_cfg.dev_type = ESP_CODEC_DEV_TYPE_IN_OUT;
    dev_cfg.codec_if = codec_if;
    dev_cfg.data_if = data;
    codec_ = esp_codec_dev_new(&dev_cfg);
    if (!codec_)
        return ESP_ERR_NO_MEM;
    esp_codec_dev_sample_info_t sample{};
    sample.bits_per_sample = 16;
    sample.channel = 1;
    sample.sample_rate = kSampleRate;
    if (esp_codec_dev_open(codec_, &sample) != 0 || esp_codec_dev_set_in_gain(codec_, 18.0f) != 0 ||
        esp_codec_dev_set_out_vol(codec_, volume.load()) != 0)
        return ESP_FAIL;
    recording_ = static_cast<int16_t*>(
        heap_caps_malloc(kRecordSamples * sizeof(int16_t), MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT));
    if (!recording_)
        ESP_LOGW(kTag, "No 96KB PSRAM recording buffer; meter/tone still available");
    phase = AudioPhase::Meter;
    return ESP_OK;
}

bool Audio::Request(bool record) {
    if (phase != AudioPhase::Meter)
        return false;
    int expected = 0;
    return request.compare_exchange_strong(expected, record ? 2 : 1);
}

esp_err_t Audio::Transfer(bool input, int16_t* pcm, int samples) {
    const int result = input ? esp_codec_dev_read(codec_, pcm, samples * sizeof(int16_t))
                             : esp_codec_dev_write(codec_, pcm, samples * sizeof(int16_t));
    return result == 0 ? ESP_OK : ESP_FAIL;
}

void Audio::FinishOutput() {
    // Wait for the last DMA frame to reach the DAC before muting the PA.
    vTaskDelay(pdMS_TO_TICKS(100));
    gpio_set_level(kAmp, 0);
}

esp_err_t Audio::Tones() {
    phase = AudioPhase::Tone;
    int16_t block[kBlock];
    if (esp_codec_dev_set_out_vol(codec_, volume.load()) != 0)
        return ESP_FAIL;
    gpio_set_level(kAmp, 1);
    for (int frequency : {700, 1000, 1500}) {
        for (int chunk = 0; chunk < 10; ++chunk) {
            for (int i = 0; i < kBlock; ++i) {
                const int index = chunk * kBlock + i;
                // Gentle envelope avoids a full-scale impulse/pop at each tone boundary.
                const double envelope = std::min({1.0, index / 160.0, (3200 - index) / 160.0});
                block[i] = static_cast<int16_t>(
                    6000 * envelope * std::sin(6.283185307 * frequency * index / kSampleRate));
            }
            if (Transfer(false, block, kBlock) != ESP_OK) {
                FinishOutput();
                return ESP_FAIL;
            }
        }
        std::fill(std::begin(block), std::end(block), 0);
        for (int i = 0; i < 5; ++i) {
            if (Transfer(false, block, kBlock) != ESP_OK) {
                FinishOutput();
                return ESP_FAIL;
            }
        }
    }
    FinishOutput();
    ESP_LOGI(kTag,
             "TONE sent 700/1000/1500 Hz; confirm sound by ear (not an automatic speaker PASS)");
    return ESP_OK;
}

esp_err_t Audio::RecordPlayback() {
    if (!recording_)
        return ESP_ERR_NO_MEM;
    gpio_set_level(kAmp, 0);
    int16_t discard[kBlock];
    // Flush old RX DMA frames, especially after a tone/playback operation.
    for (int i = 0; i < 8; ++i) {
        if (Transfer(true, discard, kBlock) != ESP_OK)
            return ESP_FAIL;
    }
    phase = AudioPhase::Recording;
    ESP_LOGI(kTag, "RECORD 3 seconds: speak into the microphone now");
    for (int i = 0; i < kRecordSamples; i += kBlock) {
        if (Transfer(true, recording_ + i, kBlock) != ESP_OK)
            return ESP_FAIL;
        const auto level = MeasureAudio(recording_ + i, kBlock);
        rms = level.rms;
        peak = level.peak;
        clipped = level.clipped;
        progress = (i + kBlock) * 100 / kRecordSamples;
    }
    phase = AudioPhase::Playback;
    ESP_LOGI(kTag, "PLAYBACK 3 seconds: confirm your own voice by ear");
    if (esp_codec_dev_set_out_vol(codec_, volume.load()) != 0)
        return ESP_FAIL;
    gpio_set_level(kAmp, 1);
    for (int i = 0; i < kRecordSamples; i += kBlock) {
        if (Transfer(false, recording_ + i, kBlock) != ESP_OK) {
            FinishOutput();
            return ESP_FAIL;
        }
        progress = (i + kBlock) * 100 / kRecordSamples;
    }
    FinishOutput();
    ++loops;
    return ESP_OK;
}

void Audio::Run() {
    int16_t pcm[kBlock];
    while (true) {
        const int command = request.exchange(0);
        esp_err_t result = ESP_OK;
        if (command) {
            progress = 0;
            result = command == 1 ? Tones() : RecordPlayback();
            gpio_set_level(kAmp, 0);
            if (result == ESP_OK)
                phase = AudioPhase::Meter;
        } else {
            result = Transfer(true, pcm, kBlock);
            if (result == ESP_OK) {
                const auto level = MeasureAudio(pcm, kBlock);
                rms = level.rms;
                peak = level.peak;
                clipped = level.clipped;
            }
        }
        if (result != ESP_OK) {
            gpio_set_level(kAmp, 0);
            last_error = result;
            phase = AudioPhase::Failed;
            ESP_LOGE(kTag, "Audio failed: %s; reboot after checking pins/PSRAM",
                     esp_err_to_name(result));
            vTaskDelete(nullptr);
        }
        // Yield even if a broken microphone/driver returns immediately.
        vTaskDelay(pdMS_TO_TICKS(1));
    }
}
}  // namespace ojoy
