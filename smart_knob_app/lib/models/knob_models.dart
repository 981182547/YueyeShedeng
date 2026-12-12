import 'package:flutter/material.dart';

/// 旋钮表盘风格枚举（对应 ESP32-S3 圆屏内置 / 云端表盘 ID）。
enum DialStyle {
  gauge,   // 0: 越野六轴姿态仪表
  track,   // 1: 赛道极速转速风
  classic, // 2: 经典黑橙大数字
  spider,  // 3: 美漫红蓝蛛网（含爆闪漫画特效）
  minimal, // 4: 极简纯色大数字
  camp,    // 5: 营地极光星轨
}

class DialTheme {
  final int id;
  final DialStyle style;
  final String nameZh;
  final String nameEn;
  final String tagZh;
  final String tagEn;
  final Color accent;

  const DialTheme({
    required this.id,
    required this.style,
    required this.nameZh,
    required this.nameEn,
    required this.tagZh,
    required this.tagEn,
    required this.accent,
  });

  String name(bool zh) => zh ? nameZh : nameEn;
  String tag(bool zh) => zh ? tagZh : tagEn;
}

const List<DialTheme> kDialThemes = [
  DialTheme(
    id: 0,
    style: DialStyle.gauge,
    nameZh: '越野姿态仪',
    nameEn: 'Off-Road Gauge',
    tagZh: '侧倾与俯仰',
    tagEn: 'Roll & pitch',
    accent: Color(0xFF62CCF5),
  ),
  DialTheme(
    id: 1,
    style: DialStyle.track,
    nameZh: '赛道极速',
    nameEn: 'Track',
    tagZh: '红黑仪表',
    tagEn: 'Sport Red',
    accent: Color(0xFFFF6573),
  ),
  DialTheme(
    id: 2,
    style: DialStyle.classic,
    nameZh: '经典黑橙',
    nameEn: 'Classic Amber',
    tagZh: '大号清晰',
    tagEn: 'Bold Dial',
    accent: Color(0xFFFFB05A),
  ),
  DialTheme(
    id: 3,
    style: DialStyle.spider,
    nameZh: '美漫蛛网',
    nameEn: 'Comic Web',
    tagZh: '双色刻度',
    tagEn: 'Dual tone',
    accent: Color(0xFF68B8FF),
  ),
  DialTheme(
    id: 4,
    style: DialStyle.minimal,
    nameZh: '纯色极简',
    nameEn: 'Pure Minimal',
    tagZh: '低耗清晰',
    tagEn: 'Clean OLED',
    accent: Color(0xFF75DDBD),
  ),
  DialTheme(
    id: 5,
    style: DialStyle.camp,
    nameZh: '营地星轨',
    nameEn: 'Camp Aurora',
    tagZh: '露营氛围',
    tagEn: 'Ambient',
    accent: Color(0xFFBCACF7),
  ),
];

/// 光敏（BH1750）、雨滴与爆闪节奏参数配置。
class SensorConfig {
  final bool autoLightEnabled; // 光敏自动调光总开关
  final int dayDuty;           // 白天白光占空比 5~100%
  final int luxThreshold;      // 昼夜切换光照阈值 10~2000 lux
  final bool rainAmberEnabled; // 检测到下雨自动切氛围黄光
  final bool autoScreenDim;    // 车内圆屏随光敏自动调节背光
  final int screenBrightness;  // 手动屏幕亮度 5~100%
  final int strobeSpeed;       // 爆闪节奏：0=慢 1=标准三连闪 2=快闪
  final bool isNight;          // 实时：当前是否判定为夜间
  final bool isRaining;        // 实时：当前是否检测到下雨
  final int currentLux;        // 实时：BH1750 照度值

  const SensorConfig({
    this.autoLightEnabled = true,
    this.dayDuty = 20,
    this.luxThreshold = 300,
    this.rainAmberEnabled = true,
    this.autoScreenDim = true,
    this.screenBrightness = 85,
    this.strobeSpeed = 1,
    this.isNight = true,
    this.isRaining = false,
    this.currentLux = 42,
  });

