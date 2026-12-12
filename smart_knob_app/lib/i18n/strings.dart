library;

enum AppLang { zh, en }

class S {
  final AppLang lang;
  const S(this.lang);

  bool get zh => lang == AppLang.zh;

  // ── 通用 ──────────────────────────────────────────
  String get appTitle => 'SPOTLIGHT';
  String get proTag => '2.0';
  String get on => zh ? '开' : 'On';
  String get off => zh ? '关' : 'Off';
  String get allOn => zh ? '全开' : 'All On';
  String get allOff => zh ? '全关' : 'All Off';
  String get cancel => zh ? '取消' : 'Cancel';
  String get confirm => zh ? '确定' : 'Confirm';
  String get save => zh ? '保存' : 'Save';
  String get apply => zh ? '应用' : 'Apply';
  String get active => zh ? '使用中' : 'Active';

  // ── 底部 Tab（纯射灯 4 Tab；含露营盒动态解锁 5 Tab）─
  String get tabLights => zh ? '控灯' : 'Lights';
  String get tabCamp => zh ? '露营' : 'Camp';
  String get tabDials => zh ? '表盘' : 'Dials';
  String get tabAi => zh ? 'AI 语音' : 'AI Voice';
  String get tabDevice => zh ? '设备' : 'Device';

  // ── 连接 & 演示 ───────────────────────────────────
  String get connected => zh ? '已连接' : 'Connected';
  String get connecting => zh ? '连接中' : 'Connecting';
  String get disconnected => zh ? '未连接' : 'Offline';
  String get demoMode => zh ? '演示' : 'Demo';
  String get demoBanner => zh
      ? '当前为模拟演示模式（所有交互与进度均为本地仿真），点此退出以连接真实硬件'
      : 'Demo mode active (local simulation). Tap to switch back to real hardware.';
  String get turnOn => zh ? '开灯' : 'Turn on';
  String get turnOff => zh ? '关灯' : 'Turn off';
  String get devices => zh ? '蓝牙设备' : 'Bluetooth devices';

  // ── 主灯 / 辅助灯 ────────────────────────────────
  String get sectionMain => zh ? '主灯' : 'Main';
  String get sectionAux => zh ? '辅助灯' : 'Aux';
  String get notFitted => zh ? '未接' : 'Not fitted';

  // ── 整组动作 ──────────────────────────────────────
  String get actWhite => zh ? '白光' : 'White';
  String get actDrl => zh ? '日行' : 'DRL';
  String get actAmbient => zh ? '黄光' : 'Amber';
  String get actFlash => zh ? '爆闪' : 'Strobe';
  String get actDim => zh ? '微亮' : 'Dim';
  String get actOff => zh ? '关' : 'Off';

  // ── 娱乐模式 ──────────────────────────────────────
  String get party => zh ? '娱乐模式' : 'Party mode';
  String get partyHint => zh ? '8 组灯轮流爆闪' : 'All 8 groups strobe in turn';
  String get partyOnHint => zh
      ? '正在轮流爆闪，点一下恢复原来的灯光'
      : 'Strobing in turn — tap to restore previous lights';

  // ── 三路功能 ──────────────────────────────────────
  String get fnSpot => zh ? '白光' : 'White';
  String get fnDrl => zh ? '日行灯' : 'DRL';
  String get fnAmbient => zh ? '氛围灯' : 'Ambient';

  // ── 8 组灯名 ──────────────────────────────────────
  static const _groupZh = [
    '前杠灯', 'A柱直射', 'A柱侧位', '顶灯',
    '前杠内侧', '前杠外侧', '右侧灯', '左侧灯',
  ];
  static const _groupEn = [
    'Bumper', 'Pillar Spot', 'Pillar Side', 'Roof',
    'Bar Upper', 'Bar Lower', 'Right', 'Left',
  ];
  static const _subZh = [
    '保险杠两头的圆灯', 'A 柱上靠里的一对', 'A 柱上靠外的一对', '车顶灯架中间两只',
    '中网前上排灯条', '防撞杠下排灯条', '车顶灯架右端', '车顶灯架左端',
  ];
  static const _subEn = [
    'Round lamps at bumper ends', 'Inner A-pillar pair', 'Outer A-pillar pair',
    'Middle of roof bar', 'Upper light bars', 'Lower light bars',
    'Right end of roof bar', 'Left end of roof bar',
  ];
  String groupName(int g) => (zh ? _groupZh : _groupEn)[g];
  String groupSubtitle(int g) => (zh ? _subZh : _subEn)[g];

