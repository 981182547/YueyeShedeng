idf_component_register(
    SRCS "main.cc" "ble_uart.cc" "identity.cc" "ui/ui.cc" "ui/port.cc" "ui/sp_cn_20.c" "ui/sp_cn_26.c" "ui/sp_digits.c" "../../xiaozhi-esp32-main/tests/ojoy_selftest/main/hardware.cc"
    INCLUDE_DIRS "." "ui" "../../xiaozhi-esp32-main/tests/ojoy_selftest/main"
    PRIV_REQUIRES esp_driver_gpio esp_driver_i2c esp_driver_i2s esp_driver_spi
                  esp_lcd esp_psram esp_timer spi_flash nvs_flash esp_wifi esp_netif
                  esp_event esp_websocket_client esp_codec_dev bt cjson mbedtls esp_http_client lvgl
)
target_compile_options(${COMPONENT_LIB} PRIVATE $<$<COMPILE_LANGUAGE:CXX>:-std=gnu++17>)
target_compile_definitions(${COMPONENT_LIB} PRIVATE LV_LVGL_H_INCLUDE_SIMPLE)
