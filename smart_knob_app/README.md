# SPOTLIGHT 2.0 — 车载智能语音旋钮配套 App

面向「车内 ESP32-S3 智能语音旋钮（双角色 NimBLE） ↔ 前舱 ESP32-C3 灯控板」双板无线架构的独立 Flutter 跨平台应用（Android + iOS，Bundle ID：`com.auroraspotlight.knob`）。与已上架的 `offroad_light_8lutebieban/` 完全隔离。

## 快速联调说明

- **默认真实硬件模式（`demoMode = false`）**：启动后自动回连上次绑定设备，点击顶栏蓝牙状态胶囊可扫描并连接 `Aurora-Knob*` 或兼容的 `OffRoad-Light*`（Nordic UART Service）。
- **一键模拟演示模式**：无硬件时点击顶栏 `演示 / Demo` 胶囊（或在「设备」页 / 蓝牙弹窗内开启），可在本地仿真 8 组控灯、六轴坡度摆动、圆屏表盘旋转、2.4G Wi-Fi 配网、OTA 升级进度条及 AI 语音控灯联动。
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
| `0x22` | `opSetSensor` | `[autoLight, dayDuty, luxHi, luxLo, rainAmber, autoScreen, scrBright, strobeSpeed]`（8 B） | 光敏/雨滴/屏幕背光/爆闪节奏（`0`=慢、`1`=三连闪、`2`=快） |
| `0x30` | `opWifiScan` | 空 | 触发 ESP32-S3 扫描周围 2.4G Wi-Fi 热点 |
| `0x32` | `opWifiConnect` | UTF-8 JSON `{"ssid":"...","pwd":"..."}` | 下发热点凭证 |
| `0x34` | `opSetDial` | `[dialId]`（1 B，`0~5`） | 切换 1.6" 圆屏表盘主题 |
| `0x35` | `opOtaStart` | UTF-8 URL（可空） | 通知旋钮通过 Wi-Fi 拉取固件 OTA |
| `0x37` | `opCalibrateImu` | 空 | QMI8658 六轴姿态仪水平归零校准 |
| `0x38` | `opPairFront` | 空 | 通知车内 S3 搜索配对前舱 C3 BLE 灯控板 |
| `0x39` | `opSetAiConfig` | UTF-8 JSON `{"enabled":true,"role":"copilot","tone":"zh_male_steady","memory":true}` | 同步 AI 开关、人设、音色与长期记忆 |

### 设备 → App（Notify）

| OP | 名称 | Payload 格式 | 说明 |
|----|------|-------------|------|
| `0x20` | `opStatus` | `[party, flash, dim, bright, ver, m3, m2, m1, m0, boards]`（10 B） | 兼容 2.0 灯光状态上报 |
| `0x21` | `opTelemetry` | UTF-8 JSON `{"bat":84,"chg":false,"vmv":12600,"flk":true,"roll":4.2,"pitch":7.5,"dial":0,"lux":42,"night":true,"rain":false,"kfw":"2.0.1","ffw":"2.0.0"}` | 旋钮电量、电瓶 mV、前舱 BLE 链路、六轴姿态、光照/雨滴、固件版本（全部字段可选） |
| `0x31` | `opWifiScanResp` | UTF-8 JSON `[{"s":"SSID","r":-52,"e":1}, ...]` | 扫描到的 2.4G Wi-Fi 列表（`e`: 0=开放, 1=加密） |
| `0x33` | `opWifiState` | UTF-8 JSON `{"st":2,"s":"SSID","r":-50,"ip":"192.168.43.12"}` | `st`: `0`=未配网、`1`=连接中、`2`=已连网、`3`=密码错误 |
| `0x36` | `opOtaProgress` | `[phase, progress]`（2 B，`progress 0~100`） | `phase`: `0`=idle、`1`=下载、`2`=刷写、`3`=完成、`4`=失败 |

## FastAPI 后台接口（`lib/api/cloud_api.dart`）

服务器地址可在「设备」页底部实时修改并持久化（默认 `https://api.auroraspotlight.example.com`）：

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