  SensorConfig copyWith({
    bool? autoLightEnabled,
    int? dayDuty,
    int? luxThreshold,
    bool? rainAmberEnabled,
    bool? autoScreenDim,
    int? screenBrightness,
    int? strobeSpeed,
    bool? isNight,
    bool? isRaining,
    int? currentLux,
  }) =>
      SensorConfig(
        autoLightEnabled: autoLightEnabled ?? this.autoLightEnabled,
        dayDuty: dayDuty ?? this.dayDuty,
        luxThreshold: luxThreshold ?? this.luxThreshold,
        rainAmberEnabled: rainAmberEnabled ?? this.rainAmberEnabled,
        autoScreenDim: autoScreenDim ?? this.autoScreenDim,
        screenBrightness: screenBrightness ?? this.screenBrightness,
        strobeSpeed: strobeSpeed ?? this.strobeSpeed,
        isNight: isNight ?? this.isNight,
        isRaining: isRaining ?? this.isRaining,
        currentLux: currentLux ?? this.currentLux,
      );
}

/// 硬件能力位掩码（由旋钮 0x21 遥测 caps 字段上报，兼容纯射灯与带露营电机盒双版本）。
class DeviceCap {
  static const lights = 0x01; // 前舱射灯控制板
  static const camp = 0x02;   // 车尾/车顶露营电机控制盒（车顶帐篷/侧边帐/车尾收缩）
}

/// 露营电机动作方向（与 0x40 指令 dir 字段一致）。
class CampMotorDir {
  static const stop = 0;
  static const open = 1;  // 展开 / 伸出
  static const close = 2; // 收起 / 收缩
}

/// 3 路露营机构通道定义（车尾 ESP32-C3 3×SPDT 继电器 H 桥）。
class CampChannel {
  final int id;
  final String nameZh;
  final String nameEn;
  final String descZh;
  final String descEn;
  final String openZh;
  final String openEn;
  final String closeZh;
  final String closeEn;
  final IconData icon;
  final Color accent;

  const CampChannel({
    required this.id,
    required this.nameZh,
    required this.nameEn,
    required this.descZh,
    required this.descEn,
    required this.openZh,
    required this.openEn,
    required this.closeZh,
    required this.closeEn,
    required this.icon,
    required this.accent,
  });

  String name(bool zh) => zh ? nameZh : nameEn;
  String desc(bool zh) => zh ? descZh : descEn;
  String openLabel(bool zh) => zh ? openZh : openEn;
  String closeLabel(bool zh) => zh ? closeZh : closeEn;
}

const List<CampChannel> kCampChannels = [
  CampChannel(
    id: 0,
    nameZh: '车顶帐篷',
    nameEn: 'Roof-Top Tent',
    descZh: '电动举升 / 收合 · 请先确认上方无地库限高或树枝',
    descEn: 'Electric lift & fold — check overhead clearance first',
    openZh: '按住升起',
    openEn: 'Hold Open',
    closeZh: '按住收合',
    closeEn: 'Hold Close',
    icon: Icons.holiday_village_rounded,
    accent: Color(0xFF38BDF8),
  ),
  CampChannel(
    id: 1,
    nameZh: '侧面帐篷',
    nameEn: 'Side Awning',
    descZh: '270° / 侧边遮阳帐展开与收回 · 大风天请及时收回',
    descEn: 'Side awning extend & retract — retract in high wind',
    openZh: '按住展开',
    openEn: 'Hold Extend',
    closeZh: '按住收回',
    closeEn: 'Hold Retract',
    icon: Icons.deck_rounded,
    accent: Color(0xFFFFB020),
  ),
  CampChannel(
    id: 2,
    nameZh: '车尾收缩',
    nameEn: 'Rear Slide-Out',
    descZh: '车尾拓展仓 / 尾门机构伸出与收缩 · 注意后方空间',
    descEn: 'Rear extension slide — check rear clearance first',
    openZh: '按住伸出',
    openEn: 'Hold Extend',
    closeZh: '按住收缩',
    closeEn: 'Hold Retract',
    icon: Icons.rv_hookup_rounded,
    accent: Color(0xFF34D399),
  ),
];

/// 车尾露营电机控制盒实时运行状态。
class CampState {
  final bool parked;        // 手刹/驻车互锁：true=已驻车允许动作，false=行车锁定
  final int activeCh;       // 当前动作通道 0~2，-1=静止
  final int activeDir;      // 0=停 1=展开 2=收回
  final int limitMask;      // 6-bit 限位状态：bit(ch*2)=展开到位，bit(ch*2+1)=收回到位
  final int currentMa;      // 可选电机电流(mA)
  final int runSeconds;     // 本次持续按住秒数（35s 安全超时保护）

