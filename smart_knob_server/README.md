> **2.2.0 自动激活版**：客户不再填写服务器地址/共享口令。当前固定IP测试，新设备需先完成[出厂身份登记和自动绑定](deploy/ACTIVATION.md)。公共激活入口验证每台设备的独立身份，业务接口使用设备范围内的App凭证，管理员使用X-Admin-Key。共享测试访问默认关闭。以下Codespaces/手工服务器设置内容为早期调试参考，不是新版客户使用流程。

# SPOTLIGHT 2.0 — Python FastAPI 后端服务

为 **车载智能语音旋钮 2.0**（同时兼容「纯射灯」与「射灯 + 车顶/侧边帐/车尾收缩」双套装）提供统一云端后台：

- **两级对话记忆（类似小智）**：SQLite 持久化短期滑动窗口（默认最近 8 轮）+ 长期记忆摘要（自动记住车主称呼、车型与控灯习惯），支持 OpenAI 兼容大模型 Function Calling（DeepSeek / 通义千问 / 豆包 / OpenAI）。
- **零成本开箱即用**：未配置 `LLM_API_KEY` 时自动启用内置中文多轮语义控灯引擎，支持指代上下文（例如“打开顶灯”→“关掉它”）及安全露营跳转，立即可联调 App 与 ESP32-S3。
- **套餐额度与卡密兑换**：首次绑定自动发放首年体验额度，按日/按月自动清零；管理员接口可批量生成月卡/年卡激活码用于淘宝/微信/经销商发货。
- **多板 OTA 管理**：同时管理 `knob`（车内 S3 旋钮）、`front`（前舱 C3 灯板）、`rear`（车尾 C3 电机盒）固件版本与 `.bin` 下载。

## 1. 一键本地启动

### GitHub Codespaces 临时公网测试

1. 用 GitHub 账号打开本仓库的 Code → Codespaces → New with options。
2. 创建页面填写推荐密钥 `DASHSCOPE_API_KEY`（当前百炼Key）和 `API_ACCESS_TOKEN`（自选16位以上英文数字测试口令）。密钥不会写入仓库。
3. 选最小2核环境并确认账户可用额度；配置会安装依赖并启动服务。Codespaces有账户用量限制，闲置会自动停止，不适合长期生产托管。
4. 在编辑器 PORTS 面板把8000端口的可见性设为 Public，内部协议保留HTTP；复制它提供的 `https://…-8000.app.github.dev` 地址。
5. App设备页填写该HTTPS地址与同一个测试访问口令后保存。`/health` 可公开访问，其余路由需要 `Authorization: Bearer <API_ACCESS_TOKEN>`。

服务日志位于 `smart_knob_server/data/codespace.log`。环境停止后需在GitHub重新启动；重新创建环境可能更换地址。无需电脑持续开机或手机处于同一Wi-Fi。

```powershell
cd smart_knob_server
copy .env.example .env
# 按需在 .env 里填入 LLM_API_KEY（不填也可直接跑通全部联调）
pip install -r requirements.txt
uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload
```

启动后访问交互式接口文档：`http://127.0.0.1:8000/docs`

> 手机真机联调时，把 App「设备」页底部的 **FastAPI 后台服务器** 改为你电脑局域网地址，例如 `http://192.168.1.100:8000`（手机和电脑连同一 Wi-Fi）。

## 2. 接入 DeepSeek / 通义千问大模型

编辑 `.env`：

```ini
# DeepSeek（性价比高，响应快）
LLM_BASE_URL=https://api.deepseek.com/v1
LLM_API_KEY=sk-xxxxxxxx
LLM_MODEL=deepseek-chat

# 或阿里云百炼 / 通义千问
# LLM_BASE_URL=https://dashscope.aliyuncs.com/compatible-mode/v1
# LLM_API_KEY=sk-xxxxxxxx
# LLM_MODEL=qwen-plus
```

## 3. 核心 API 一览

### 百炼工作空间 / Qwen4-Max 配置

当前本机 `.env` 已按工作空间示例准备好，填写 `DASHSCOPE_API_KEY` 后重启服务：

```ini
LLM_BASE_URL=https://ws-1nk58g8spbs5ux8y.cn-beijing.maas.aliyuncs.com/compatible-mode/v1
LLM_MODEL=qwen4-max
DASHSCOPE_API_KEY=你的百炼Key
LLM_ENABLE_THINKING=true
LLM_STREAM=true
LLM_MAX_TOKENS=8192
LLM_TIMEOUT_SEC=60
```

`LLM_API_KEY` 非空时优先使用它，否则读取 `DASHSCOPE_API_KEY`。未配置密钥时继续使用本地语义引擎。
后端合并流式文本及工具调用分片，只向 App 返回完整回复和动作，不返回思考过程。
单次模型请求总超时为 60 秒；App AI 对话等待上限已调整为 90 秒。上游失败时降级本地引擎，实际响应中的 `mode` 可用于区分。
`/health` 的 `llm_mode=llm` 只表示已配置密钥，不代表密钥、模型权限或上游网络已经验证成功。

适配器离线测试（使用模拟上游，不产生付费调用）：`python -m unittest discover -s tests -p test_llm_adapter.py -v`。
配置真实密钥后，使用 `/api/v1/voice/chat` 提问并确认返回 `mode=llm`，才算真实接通。

