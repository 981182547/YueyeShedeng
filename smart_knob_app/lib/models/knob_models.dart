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
  final bool isCloud;

  const DialTheme({
    required this.id,
    required this.style,
    required this.nameZh,
    required this.nameEn,
    required this.tagZh,
    required this.tagEn,
    required this.accent,
    this.isCloud = false,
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
    tagZh: '坡度 · 电压',
    tagEn: 'Tilt · Volt',
    accent: Color(0xFF38BDF8),
  ),
  DialTheme(
    id: 1,
    style: DialStyle.track,
    nameZh: '赛道极速',
    nameEn: 'Track RPM',
    tagZh: '红黑仪表',
    tagEn: 'Sport Red',
    accent: Color(0xFFFF3B30),
  ),
  DialTheme(
    id: 2,
    style: DialStyle.classic,
    nameZh: '经典黑橙',
    nameEn: 'Classic Amber',
    tagZh: '大号清晰',
    tagEn: 'Bold Dial',
    accent: Color(0xFFFF9500),
  ),
  DialTheme(
    id: 3,
    style: DialStyle.spider,
    nameZh: '美漫蛛网',
    nameEn: 'Comic Web',
    tagZh: '爆闪特效',
    tagEn: 'Strobe FX',
    accent: Color(0xFF0EA5E9),
  ),
  DialTheme(
    id: 4,
    style: DialStyle.minimal,
    nameZh: '纯色极简',
    nameEn: 'Pure Minimal',
    tagZh: '低耗清晰',
    tagEn: 'Clean OLED',
    accent: Color(0xFF34D399),
    isCloud: true,
  ),
  DialTheme(
    id: 5,
    style: DialStyle.camp,
    nameZh: '营地星轨',
    nameEn: 'Camp Aurora',
    tagZh: '露营氛围',
    tagEn: 'Ambient',
    accent: Color(0xFFA78BFA),
    isCloud: true,
  ),
];

/// 光敏（BH1750）、雨滴与爆闪节奏参数配置。
class SensorConfig {
  final bool autoLightEnabled; // 光敏自动调光总开关
  final int dayDuty;           // 白天白光占空比 5~100%
  final int luxThreshold;      // 昼夜切换光照阈值 10~2000 lux
  final bool rainAmberEnabled; // 检测到下雨自动切氛围黄光
  final bool autoScreenDim;    // 车内圆屏随光敏自动调节背光
  final int screenBrightness;  // 手动屏幕亮度 10~100%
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

/// 车内旋钮硬件遥测（电量、前舱链路、电瓶电压、六轴姿态）。
class KnobTelemetry {
  final int batteryPct;      // 旋钮内置锂电池电量 0~100%
  final bool charging;       // Type-C 是否正在充电
  final int vehicleBatteryMv; // 前舱电瓶电压（mV，如 12600 = 12.6V）
  final bool frontBoardLinked; // 车内 S3 <-> 前舱 C3 无线链路是否已连
  final double rollDeg;      // QMI8658 侧倾角（度）
  final double pitchDeg;     // QMI8658 俯仰角（度）
  final int activeDialId;    // 当前旋钮正在显示的表盘 ID
  final String knobFw;       // 车内旋钮固件版本
  final String frontFw;      // 前舱灯控固件版本

  const KnobTelemetry({
    this.batteryPct = 84,
    this.charging = false,
    this.vehicleBatteryMv = 12600,
    this.frontBoardLinked = true,
    this.rollDeg = 4.2,
    this.pitchDeg = 7.5,
    this.activeDialId = 0,
    this.knobFw = '2.0.1',
    this.frontFw = '2.0.0',
  });

  double get vehicleVolts => vehicleBatteryMv / 1000.0;
  bool get lowVehicleBattery => vehicleBatteryMv > 0 && vehicleBatteryMv < 11600;

  KnobTelemetry copyWith({
    int? batteryPct,
    bool? charging,
    int? vehicleBatteryMv,
    bool? frontBoardLinked,
    double? rollDeg,
    double? pitchDeg,
    int? activeDialId,
    String? knobFw,
    String? frontFw,
  }) =>
      KnobTelemetry(
        batteryPct: batteryPct ?? this.batteryPct,
        charging: charging ?? this.charging,
        vehicleBatteryMv: vehicleBatteryMv ?? this.vehicleBatteryMv,
        frontBoardLinked: frontBoardLinked ?? this.frontBoardLinked,
        rollDeg: rollDeg ?? this.rollDeg,
        pitchDeg: pitchDeg ?? this.pitchDeg,
        activeDialId: activeDialId ?? this.activeDialId,
        knobFw: knobFw ?? this.knobFw,
        frontFw: frontFw ?? this.frontFw,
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
    nameZh: '沉稳男声 · 陆巡',
    nameEn: 'Steady Male · Atlas',
    sampleZh: '已为您关闭白光，切换至营地氛围灯，当前电瓶 12.6 伏。',
    sampleEn: 'White beams off, camp ambient active. Battery 12.6V.',
    langTag: 'CN / EN',
  ),
  VoiceTone(
    id: 'zh_female_clear',
    nameZh: '清甜女声 · 小北',
    nameEn: 'Clear Female · Aurora',
    sampleZh: '收到，顶灯亮度已调暗到 50%，祝您夜间穿越平安。',
    sampleEn: 'Got it, roof lights dimmed to 50%. Safe travels!',
    langTag: 'CN / EN',
  ),
  VoiceTone(
    id: 'zh_female_radio',
    nameZh: '专业播报 · 领航',
    nameEn: 'Pro Broadcast · Nova',
    sampleZh: '注意，当前车身侧倾 12 度，已保持主灯常亮。',
    sampleEn: 'Notice: vehicle roll at 12 degrees. Main beams active.',
    langTag: 'CN',
  ),
  VoiceTone(
    id: 'en_female_dora',
    nameZh: '英语女声 · Dora',
    nameEn: 'English · Dora',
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

  const AiQuota({
    this.planNameZh = '首年赠送 · 尊享年卡',
    this.planNameEn = '1st Year Free · Annual Plan',
    this.expireDate = '2027-12-08',
    this.todayUsed = 14,
    this.todayLimit = 100,
    this.monthUsed = 186,
    this.monthLimit = 2000,
    this.longTermMemory = true,
    this.memorySummaryZh = '偏好营地只开黄光氛围灯；夜间顶灯常用亮度 60%。',
    this.memorySummaryEn = 'Prefers amber ambient at camp; roof lights usually 60%.',
  });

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