  // ── 控灯页 & 传感器快捷 ───────────────────────────
  String groupCount(int on, int total) =>
      zh ? '$on/$total 组' : '$on/$total groups';
  String get brightness => zh ? '白光亮度' : 'White brightness';
  String get channelDetail => zh ? '24 路分路独立控制' : '24-Channel Direct Control';
  String get smartSensors => zh ? '智能传感 & 爆闪' : 'Smart Sensors & Strobe';
  String get autoLight => zh ? '光敏自动调光' : 'Auto light (BH1750)';
  String get autoLightSub => zh ? '白天自动降至设定占空比，夜间全亮' : 'Dims in daytime, full output at night';
  String get rainAmber => zh ? '雨滴自动切黄光' : 'Rain → amber halo';
  String get rainAmberSub => zh ? '雨雾天气临时切换外圈氛围黄光' : 'Switch to amber fog halo when raining';
  String get dayDuty => zh ? '白天亮度' : 'Daytime duty';
  String get luxThreshold => zh ? '昼夜阈值' : 'Lux threshold';
  String get strobeSpeed => zh ? '爆闪节奏' : 'Strobe speed';
  List<String> get strobeLabels => zh
      ? const ['慢闪', '标准三连闪', '高频快闪']
      : const ['Slow', 'Triple Burst', 'Fast'];
  String get nightLabel => zh ? '夜间' : 'Night';
  String get dayLabel => zh ? '白天' : 'Day';
  String get rainLabel => zh ? '有雨' : 'Rain';
  String get dryLabel => zh ? '晴朗' : 'Dry';
  String get lowVoltWarn => zh
      ? '前舱电瓶电压偏低（<11.6V），建议关闭高功率白光防亏电'
      : 'Low vehicle battery (<11.6V) — dim spotlights to prevent drain';

  // ── 分路控制页 ────────────────────────────────────
  String get channelHint => zh
      ? '24 路直接开关，想点亮哪一路就点哪一路。\n主页上主灯、辅助灯的按钮会把整组重新设置一遍。'
      : 'Direct control over all 24 channels. Main / Aux preset buttons reset whole groups.';
  String channelNo(int ch) => zh ? '通道 CH$ch' : 'Channel CH$ch';
  String get litNow => zh ? '亮着' : 'On';
  String get customized => zh ? '自定义' : 'Custom';
  String get customizedHint => zh
      ? '有灯组在此手动修改过，回主页点一下对应模式即可一键复位。'
      : 'Some groups were customized. Tap a Main / Aux button on Lights tab to reset.';

  // ── 固件版本不匹配 ────────────────────────────────
  String get fwMismatch => zh ? '固件版本不匹配' : 'Firmware version mismatch';
  String fwMismatchDetail(int device, int minVer) => zh
      ? '控制器上报 v$device，本 App 需要 v$minVer 及以上（2.0 控制板 v20 / 2.0 旋钮 v21）。'
      : 'Controller runs v$device; requires v$minVer+ (2.0 board v20 / knob v21).';

  // ── 车图 ──────────────────────────────────────────
  String get noCarImage => zh ? '还没有车辆图片' : 'No vehicle image';
  String get noCarImageHint => zh
      ? '请放置车辆图到 assets/images/newcar.png'
      : 'Place vehicle photo at assets/images/newcar.png';

  // ── 表盘页 ────────────────────────────────────────
  String get dialPushBtn => zh ? '应用到圆屏' : 'Apply to display';
  String get dialGallery => zh ? '内置表盘' : 'Dial collection';
  String get screenBright => zh ? '屏幕亮度' : 'Screen brightness';
  String get calibrateImu => zh ? '水平归零' : 'Set level';
  String levelMessage(String key) => switch(key) {
    'sampling' => zh ? '正在调平，请保持静止…' : 'Measuring, keep still…',
    'saved' => zh ? '水平基准已保存到设备' : 'Level saved on device',
    'moving' => zh ? '设备晃动，请放稳后重试' : 'Motion detected. Keep still and retry.',
    'missing' => zh ? '姿态传感器无数据，请检查设备' : 'Motion sensor unavailable',
    'write_failed' => zh ? '保存失败，仍使用原基准' : 'Save failed. Previous level retained.',
    'timeout' => zh ? '未收到调平结果，请检查连接后重试' : 'No response. Check the connection.',
    'failed' => zh ? '调平指令发送失败，请重试' : 'Could not send. Retry.',
    'disconnected' => zh ? '连接中断，无法确认调平结果' : 'Disconnected before confirmation',
    'adjustment' => zh ? '未收到设置确认，已显示设备最新值' : 'No confirmation. Showing last device value.',
    'demo' => zh ? '模拟归零，未写入设备' : 'Simulated level only',
    _ => zh ? '请停在水平地面，固定设备，归零时保持静止约 2 秒。' : 'Park on level ground. Mount the device and keep still for two seconds.',
  };
  String get rollLabel => zh ? '侧倾' : 'ROLL';
  String get pitchLabel => zh ? '俯仰' : 'PITCH';

