import 'package:flutter/material.dart';

/// 旋钮表盘风格枚举（对应 ESP32-S3 圆屏内置 / 云端表盘 ID）。
enum DialStyle {
  gauge,   // 0: 越野六轴姿态仪表
  track,   // 1: 赛道极速转速风
  classic, // 2: 经典黑橙大数字
  spider,  // 3: 美漫红蓝蛛网（含爆闪漫画特效）
  minimal, // 4: 极简纯色大数字
  camp,    // 5: 营地极光星轨
  weather,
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
  DialTheme(
    id: 6, style: DialStyle.weather,
    nameZh: '天气预报', nameEn: 'Weather',
    tagZh: '转动看预报', tagEn: 'Hourly outlook',
    accent: Color(0xFF70D8EE),
  ),
];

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
    this.parked = false,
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
  final String powerSource;
  final int? batteryMv;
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
    this.reportedBars,
    this.charging = false,
    this.powerSource = '',
    this.batteryMv,
    this.vehicleBatteryMv,
    this.frontBoardLinked = false,
    this.rearBoardLinked = false,
    this.capabilities = DeviceCap.lights,
    this.rollDeg,
    this.pitchDeg,
    this.activeDialId = -1,
    this.knobFw = '',
    this.frontFw = '',
    this.rearFw = '',
  });

  double? get vehicleVolts =>
      frontBoardLinked && (vehicleBatteryMv ?? 0) > 0
          ? vehicleBatteryMv! / 1000.0
          : null;
  static final _rotaryVersion = RegExp(r'^fls32-1\.0\.0-rc(\d+)');
  bool get rotaryShortcuts {
    if (!knobFw.startsWith('fls32-')) return false;
    final rc = _rotaryVersion.firstMatch(knobFw);
    if (rc != null) return (int.tryParse(rc[1]!) ?? 0) >= 9;
    return knobFw.startsWith('fls32-1.') && !knobFw.startsWith('fls32-1.0.0-');
  }
  // RC11 sends the same stable segments shown by the dial. On earlier
  // devices keep the last level through small changes near a boundary.
  final int? reportedBars;
  int? get batteryBars => reportedBars ?? _bars(batteryPct, null);
  static int? _bars(int? pct, int? last) {
    if (pct == null || pct < 0 || pct > 100) return null;
    if (pct == 0) return 0;
    if (last != null && last > 0 && pct > (last-1)*20-3 && pct < last*20+3) return last;
    return (pct+19) ~/ 20;
  }
  String batteryLevel(bool zh) => switch (batteryBars) {
    0 => zh ? '即将耗尽' : 'Empty',
    1 => zh ? '偏低' : 'Low',
    2 => zh ? '较少' : 'Fair',
    3 => zh ? '适中' : 'Medium',
    4 => zh ? '较多' : 'High',
    5 => zh ? '充足' : 'Very high',
    _ => '--',
  };
  bool get lowVehicleBattery => (vehicleVolts ?? double.infinity) < 11.6;
  bool get lowMotorBattery => (vehicleVolts ?? double.infinity) < 11.8;
  bool get hasAttitude => rollDeg != null && pitchDeg != null;
  bool get hasCampCapability =>
      rearBoardLinked || (capabilities & DeviceCap.camp) != 0;

  KnobTelemetry copyWith({
    int? batteryPct,
    int? reportedBars,
    bool? charging,
    String? powerSource,
    int? batteryMv,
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
        reportedBars: clearBattery ? reportedBars : reportedBars ?? (batteryPct == null ? batteryBars : _bars(batteryPct, batteryBars)),
        batteryPct: clearBattery ? null : batteryPct ?? this.batteryPct,
        charging: charging ?? (clearBattery ? false : this.charging),
        powerSource: powerSource ?? (clearBattery ? '' : this.powerSource),
        batteryMv: clearBattery
            ? null
            : batteryMv ?? (batteryPct == null ? this.batteryMv : null),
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
enum OtaPhase { idle, checking, available, upToDate, preparing, downloading, flashing, restarting, done, error }

class OtaState {
  final OtaPhase phase;
  final String latestVersion;
  final String changelogZh;
  final String changelogEn;
  final int progress; // 0~100
  final String message;

  const OtaState({
    this.phase = OtaPhase.idle,
    this.latestVersion = '',
    this.changelogZh = '',
    this.changelogEn = '',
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
  final String id, nameZh, nameEn;
  const VoiceTone(this.id, this.nameZh, this.nameEn);
  String name(bool zh) => zh ? nameZh : nameEn;
  bool get english => id.startsWith('en_');
  bool get female => id.contains('_female_');
  String get sample => english ? "I'm here. Where shall we go today?" : '我在。今天想去哪里？我陪你一起出发。';
}

const List<VoiceTone> kVoiceTones = [
  VoiceTone('zh_male_steady', '磁性男声 · 许南川', 'Male · Xunanchuan'),
  VoiceTone('zh_female_clear', '活力女声 · 龙安欢', 'Lively Female · Anhuan'),
  VoiceTone('zh_female_radio', '女声播报 · 龙安风悦', 'Broadcast · Fengyue'),
  VoiceTone('en_female_dora', '英语女声 · Bella', 'English · Bella'),
  VoiceTone('zh_female_warm', '温暖女声 · 龙媛', 'Warm · Longyuan'),
  VoiceTone('zh_female_soft', '轻柔女声 · 龙婉', 'Soft · Longwan'),
  VoiceTone('zh_female_elegant', '知性女声 · 龙安温', 'Elegant · Anwen'),
  VoiceTone('zh_female_sweet', '甜美女声 · 龙安灵希', 'Sweet · Lingxi'),
  VoiceTone('zh_male_crisp', '清爽男声 · 龙安朗', 'Crisp · Anlang'),
  VoiceTone('zh_male_deep', '沉稳男声 · 龙三叔', 'Deep · Sanshu'),
  VoiceTone('zh_male_wise', '成熟男声 · 龙安智', 'Mature · Anzhi'),
  VoiceTone('zh_male_sunny', '阳光男声 · 龙安洋', 'Bright · Anyang'),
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

  final bool? aiEnabled;
  final String? roleId;
  final String? toneId;
  const AiQuota({
    this.aiEnabled,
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
        aiEnabled: aiEnabled,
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