  static const int maxSafeSeconds = 35;

  const CampState({
    this.parked = true,
    this.activeCh = -1,
    this.activeDir = CampMotorDir.stop,
    this.limitMask = 0,
    this.currentMa = 0,
    this.runSeconds = 0,
  });

  bool get isMoving => activeCh >= 0 && activeDir != CampMotorDir.stop;
  bool isChannelMoving(int ch, int dir) => activeCh == ch && activeDir == dir;
  bool isOpenLimit(int ch) => ((limitMask >> (ch * 2)) & 1) == 1;
  bool isCloseLimit(int ch) => ((limitMask >> (ch * 2 + 1)) & 1) == 1;

  CampState copyWith({
    bool? parked,
    int? activeCh,
    int? activeDir,
    int? limitMask,
    int? currentMa,
    int? runSeconds,
  }) =>
      CampState(
        parked: parked ?? this.parked,
        activeCh: activeCh ?? this.activeCh,
        activeDir: activeDir ?? this.activeDir,
        limitMask: limitMask ?? this.limitMask,
        currentMa: currentMa ?? this.currentMa,
        runSeconds: runSeconds ?? this.runSeconds,
      );
}

/// 车内旋钮硬件遥测（电量、前舱/车尾链路、电瓶电压、六轴姿态、模块能力位）。
class KnobTelemetry {
  final int? batteryPct;     // 未收到设备实测值时为 null
  final bool charging;       // Type-C 是否正在充电
  final int? vehicleBatteryMv; // 前舱电瓶实测电压（mV），未知为 null
  final bool frontBoardLinked; // 车内 S3 <-> 前舱 C3 射灯板是否已连
  final bool rearBoardLinked;  // 车内 S3 <-> 车尾 C3 电机盒是否已连
  final int capabilities;    // 模块能力位 DeviceCap
  final double? rollDeg;     // QMI8658 侧倾角（度），未知为 null
  final double? pitchDeg;    // QMI8658 俯仰角（度），未知为 null
  final int activeDialId;    // 当前旋钮正在显示的表盘 ID
  final String knobFw;       // 车内旋钮固件版本
  final String frontFw;      // 前舱灯控固件版本
  final String rearFw;       // 车尾电机盒固件版本

  const KnobTelemetry({
    this.batteryPct,
    this.charging = false,
    this.vehicleBatteryMv,
    this.frontBoardLinked = false,
    this.rearBoardLinked = false,
    this.capabilities = DeviceCap.lights,
    this.rollDeg,
    this.pitchDeg,
    this.activeDialId = -1,
    this.knobFw = '2.0.1',
    this.frontFw = '2.0.0',
    this.rearFw = '2.0.0',
  });

  double? get vehicleVolts =>
      frontBoardLinked && (vehicleBatteryMv ?? 0) > 0
          ? vehicleBatteryMv! / 1000.0
          : null;
  bool get lowVehicleBattery => (vehicleVolts ?? double.infinity) < 11.6;
  bool get lowMotorBattery => (vehicleVolts ?? double.infinity) < 11.8;
  bool get hasAttitude => rollDeg != null && pitchDeg != null;
  bool get hasCampCapability =>
      rearBoardLinked || (capabilities & DeviceCap.camp) != 0;

  KnobTelemetry copyWith({
    int? batteryPct,
    bool? charging,
    int? vehicleBatteryMv,
    bool? frontBoardLinked,
    bool? rearBoardLinked,
    int? capabilities,
    double? rollDeg,
    double? pitchDeg,
    int? activeDialId,
    bool clearAttitude = false,
    bool clearBattery = false,
    String? knobFw,
    String? frontFw,
    String? rearFw,
  }) =>
      KnobTelemetry(
        batteryPct: clearBattery ? null : batteryPct ?? this.batteryPct,
        charging: charging ?? this.charging,
        // Drop stale samples as soon as the front link goes away.
        vehicleBatteryMv: (frontBoardLinked ?? this.frontBoardLinked)
            ? vehicleBatteryMv ?? this.vehicleBatteryMv
            : null,
        frontBoardLinked: frontBoardLinked ?? this.frontBoardLinked,
        rearBoardLinked: rearBoardLinked ?? this.rearBoardLinked,
        capabilities: capabilities ?? this.capabilities,
        rollDeg: clearAttitude ? null : rollDeg ?? this.rollDeg,
        pitchDeg: clearAttitude ? null : pitchDeg ?? this.pitchDeg,
        activeDialId: activeDialId ?? this.activeDialId,
        knobFw: knobFw ?? this.knobFw,
        frontFw: frontFw ?? this.frontFw,
        rearFw: rearFw ?? this.rearFw,
      );
}