  // ── AI 语音页 ─────────────────────────────────────
  String get aiOnlineTitle => zh ? '圆屏语音' : 'Device voice';
  String get aiOnlineSub => zh ? '在圆屏点「语音」，按住说话，松开发送' : 'Tap Voice on the device. Hold to talk, release to send.';
  String get wakeupWords => zh ? '按住说话' : 'Hold to talk';
  String get aiRoleTitle => zh ? 'AI 角色人设' : 'AI Persona';
  String get aiToneTitle => zh ? '播报音色' : 'Voice Tone';
  String get previewTone => zh ? '试听' : 'Preview';
  String get stopPreview => zh ? '停止' : 'Stop';
  String get aiMemoryTitle => zh ? '长期对话记忆' : 'Long-Term Memory';
  String get aiMemorySub => zh
      ? '记住车主称呼、车型与控灯偏好，连续对话下句接上句'
      : 'Remembers preferences & supports multi-turn context';
  String get aiQuotaTitle => zh ? '套餐与 AI 用量额度' : 'Plan & AI Quota';
  String get todayUsage => zh ? '今日已用' : 'Today';
  String get monthUsage => zh ? '本月已用' : 'This Month';
  String get expireAt => zh ? '到期日' : 'Expires';
  String get redeemCode => zh ? '兑换激活码' : 'Redeem Code';
  String get viewPlans => zh ? '查看月卡 / 年卡' : 'Plans (Mo/Yr)';
  String get quickVoiceTest => zh ? '快捷指令' : 'Quick commands';
  String get voiceChatHint => zh ? '输入一句话测试云端 AI 与上下文记忆…' : 'Type a command to test cloud AI & memory…';
  String get voiceSend => zh ? '发送' : 'Send';
  String get clearMemory => zh ? '清空记忆' : 'Clear Memory';
  String get aiSyncDone => zh ? 'AI 语音配置已同步' : 'AI voice config synced';
  String get planModalTitle => zh ? '在线 AI 语音续费套餐（预览）' : 'AI Voice Plans (Preview)';
  String get planModalNote => zh
      ? '离线语音、旋钮表盘、蓝牙控灯永久免费。正式支付渠道将在后台上线后启用。'
      : 'Offline voice, dials & BLE control are always free. Billing activates on launch.';

  // ── 设备 / 配网 / OTA 页 ──────────────────────────
  String get bleCardTitle => zh ? '蓝牙连接与设备绑定' : 'Bluetooth & Binding';
  String get scanAndBind => zh ? '搜索 / 切换设备' : 'Scan / Switch';
  String get disconnect => zh ? '断开连接' : 'Disconnect';
  String get knobBattery => zh ? '旋钮电量' : 'Knob Battery';
  String get vehicleBattery => zh ? '前舱电瓶' : 'Car Battery';
  String get frontLink => zh ? '前舱 BLE 链路' : 'Front Link';
  String get rearLink => zh ? '车尾电机盒' : 'Rear Camp Box';
  String get linked => zh ? '已互联' : 'Linked';
  String get unlinked => zh ? '未连接' : 'Unlinked';
  String get pairFront => zh ? '配对前舱灯板' : 'Pair Front Board';
  String get pairRear => zh ? '配对车尾电机盒' : 'Pair Rear Motor Box';
  String get moduleCompatTitle => zh ? '露营扩展' : 'Hardware Kit Compatibility';
  String get moduleCompatLightsOnly => zh ? '当前仅显示射灯控制' : 'Lights only';
  String get moduleCompatFull => zh ? '已启用露营控制' : 'Lights and camping';
  String get moduleCompatSwitch => zh ? '启用露营电机控制（车顶/侧边帐/车尾收缩）' : 'Enable Camping Gear (Roof/Side/Rear)';
  String get moduleCompatSub => zh
      ? '连上车尾电机盒时会自动解锁；纯射灯客户保持关闭即可隐藏露营界面'
      : 'Auto-unlocks when rear box links; keep OFF for lights-only builds';

