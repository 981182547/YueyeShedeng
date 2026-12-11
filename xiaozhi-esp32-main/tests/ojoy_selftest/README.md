# OJoy 独立硬件自检 0.1.0

用于用户指定的 OJoy 1.6 英寸圆屏开发板。它是放在小智源码树里的**独立 ESP-IDF 工程**，不是小智开发板选项；不会修改现有小智板型、语音状态机或正式射灯固件。本阶段只测试硬件，不连接 Wi-Fi、蓝牙或云端，也不包含任何服务器口令和百炼 Key。

## 硬件依据

- 板型和引脚：`D:/MZF/boardnew/aily-blockly-boards/oj_ojoy/board.json`。
- 音频、IMU、RTC：`D:/MZF/OJoy_tests/` 的三个例程。
- CH13613 初始化及 CHSC6417 触摸协议：`D:/MZF/测试例程/CH13613_AMOLED/` 和 `1.6-amoled-480x480-qspi-ch13613` 中的本地例程。寄存器序列来源记录为屏厂 Truly 简码 / `gitee.com/blsncd/1.6-amoled-480x480-qspi-ch13613`。本工程重新实现传输与测试 UI，不依赖 Arduino 图形库。
- ES8311 初始化方式参考小智现有 `main/audio/codecs/es8311_audio_codec.cc`，驱动使用 Espressif `esp_codec_dev ~1.6.2`。
- 目标：ESP32-S3，16MB QIO Flash，OPI PSRAM。USB GPIO19/20；保留 GPIO3、电源相关未确认引脚、RTC_INT GPIO44、SD 引脚，不作为灯光或电机输出。

引脚集中在 `main/board_pins.h`：

- 主 I2C：SDA5/SCL4；ES8311 0x18、RTC 0x51、BQ27220 0x55、QMI8658 0x6B（兼顾 0x6A）。
- 音频：MCLK6/BCLK14/WS12，ESP 输出 DOUT11，ESP 输入 DIN13；AW8010 功放 GPIO9 高电平使能。初始化和录音时功放关闭。
- 屏幕：CH13613 480×480，CS45/CLK17/D0=8/D1=16/D2=15/D3=18/RST7；TE38 本次未启用。
- 触摸：CHSC6417 0x2E，SDA21/SCL47/RST48/INT10；独立 I2C1。
- BOOT=GPIO0；BTN=GPIO46。GPIO46 只输入，不启用软件上下拉；现有引脚表没有给 BTN 有效极性，启动时学习松开状态，开机时请勿按住 BTN。

## 云端编译与烧录

根仓库 Actions 工作流为 **OJoy 硬件自检固件**（`.github/workflows/build_ojoy_selftest.yml`）。修改本目录或工作流并推送 main 会自动编译；也支持 Run workflow。使用 [Espressif 官方 IDF 镜像](https://docs.espressif.com/projects/esp-idf/en/stable/esp32s3/api-guides/tools/idf-docker-image.html) `release-v6.1`，不构建小智全量依赖或 App。

下载产物 `OJOY-SELFTEST-ESP32S3`，解压后烧录 `OJOY-SELFTEST-ESP32S3.bin`：

- 芯片选择 **ESP32-S3**，烧录地址 **0x0**（合并包），Flash 16MB，QIO/80MHz。
- 串口选择板子的 USB 串口；首次连接或无法进入下载模式时，按住 BOOT 再按 RESET/重新插 USB，连接后松开 BOOT。
- 串口日志速率 115200。使用原生 USB Serial/JTAG，通常位于 GPIO19/20 的 USB 接口，不是 GPIO43/44 外接 UART。
- 合并包会替换当前固件和分区布局，可能覆盖旧 NVS 内容。需要恢复原固件/数据时，烧录前先用 esptool 备份原板的完整 16MB Flash；自检运行本身不保存 NVS，不写 TF 卡。
- 本阶段没有实际连接/烧录板子；云端编译成功不等于硬件已通过。

如自行编译，在已激活 ESP-IDF 6.0.1+ 的终端进入**本目录**（不要进入小智根目录）运行 `idf.py set-target esp32s3`、`idf.py build`、`idf.py merge-bin -o OJOY-SELFTEST-ESP32S3.bin`。OPI PSRAM 是此板必要配置，默认配置文件为 `ojoy.defaults`，不会读取小智根目录的 sdkconfig。

## 测试顺序

1. 上电：先打印 Flash 容量、PSRAM 容量及 256KB 地址相关双图案内存测试；扫描两条 I2C 总线。缺失器件会明确显示 MISSING/ERROR，不自动判为通过。
2. 屏幕：自动依次显示红、绿、蓝、白、黑、灰，每色 0.7 秒，再进入测试页。确认圆屏显示完整、颜色正确、没有明显花屏/缺行；点屏幕可提前返回。
3. 触摸：点动/拖动屏幕，观察黄色十字、底部 X/Y 与触摸次数，确认四个方向坐标一致。触摸错误/越界数据不会触发测试按钮。按钮区域 174×50 像素，留有间隔；若触摸方向反转，提供实际坐标后再做映射，当前未擅自镜像。
4. **TONE**：播放 700/1000/1500Hz 三声，默认音量45%。需要亲耳确认喇叭有声；I2C ACK 和发送成功只能证明通信，不能证明扬声器正常。
5. **REC PLAY**：看到 RECORD/SPEAK NOW 时说话，录3秒后自动回放3秒。成功完成次数显示 LOOP。录放音在独立任务执行，触摸和传感器继续刷新；忙时不叠加录音请求。
6. 麦克风：MIC LIVE 下观察 RMS/PEAK，安静与说话应明显变化。RMS 去除了直流偏移；恒定偏置不会被误认为声音。红色电平/CLIP 表示采样饱和。录音回放听感仍须实际确认。
7. **RGB**：重新播放纯色测试；**RESCAN**：重扫器件、核对 QMI8658 WHO_AM_I=0x05 并初始化六轴。RTC 仅只读显示，不修改日期；振荡器停止显示 OSC STOP/UNSET。缓慢倾斜板子，IMU R/P 应变化（基于加速度的静态角度，不代表已完成安装校准）。电量计数据异常显示 GAUGE UNREADY，不伪造电量。
8. 按 BOOT 测提示音，按 BTN 测录放音，B0/B46 计数增加。串口每秒输出真实测量结果，屏幕失效时仍可用串口与物理按键测试。

串口按键不需要回车：`t` 提示音、`r` 录放音、`c` 纯色、`i` 重扫、`+`/`-` 调整下次播放音量（5%~75%）、`b` 切换屏幕亮度（低/中/高）、`h` 帮助。

未纳入此轮：SD 读写、TE 同步、RTC 中断/校时、陀螺仪完整标定、电池充放电状态验证、语音唤醒/识别、BLE、云端、实际控灯/电机。完成硬件自检后再把驱动移入独立 OJoy 小智板型并接现有服务器。

## 无板验证

`host_tests/test_math.cc` 覆盖触摸高位与无效坐标、命中边界、PCM 直流/静音/饱和电平、带符号小端数据与无效 BCD 时间。云端先执行该测试再编译固件；它不代替实际板上测试。
