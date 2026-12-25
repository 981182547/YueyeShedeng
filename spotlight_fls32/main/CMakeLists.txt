idf_component_register(SRCS "main.cc" "panel.cc" "audio.cc"
    INCLUDE_DIRS "."
    PRIV_REQUIRES esp_driver_gpio esp_driver_i2c esp_driver_spi esp_lcd
                  esp_timer esp_psram spi_flash esp_adc esp_driver_i2s
                  esp_driver_usb_serial_jtag vfs)
target_compile_features(${COMPONENT_LIB} PRIVATE cxx_std_17)
