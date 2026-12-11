# 自动激活与蓝牙绑定（OJoy 联调版）

客户操作只有：蓝牙连接设备 → 选择2.4GHz Wi-Fi → 输入密码。角色和音色有默认值，后续自选。服务入口固定为 `http://101.201.141.90:8000`，不再让客户填写服务器配置。

## 小智参考与本项目的取舍

已阅读本地 `xiaozhi-esp32-main/main/ota.cc`、`application.cc`、`protocols/websocket_protocol.cc` 和 `docs/ota_zh.md`。小智先报到获取配置与challenge，用户将设备显示/播报的六位码填入控制台，绑定成功后重新获取连接配置；v2使用预置硬件密钥对挑战做HMAC。普通v1不发送HMAC，不能据此宣称MAC就是密码。

本项目保留“固定入口、设备身份挑战、绑定确认、独立连接凭证、失败重试”，由现有App经蓝牙代传挑战与设备证明，省去手抄六位码。当前不依赖小智账号/控制台。不能把本方案称为与小智服务端协议兼容。

## 协议与状态

1. 每台设备使用Wi-Fi STA MAC作为编号，出厂登记独立随机256位密钥。只知道MAC不能激活，未登记设备不会创建免费套餐。
2. 板子联网请求 `/api/v1/activation/device/challenge`。服务器生成120秒随机挑战，板子用出厂密钥HMAC-SHA256证明身份。`device/complete`成功后签发独立设备Bearer凭证，云端仅存其SHA256摘要。
3. App生成本机随机安装编号，向 `app/challenge` 请求挑战，通过BLE `0x3C`传给设备。设备仅在首次绑定窗口/实体按键确认窗口，或已验证的原手机会话中签名。
4. App提交设备证明到 `app/complete`，得到90天App凭证、该手机专用BLE验证密钥、服务器签名回执。App保存到系统Keychain/Keystore，回执交给板子保存主人编号。工厂密钥永不传给App。
5. App每次蓝牙重连用 `0x3D` 对本次随机nonce签名，验证成功后允许控灯、改Wi-Fi和设置。nonce每次连接变化，旧数据不能用于下次连接。App云端凭证临近到期时通过已验证蓝牙会话自动续签。
6. HTTP接口按设备范围授权；硬件凭证不能代替App凭证，App凭证不能调用管理接口或其他设备。挑战一次性消费、有超时和请求频率限制。管理员独立使用 `X-Admin-Key`。
7. 每台设备当前仅一部手机为主人。长按实体BTN/BOOT 3秒开放2分钟换机窗口；绑定新手机撤销旧手机云端凭证，板子更换BLE主人密钥。普通断网、换Wi-Fi和重启不清除绑定。重装App后需重新按键绑定，设备记忆及套餐保留。

## 这块测试板的出厂准备（开发者操作一次）

1. 升级服务器源码，保留 `.env`、`data/`、`firmware/`；在项目虚拟环境安装requirements并重启。数据库自动新增身份表，不重置业务数据。
2. 获得这块板子的Wi-Fi STA MAC：屏幕底部或115200串口日志。不能用iOS蓝牙UUID替代。
3. **服务器的项目目录**中执行（下面MAC仅示例，必须替换成实板）：

   ```sh
   python provision_device.py --mac aa:bb:cc:dd:ee:ff --out data/factory/ojoy-identity.csv
   ```

   工具按MAC登记独立随机密钥，重复登记保留原密钥；不会在终端打印密钥。输出文件不能被网站静态访问、提交Git或发给客户。备份服务器数据库和私有身份文件，丢失它们会影响设备恢复。
4. 将该CSV通过自己的管理通道保存到开发机私有目录，用ESP-IDF环境生成NVS镜像：

   ```sh
   python -m esp_idf_nvs_partition_gen generate ojoy-identity.csv ojoy-identity.bin 0x6000
   ```

5. 当前OJoy分区表：公共 `SPOTLIGHT-OJOY-VOICE.bin` 烧 **0x0**；私有 `ojoy-identity.bin` 烧 **0xa10000**。在烧录工具中一次配置这两项，ESP32-S3/16MB/QIO/80MHz。确保私有分区最后写入，不再进行整片擦除。后续量产把登记和身份写入合并到烧录工序，客户不执行这些步骤。当前不烧eFuse。
6. 上电后App连接蓝牙，按系统提示配对、设置Wi-Fi。设备页分别显示网络、激活、绑定、语音状态。实测首次绑定、断电重启、断网恢复、错误Wi-Fi密码、换手机及原手机失效。

## 测试和正式发布边界

- 当前公网IP+HTTP仅供联调；凭证在HTTP/WS网络中可被截获，不能把测试包当成可交付的生产安全版本。正式版必须使用可信HTTPS/WSS；禁止关闭证书校验。
- BLE启用加密GATT与Secure Connections，当前Just Works不具备数字比对的防中间人保证。首次配对手机兼容性、主动攻击防护与身份分区保护需实板验收。
- 当前出厂身份暂存独立NVS分区；正式板需落实eFuse HMAC/加密存储、防回滚、受信升级和安全启动策略，另行验收，测试板不执行不可逆烧写。
- 当前不提供账号登录、多成员分享、完整转售清除流程。设备端电机仍不接受AI直接动作。
- 服务端回归：`python -m unittest discover -s tests -p test_identity.py -v`；覆盖伪造、重放、过期、跨设备、换手机撤销、WebSocket停用、限流和无共享口令时拒绝匿名访问。
