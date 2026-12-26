## SPOTLIGHT 1.1.7+14 · FLS32 RC10 / OJoy

点击顶栏电量可查看电量和供电提示。FLS32 的绿色闪电表示检测到 USB 主机或电压持续上升，充电状态以板上指示灯为准。选择音色并应用后，可在语音页查看圆屏的唤醒音色同步状态。

1. 在设备页连接 Aurora-Knob-FLS32 或 Aurora-Knob-OJoy，系统提示配对时点允许。收到设备状态且控制可用时顶栏显示「可控制」。出现换机提示时，在圆屏的「设置」中确认「允许新手机」。设备通过蓝牙直接回传姿态、亮度和音量，调平不用联网。
2. 在「表盘」左右滑动预览或点选主题，点击「应用到圆屏」。以设备完成绘制后回报的表盘为准，8 秒无回报会提示超时。直接在圆屏滑动时，手机跟随显示。正在预览时可点「查看当前表盘」恢复跟随。
3. 车辆停在水平地面，固定设备，在「表盘 → 调平与设置」点「水平归零」并保持静止约 2 秒。也可以在圆屏设置中归零。只在设备采样稳定、保存成功后才更新水平基准。晃动或写入失败时保留原值。重启后检查同一位置的读数。
4. 在「表盘 → 调平与设置 → 屏幕与声音」分别来回拖动屏幕亮度（5% 至 100%）和音量（0% 至 100%）。松手后等待回传，从圆屏反向调整再看手机。未确认时 3 秒后显示最近一次上报的值。
5. 测试板只模拟灯光，实际没有前舱、车尾控制和无线升级。控灯页切换白光、黄光、日行或爆闪，会应用到已亮灯组和下次点亮的灯组。全灭时只记住选择。
6. 重新连接时按设备读取角色、音色、记忆开关与用量。手动修改时先由圆屏保存，再写回云端。
7. 表盘底图由固件自带的 LVGL 渲染程序生成。运行 `spotlight_ojoy/tools/test_ui_host.ps1` 后把 `tools/host_screenshots/dial_*.png` 复制到 App 的 `assets/dials/`。中文标题与实体圆屏一致。

# SPOTLIGHT 2.0 — 车载智能语音旋钮配套 App

面向「车内 ESP32-S3 智能语音旋钮（双角色 NimBLE） ↔ 前舱 ESP32-C3 灯控板」双板无线架构的独立 Flutter 跨平台应用（Android + iOS，Bundle ID：`com.auroraspotlight.knob`）。与已上架的 `offroad_light_8lutebieban/` 完全隔离。

## 纯射灯 / 露营全套双版本兼容说明

- **默认纯射灯模式（4 Tab：`控灯 / 表盘 / AI 语音 / 设备`）**：面向只装射灯的客户（含经典 v20 板与 v21 旋钮），界面完全隐藏帐篷/车尾机构控件，清爽零干扰。
- **自动解锁露营模式（5 Tab：动态新增 `露营` Tab）**：满足以下任一条件自动出现「露营」控制页（车顶帐篷 / 侧面帐篷 / 车尾收缩安全点动 + 红色急停 + 六轴水平找平仪）：
  1. 旋钮在 `0x21` 遥测中上报 `"rlk": true` 或 `"caps"` 包含 `0x02`（或收到 `0x43` 电机状态上报 / 直连 `Aurora-Camp*`）；
  2. 用户在「设备」页开启「启用露营电机控制」或配对车尾电机盒；

## 快速联调说明

- 启动后自动回连上次绑定设备，点击顶栏蓝牙状态胶囊可扫描并连接 `Aurora-Knob*` 或兼容的 `OffRoad-Light*`（Nordic UART Service）。
- **双语切换**：顶栏右上角 `EN / 中` 实时切换。

## 蓝牙 BLE 协议（0xA5 帧）

- **Service UUID**: `6e400001-b5a3-f393-e0a9-e50e24dcca9e`
- **RX (App → 设备 Write)**: `6e400002-b5a3-f393-e0a9-e50e24dcca9e`
- **TX (设备 → App Notify)**: `6e400003-b5a3-f393-e0a9-e50e24dcca9e`
- **广播前缀匹配**: `Aurora-Knob` / `OffRoad-Light`（或广播包含上述 Service UUID）
- **帧格式**: `[0xA5][OP][LEN_hi][LEN_lo][payload...]`（建议协商 MTU 247，已支持自动分包与重组，最大 4096 B）
- **协议版本**: `v20`（兼容经典 2.0 8 组控制板）/ `v21`（智能语音旋钮）