  // ── 露营电机控制页（安全点动）────────────────────
  String get campSafetyBanner => zh
      ? '安全点动模式：按住按钮电机运行，松手即停（断连 0.6s 自动急停）'
      : 'Hold-to-jog safety: runs while held, stops on release (0.6s failsafe)';
  String get campEmergencyStop => zh ? '紧急全停 STOP' : 'EMERGENCY STOP';
  String get campParked => zh ? '已驻车 · 可操作' : 'Parked · Ready';
  String get campDrivingLocked => zh ? '行车锁定 · 禁止操作' : 'Driving · Locked';
  String get campLevelTitle => zh ? '六轴车身水平找平助手' : '6-Axis Vehicle Leveler';
  String get campLevelOk => zh ? '车身水平良好，适合升起车顶帐篷' : 'Vehicle is level — safe to deploy roof tent';
  String get campLevelWarn => zh ? '车身倾角偏大（>8°），建议垫平后再升车顶帐篷' : 'Tilt >8° — level vehicle before lifting roof tent';
  String get campLowVoltWarn => zh ? '电瓶低于 11.8V，操作大电流电机建议先着车供电' : 'Battery <11.8V — start engine before operating motors';
  String get campIdle => zh ? '待机静止' : 'Idle';
  String get campOpening => zh ? '展开中' : 'Opening';
  String get campClosing => zh ? '收回中' : 'Closing';
  String get campLimitOpen => zh ? '已到展开限位' : 'Open limit';
  String get campLimitClose => zh ? '已到收回限位' : 'Close limit';
  String get campLightQuick => zh ? '营地灯光一键联动' : 'Camp Lighting Quick Actions';
  String get campLightAmbient => zh ? '全车暖黄氛围' : 'Camp Amber';
  String get campLightDimSpot => zh ? '关闭刺眼白光' : 'Spots Off';
  String get campLightWork => zh ? '营地照明 50%' : 'Work 50%';
  String get wifiCardTitle => zh ? '设备 Wi-Fi 配网（2.4G）' : 'Device Wi-Fi Setup (2.4G)';
  String get wifiCardSub => zh
      ? '由旋钮 ESP32-S3 扫描车内热点，iOS / Android 通用'
      : 'Scanned by knob ESP32-S3 — works on iOS & Android';
  String get scanWifi => zh ? '扫描热点' : 'Scan Wi-Fi';
  String get wifiConnected => zh ? '已连网' : 'Connected';
  String get wifiConnecting => zh ? '连接中…' : 'Connecting…';
  String get wifiAuthFail => zh ? '密码错误' : 'Auth failed';
  String get wifiDisconnected => zh ? '未配网' : 'Not configured';
  String get savedHotspots => zh ? '已记忆热点' : 'Saved hotspots';
  String get enterWifiPwd => zh ? '输入 Wi-Fi 密码' : 'Enter Wi-Fi password';
  String get otaCardTitle => zh ? '固件 OTA 在线升级' : 'Firmware OTA Update';
  String get checkUpdate => zh ? '检查更新' : 'Check Update';
  String get startOta => zh ? '开始无线升级' : 'Start OTA Upgrade';
  String get upToDate => zh ? '已是最新版本' : 'Up to date';
  String get serverConfig => zh ? 'FastAPI 后台服务器' : 'FastAPI Backend Server';
  String get demoSwitchTitle => zh ? '模拟演示模式（无硬件测试）' : 'Demo Simulation Mode';
  String get demoSwitchSub => zh
      ? '开启后仿真旋钮电量、配网、表盘、OTA 进度与 AI 对话'
      : 'Simulates knob telemetry, Wi-Fi, OTA & AI voice locally';