/// 旋钮端扫描到的 2.4G Wi-Fi 热点。
class WifiNetwork {
  final String ssid;
  final int rssi;
  final bool secured;

  const WifiNetwork({
    required this.ssid,
    required this.rssi,
    this.secured = true,
  });
}

enum WifiConnState { disconnected, connecting, connected, authFailed }

class WifiStatus {
  final WifiConnState state;
  final String ssid;
  final int rssi;
  final String ip;

  const WifiStatus({
    this.state = WifiConnState.disconnected,
    this.ssid = '',
    this.rssi = 0,
    this.ip = '',
  });
}

/// 固件 OTA 升级状态。
enum OtaPhase { idle, checking, available, upToDate, downloading, flashing, done, error }

class OtaState {
  final OtaPhase phase;
  final String latestVersion;
  final String changelogZh;
  final String changelogEn;
  final int progress; // 0~100
  final String message;

  const OtaState({
    this.phase = OtaPhase.idle,
    this.latestVersion = '2.1.0',
    this.changelogZh = '• 新增「营地星轨」云端表盘\n• 优化车内风噪下的 AI 语音打断灵敏度\n• 提升旋钮 BLE 双向重连速度',
    this.changelogEn = '• Added "Camp Aurora" cloud dial theme\n• Improved AI voice barge-in under cabin wind noise\n• Faster BLE reconnection with front controller',
    this.progress = 0,
    this.message = '',
  });

  OtaState copyWith({
    OtaPhase? phase,
    String? latestVersion,
    String? changelogZh,
    String? changelogEn,
    int? progress,
    String? message,
  }) =>
      OtaState(
        phase: phase ?? this.phase,
        latestVersion: latestVersion ?? this.latestVersion,
        changelogZh: changelogZh ?? this.changelogZh,
        changelogEn: changelogEn ?? this.changelogEn,
        progress: progress ?? this.progress,
        message: message ?? this.message,
      );
}

/// AI 语音角色预设。
class AiRole {
  final String id;
  final String nameZh;
  final String nameEn;
  final String descZh;
  final String descEn;
  final IconData icon;
  final Color color;

  const AiRole({
    required this.id,
    required this.nameZh,
    required this.nameEn,
    required this.descZh,
    required this.descEn,
    required this.icon,
    required this.color,
  });

  String name(bool zh) => zh ? nameZh : nameEn;
  String desc(bool zh) => zh ? descZh : descEn;
}

const List<AiRole> kAiRoles = [
  AiRole(
    id: 'copilot',
    nameZh: '硬派越野领航员',
    nameEn: 'Off-Road Copilot',
    descZh: '干脆利落，擅长控灯、坡度提醒与营地建议',
    descEn: 'Crisp & direct, built for trail lighting & tilt alerts',
    icon: Icons.explore,
    color: Color(0xFFFF3B30),
  ),
  AiRole(
    id: 'assistant',
    nameZh: '贴心副驾管家',
    nameEn: 'Warm Assistant',
    descZh: '语气亲切自然，支持连续多轮闲聊与天气播报',
    descEn: 'Friendly natural tone for multi-turn chat & weather',
    icon: Icons.support_agent,
    color: Color(0xFF38BDF8),
  ),
  AiRole(
    id: 'pro',
    nameZh: '极简车控模式',
    nameEn: 'Minimal Control',
    descZh: '只做最短指令确认（≤6 字），行车零打扰',
    descEn: 'Ultra-short confirmations for distraction-free driving',
    icon: Icons.bolt,
    color: Color(0xFFFFB020),
  ),
  AiRole(
    id: 'humor',
    nameZh: '幽默旅途搭子',
    nameEn: 'Roadtrip Buddy',
    descZh: '长途穿越解闷聊天，记住你的用车习惯',
    descEn: 'Witty travel companion that remembers your habits',
    icon: Icons.mood,
    color: Color(0xFF34D399),
  ),
];

/// AI 语音音色。
class VoiceTone {
  final String id;
  final String nameZh;
  final String nameEn;
  final String sampleZh;
  final String sampleEn;
  final String langTag;