### App → 设备（Write）

| OP | 名称 | Payload 格式 | 说明 |
|----|------|-------------|------|
| `0x11` | `opChMask` | `[b3, b2, b1, b0]`（4 B 大端） | 设置 32-bit 通道掩码（每组占 4 bit，低 3 bit 为白光/日行/氛围） |
| `0x12` | `opCh` | `[ch, on]`（2 B） | 单路开关（`ch` = `group*4 + fn`，`on` = 0/1） |
| `0x14` | `opBright` | `[duty]`（1 B，`0~100`） | 设置白光亮度占空比（拖拽 120 ms 节流） |
| `0x15` | `opQuery` | 空 | 查询当前灯光状态（触发设备回 `0x20`） |
| `0x16` | `opGroupSet` | `[groups, act]`（2 B） | 整组动作：`0`=关、`1`=白光、`2`=日行、`3`=氛围、`4`=爆闪、`5`=微亮 |
| `0x17` | `opParty` | `[on]`（1 B） | 娱乐模式（8 组轮流爆闪）开关 |
| `0x23` | `opAdjustment` | [通道, 百分比] | 1 屏幕亮度，2 扬声器音量 |
| `0x22` | `opStrobeSpeed` | `[0,0,0,0,0,0,0,speed]` | 前舱爆闪节奏（0 慢、1 三连闪、2 快），OJoy 不发送此帧 |
| `0x30` | `opWifiScan` | 空 | 触发 ESP32-S3 扫描周围 2.4G Wi-Fi 热点 |
| `0x32` | `opWifiConnect` | UTF-8 JSON `{"ssid":"...","pwd":"..."}` | 下发热点凭证 |
| `0x34` | `opSetDial` | `[dialId]`（1 B，`0~5`） | 请求切换圆屏表盘；仅在设备完成渲染并通过 `0x21` 上报匹配的 `dial` 后确认成功，BLE 写入完成不算显示回执 |
| `0x35` | `opOtaStart` | UTF-8 URL（可空） | 通知旋钮通过 Wi-Fi 拉取固件 OTA |
| `0x37` | `opCalibrateImu` | 4 字节大端请求编号 | 水平归零，通过 0x24 相同 req 确认结果。0xffffffff 用于圆屏发起的校准 |
| `0x38` | `opPairFront` | 空 | 通知车内 S3 搜索配对前舱 C3 BLE 灯控板 |
| `0x39` | `opSetAiConfig` | UTF-8 JSON `{"enabled":true,"role":"copilot","tone":"zh_male_steady","memory":true}` | 同步 AI 开关、人设、音色与长期记忆 |
| `0x40` | `opMotorJog` | `[ch, dir]`（2 B：`ch` 0=车顶帐篷/1=侧边帐/2=车尾收缩；`dir` 0=停/1=展开/2=收回） | 按住点动心跳指令（App 按住每 350ms 续发，松手发 `dir=0`；固件建议超时 600ms 自动急停） |
| `0x41` | `opMotorStopAll` | 空 | 三路电机紧急全停（App 连续发 2 次防丢包） |
| `0x42` | `opPairRear` | 空 | 通知车内 S3 搜索配对车尾 C3 电机控制盒 |

### 设备 → App（Notify）

