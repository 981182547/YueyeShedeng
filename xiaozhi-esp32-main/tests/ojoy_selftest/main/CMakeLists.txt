idf_component_register(
    SRCS "main.cc" "hardware.cc"
    INCLUDE_DIRS "."
    PRIV_REQUIRES esp_driver_gpio esp_driver_i2c esp_driver_i2s
                  esp_driver_spi esp_lcd esp_psram esp_timer spi_flash esp_codec_dev
)
target_compile_features(${COMPONENT_LIB} PRIVATE cxx_std_17)