  // ── 蓝牙弹层 & 日志 ───────────────────────────────
  String get pickDevice => zh ? '选择旋钮 / 射灯控制器' : 'Select knob / controller';
  String get rescan => zh ? '重新搜索' : 'Rescan';
  String get scanningShort => zh ? '正在搜索附近蓝牙设备…' : 'Scanning nearby BLE…';
  String get noDeviceFound => zh
      ? '没找到设备，确认控制器已上电（或开启模拟演示模式体验）'
      : 'No devices found — power on hardware or try Demo mode';
  String get unknownDevice => zh ? '未知设备' : 'Unknown device';
  String get spotlightBadge => zh ? '支持' : 'Match';
  String get bleScanning => zh ? '正在搜索设备…' : 'Scanning…';
  String get bleNoneFound => zh ? '未找到附近设备' : 'No devices found';
  String bleFoundN(int n) => zh ? '找到 $n 个设备' : 'Found $n device(s)';
  String bleConnectingTo(String name) => zh ? '正在连接 $name…' : 'Connecting to $name…';
  String get syncPairing => zh ? '正在同步设备，如弹出蓝牙配对请求，请点配对' : 'Syncing. Accept the Bluetooth pairing request if prompted.';
  String get syncTimeout => zh ? '未收到设备状态，请确认系统蓝牙配对后重连' : 'No reports. Confirm Bluetooth pairing and reconnect.';
  String get syncing => zh ? '同步中' : 'Syncing';
  String get verifying => zh ? '待验证' : 'Verifying';
  String get controlsReady => zh ? '可控制' : 'Ready';
  String get bleConnected => zh ? '蓝牙已连接' : 'Bluetooth connected';
  String get bleTimeout => zh ? '连接超时，请重试' : 'Connection timed out';
  String bleConnectFailed(Object e) => zh ? '连接失败: $e' : 'Connect failed: $e';
  String get bleLost => zh ? '设备已断开' : 'Device disconnected';
  String bleRetryIn(int sec) => zh ? '$sec 秒后自动重连…' : 'Reconnecting in ${sec}s…';
  String bleRetryFailed(Object e) => zh ? '重连失败: $e' : 'Reconnect failed: $e';
  String get bleAutoConnecting => zh ? '正在回连上次设备…' : 'Reconnecting…';
  String get bleNoWritable => zh ? '未找到可写特征，已断开' : 'No writable characteristic';
  String bleFallbackWrite(Object uuid) => zh ? '改用写特征 $uuid' : 'Using fallback write $uuid';
  String get bleNoNotify => zh ? '未找到 Notify 特征' : 'No notify characteristic';
  String bleNotifyFailed(Object e) => zh ? '订阅上报失败: $e' : 'Notify failed: $e';
  String bleSendFailed(Object e) => zh ? '发送失败: $e' : 'Send failed: $e';
  String get bleMtuSkipped => zh ? 'MTU 协商跳过，用默认 23' : 'MTU skipped (default 23)';
  String bleScanError(Object e) => zh ? '扫描出错: $e' : 'Scan error: $e';
  String bleScanFailed(Object e) => zh ? '扫描失败: $e' : 'Scan failed: $e';
  String get bleUnsupported => zh ? '此设备不支持蓝牙' : 'Bluetooth unsupported';
  String get dialWaiting => zh ? '正在应用…' : 'Waiting for knob display…';
  String get dialTimedOut => zh
      ? '未收到旋钮显示回执，请检查设备后重试'
      : 'No display confirmation. Check the knob and retry.';
  String get dialSendFailed => zh ? '表盘发送失败，请重试' : 'Dial send failed. Please retry.';
  String get dialDisconnected => zh
      ? '连接已断开，已取消等待表盘回执'
      : 'Disconnected. Dial confirmation canceled.';
  String get dialConnectFirst => zh
      ? '请先连接旋钮并等待蓝牙通知就绪'
      : 'Connect the knob and wait for BLE notifications first.';
  String get allowNewPhoneHint => zh
      ? '请在旋钮屏幕「设置」中选择「允许新手机」后重新绑定'
      : 'On the knob screen, open Settings > Allow new phone, then bind again.';
  String get attitudeWaiting => zh ? '等待姿态数据' : 'Waiting for attitude data';
  String get voiceProcessing => zh ? '正在处理，请稍候' : 'Processing, please wait';
  String get voiceDeviceError => zh ? '设备暂时无法处理语音，请重试' : 'Device voice unavailable. Please retry.';
  String get blePermissionNeeded => zh ? '需要蓝牙与位置权限才能扫描' : 'Bluetooth & location permission needed';
  String get bleUnauthorized => zh ? '请在系统设置中允许本 App 使用蓝牙' : 'Allow Bluetooth in iOS Settings';
  String bleAdapterOff(String st) => zh ? '蓝牙$st，请开启蓝牙' : 'Bluetooth is $st';

  String adapterOn() => zh ? '已开启' : 'on';
  String adapterOff() => zh ? '已关闭' : 'off';
  String adapterTurningOn() => zh ? '正在开启' : 'turning on';
  String adapterTurningOff() => zh ? '正在关闭' : 'turning off';
  String adapterUnauthorized() => zh ? '未授权' : 'unauthorized';
  String adapterUnavailable() => zh ? '不支持' : 'unavailable';
  String adapterUnknown() => zh ? '未知' : 'unknown';
}