| OP | 名称 | Payload 格式 | 说明 |
|----|------|-------------|------|
| `0x20` | `opStatus` | `[party, flash, dim, bright, ver, m3, m2, m1, m0, boards]`（10 B） | 兼容 2.0 灯光状态上报 |
| `0x21` | `opTelemetry` | UTF-8 JSON `{"bat":84,"chg":false,"vmv":12600,"flk":true,"rlk":false,"caps":1,"park":true,"roll":4.2,"pitch":7.5,"dial":0,"kfw":"2.0.1","ffw":"2.0.0","rfw":"2.0.0"}` | 旋钮电量、电瓶 mV、前舱/车尾 BLE 链路、模块能力位 `caps`（bit0=灯/bit1=露营）、驻车状态、六轴姿态、固件版本（全部字段可选） |
| `0x24` | `opInstrument` | JSON 约 5 Hz | imu、roll、pitch、scr、vol、req、level、cal、seq、prefs，调平状态有 ready / sampling / moving / missing / saved / write_failed |
| `0x31` | `opWifiScanResp` | UTF-8 JSON `[{"s":"SSID","r":-52,"e":1}, ...]` | 扫描到的 2.4G Wi-Fi 列表（`e`: 0=开放, 1=加密） |
| `0x33` | `opWifiState` | UTF-8 JSON `{"st":2,"s":"SSID","r":-50,"ip":"192.168.43.12"}` | `st`: `0`=未配网、`1`=连接中、`2`=已连网、`3`=密码错误 |
| `0x36` | `opOtaProgress` | `[phase, progress]`（2 B，`progress 0~100`） | `phase`: `0`=idle、`1`=下载、`2`=刷写、`3`=完成、`4`=失败 |
| `0x43` | `opMotorStatus` | UTF-8 JSON `{"park":true,"busy":-1,"dir":0,"lim":0,"cur":0,"sec":0}` | 车尾电机盒状态：驻车互锁、活动通道/方向、6-bit 限位标志、可选电流 mA、持续秒数 |

## FastAPI 后台接口（`lib/api/cloud_api.dart`）

### 小北与音色试听（1.1.7）

- 在「AI 语音」页分别选择音色与角色。音色列表取手机内置项与服务器支持项的交集，RC10 配套服务支持 12 项。右侧播放键用于手机试听，选中后点击「使用」才写入设备和云端。试听会调用 TTS。
- FLS32 RC10 支持按当前音色预载唤醒回复。圆屏确认收到后手机才显示音色一致。若下载失败可重试。此处的圆屏音量与「手机自动朗读」相互独立。
- 设备页只显示估计电量和电池图标，前舱电瓶保留状态和低电量提醒。FLS32 的绿色闪电由 USB 数据连接和电压趋势推断。联网后点击「更换网络」可再次扫描。控灯页提供 15%、35%、60% 和 100% 四档白光亮度。
- 默认开启「自动播报 AI 回复」，可关闭。回复旁的喇叭按钮支持重播/停止；控灯动作先执行，随后独立合成音频。
- 手机回复由手机播放；OJoy测试固件已另行接入板上收音、云端识别和扬声器播报，需实板联调验收。
- 1.0.4起内置测试入口 `http://101.201.141.90:8000`，不提供客户服务器设置。正式发布前切换HTTPS/WSS。
- 后端更新后需重启。新接口：`GET /api/v1/voice/voices`、`POST /api/v1/voice/tts`；TTS 复用服务器百炼Key，App 不保存密钥。

1.0.4起按 [自动激活绑定说明](../smart_knob_server/deploy/ACTIVATION.md) 使用独立设备/手机凭证；出厂身份准备由开发者完成，客户只需配网。以下业务接口按已绑定设备授权：

| 方法 | 路径 | 说明 |
|------|------|------|
| `GET` | `/api/v1/devices/{id}/quota` | 查询套餐、到期日、今日/本月用量与长期记忆摘要 |
| `PUT` | `/api/v1/devices/{id}/ai-config` | 同步 AI 语音开关、角色、音色、长期记忆 |
| `POST` | `/api/v1/devices/{id}/redeem` | 兑换卡密 / 激活码续期（`{"code":"..."}`） |
| `GET` | `/api/v1/ota/latest?current=2.0.1` | 检查最新固件版本与中英更新日志 |
| `POST` | `/api/v1/devices/bind` | 绑定设备别名（`{"device_id":"...","alias":"..."}`） |

## 本地与云端构建

- **云端构建**：推送到 `main`（改动 `smart_knob_app/**`）或在 GitHub Actions 手动运行 `构建智能旋钮 2.0 App（Android + iOS）`，下载 `SPOTLIGHT-KNOB-android` / `SPOTLIGHT-KNOB-ios-unsigned`。
- **本地常用命令**：
  - `flutter pub get`
  - `flutter analyze --no-fatal-infos`
  - `flutter run`（连接真机调试）