  const VoiceTone({
    required this.id,
    required this.nameZh,
    required this.nameEn,
    required this.sampleZh,
    required this.sampleEn,
    required this.langTag,
  });

  String name(bool zh) => zh ? nameZh : nameEn;
  String sample(bool zh) => zh ? sampleZh : sampleEn;
}

const List<VoiceTone> kVoiceTones = [
  VoiceTone(
    id: 'zh_male_steady',
    nameZh: '磁性男声 · 许南川',
    nameEn: 'Male · Xunanchuan',
    sampleZh: '已为您关闭白光，切换至营地氛围灯，当前电瓶 12.6 伏。',
    sampleEn: 'White beams off, camp ambient active. Battery 12.6V.',
    langTag: 'CN / EN',
  ),
  VoiceTone(
    id: 'zh_female_clear',
    nameZh: '活力女声 · 龙安欢',
    nameEn: 'Lively Female · Anhuan',
    sampleZh: '收到，顶灯亮度已调暗到 50%，祝您夜间穿越平安。',
    sampleEn: 'Got it, roof lights dimmed to 50%. Safe travels!',
    langTag: 'CN / EN',
  ),
  VoiceTone(
    id: 'zh_female_radio',
    nameZh: '女声播报 · 龙安风悦',
    nameEn: 'Broadcast · Fengyue',
    sampleZh: '注意，当前车身侧倾 12 度，已保持主灯常亮。',
    sampleEn: 'Notice: vehicle roll at 12 degrees. Main beams active.',
    langTag: 'CN / EN',
  ),
  VoiceTone(
    id: 'en_female_dora',
    nameZh: '英语女声 · Bella',
    nameEn: 'English · Bella',
    sampleZh: 'Hey! Party mode enabled across all 8 groups.',
    sampleEn: 'Hey! Party mode enabled across all 8 groups.',
    langTag: 'EN',
  ),
];

/// AI 语音额度与套餐状态（对接 FastAPI 后台）。
class AiQuota {
  final String planNameZh;
  final String planNameEn;
  final String expireDate; // e.g. 2027-12-08
  final int todayUsed;
  final int todayLimit;
  final int monthUsed;
  final int monthLimit;
  final bool longTermMemory;
  final String memorySummaryZh;
  final String memorySummaryEn;

  final String? roleId;
  final String? toneId;
  const AiQuota({
    this.roleId,
    this.toneId,
    this.planNameZh = '等待同步',
    this.planNameEn = 'Waiting for sync',
    this.expireDate = '--',
    this.todayUsed = 0,
    this.todayLimit = 0,
    this.monthUsed = 0,
    this.monthLimit = 0,
    this.longTermMemory = true,
    this.memorySummaryZh = '',
    this.memorySummaryEn = '',
  });

  static const demo = AiQuota(
    planNameZh: '演示套餐',
    planNameEn: 'Demo plan',
    todayUsed: 14,
    todayLimit: 100,
    monthUsed: 186,
    monthLimit: 2000,
    memorySummaryZh: '演示 · 夜间顶灯常用亮度 60%。',
    memorySummaryEn: 'Demo · 60% roof lights at night.',
  );

  String planName(bool zh) => zh ? planNameZh : planNameEn;
  String memorySummary(bool zh) => zh ? memorySummaryZh : memorySummaryEn;

  AiQuota copyWith({
    String? planNameZh,
    String? planNameEn,
    String? expireDate,
    int? todayUsed,
    int? todayLimit,
    int? monthUsed,
    int? monthLimit,
    bool? longTermMemory,
    String? memorySummaryZh,
    String? memorySummaryEn,
  }) =>
      AiQuota(
        roleId: roleId,
        toneId: toneId,
        planNameZh: planNameZh ?? this.planNameZh,
        planNameEn: planNameEn ?? this.planNameEn,
        expireDate: expireDate ?? this.expireDate,
        todayUsed: todayUsed ?? this.todayUsed,
        todayLimit: todayLimit ?? this.todayLimit,
        monthUsed: monthUsed ?? this.monthUsed,
        monthLimit: monthLimit ?? this.monthLimit,
        longTermMemory: longTermMemory ?? this.longTermMemory,
        memorySummaryZh: memorySummaryZh ?? this.memorySummaryZh,
        memorySummaryEn: memorySummaryEn ?? this.memorySummaryEn,
      );
}