| 方法 | 路径 | 说明 |
|------|------|------|
| `GET` | `/health` | 健康检查与当前 LLM 模式（`llm` / `local_fallback`） |
| `POST` | `/api/v1/devices/bind` | 绑定设备及模块能力（`has_camp_module`） |
| `GET` | `/api/v1/devices/{id}/quota` | 查询套餐、到期日、今日/本月用量、长期记忆与模块开关 |
| `PUT` | `/api/v1/devices/{id}/ai-config` | 同步 AI 开关、人设、音色、长期记忆开关 |
| `PUT` | `/api/v1/devices/{id}/modules` | 切换纯射灯 / 含露营电机盒模块标志 |
| `POST` | `/api/v1/devices/{id}/redeem` | 兑换卡密续期（内置测试卡密：`AURORA-MONTH-DEMO` / `AURORA-YEAR-DEMO`） |
| `DELETE` | `/api/v1/devices/{id}/memory` | 清空短期对话历史与长期记忆摘要 |
| `POST` | `/api/v1/voice/chat` | 多轮记忆对话 + 工具调用（返回 `reply` 与 `actions` 列表） |
| `GET` | `/api/v1/ota/latest?current=2.0.0&board=knob` | 查询 `knob`/`front`/`rear` 最新固件 |
| `POST` | `/api/v1/admin/codes/generate` | 管理员批量生成月卡/年卡激活码（Header: `X-Admin-Key`） |
| `GET` | `/api/v1/admin/devices` | 管理员查看所有设备用量与到期日（Header: `X-Admin-Key`） |
| `POST` | `/api/v1/admin/ota/publish` | 管理员发布新版本固件（Header: `X-Admin-Key`） |

## 4. 运行自动化测试

语音合成接口：`GET /api/v1/voice/voices` 返回音色映射；`POST /api/v1/voice/tts` 接收 `device_id`、可选 `tone_id`、可选 `text` 和 `language`（zh/en）。不传文本时生成试听；不传音色时读取设备已保存音色。

TTS 默认使用 `qwen-audio-3.1-tts-flash` 并复用已有百炼Key/工作空间，返回 HTTPS MP3 链接。试听缓存最长12小时（最多128条），不消耗对话次数；百炼语音合成本身按供应商规则计费。失败返回明确错误，保留文字对话及控灯功能。

模拟上游测试：`python -m unittest discover -s tests -p test_tts.py -v`。
真实Key测试：`python tests/test_live_tts.py`（4个音色试听与1次真实AI对话播报，产生调用费用，样本保存在已忽略的 `data/tts_samples/`）。

```powershell
cd smart_knob_server
python tests/test_api.py
```

## 2.3.4 手机与圆屏的回复风格

将更新包中的 `app/` 覆盖到项目根目录，保留原有 `.env`、`data/` 和设备登记，重启服务后确认 `/health` 显示 2.3.4。无需改数据库、重新绑定或更换 App。人设在服务器生成回复时生效，修复退出对话按钮微闪的 0.5.7 固件可独立更新。

在 App 选中「极简车控模式」，等待「AI 语音配置已同步」，向圆屏问「你是谁」。切换为「幽默旅途搭子」并等同步后再问一次。前者回答「极简车控助手」，后者回答「我是你的幽默旅途搭子，负责接话，不抢方向盘」。无需断开连接或清空记忆。已经开始的回答不被中途打断。音色由「播报音色」单独控制，试听仍使用固定样句。

常用控灯指令、问候和自我介绍由服务器直接生成，无需额外调用聊天模型。闲聊按当前人设组织回答，复用车主记忆和话题。读数和故障提示保留准确内容。可在项目日志查找 `Voice reply`，其中 `source=dial` 表示圆屏，`source=phone` 表示手机，`role=pro` 和 `role=humor` 分别表示本轮使用了极简和幽默。此日志只记录来源、人设、回复方式和字数。

## 2.3.3 圆屏语音响应

0.5.5 圆屏无需重新烧录。北京百炼工作空间使用默认 3.1 Flash 语音模型时，连续对话自动在说话期间发送音频，等整句最终识别完成再解析指令。设备确认后才播放控灯结果。未收到第一包音频时允许回退到原 HTTP 接口，已播出的回答不会重新播放。服务异常时回退可能额外产生一次接口调用。

- 原模型为 qwen4-max 时，圆屏默认使用 qwen3.8-flash，手机仍使用原配置。需要指定圆屏模型可在 .env 添加 HARDWARE_LLM_MODEL=qwen4-max。
- 设置 HARDWARE_STREAM=false 可关闭实时识别与合成。自定义 ASR_URL 或 TTS_URL 的对应链路保留原接口。
- 在宝塔日志搜索 Hardware voice first PCM。first_pcm_ms 从服务器收到停止录音到发出第一包语音，未计入圆屏本地断句和下行播放缓冲。asr_ms 为停止后的识别等待，state_ms 和 apply_ms 为状态读取和操作确认，reply_ms 为回复生成，tts_ms 为取得第一段音频。asr 和 tts 标出实际路径，route 标出本地或大模型回复。
