idf_component_register(
    SRCS "main.cc" "ble_uart.cc" "identity.cc" "../../xiaozhi-esp32-main/tests/ojoy_selftest/main/hardware.cc"
    INCLUDE_DIRS "." "../../xiaozhi-esp32-main/tests/ojoy_selftest/main"
    PRIV_REQUIRES esp_driver_gpio esp_driver_i2c esp_driver_i2s esp_driver_spi
                  esp_lcd esp_psram esp_timer spi_flash nvs_flash esp_wifi esp_netif
                  esp_event esp_websocket_client esp_codec_dev esp-sr bt cjson mbedtls esp_http_client
)
target_compile_options(${COMPONENT_LIB} PRIVATE -std=gnu++17)
