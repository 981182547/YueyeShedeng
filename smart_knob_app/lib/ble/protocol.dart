import 'dart:convert';
import 'dart:typed_data';

/// 车载智能语音旋钮 2.0 统一蓝牙协议（Nordic UART Service）。
///
/// 封包格式：[0xA5][OP][LEN_hi][LEN_lo][payload...]
/// 完全向下兼容现有 2.0 8 组 24 路控灯指令（0x11~0x20），
/// 并新增旋钮电量/姿态/Wi-Fi 配网/表盘/OTA/AI 配置指令（0x21~0x39）。
class Protocol {
  static const serviceUuid = '6e400001-b5a3-f393-e0a9-e50e24dcca9e';
  static const rxUuid = '6e400002-b5a3-f393-e0a9-e50e24dcca9e'; // App -> 设备
  static const txUuid =
      '6e400003-b5a3-f393-e0a9-e50e24dcca9e'; // 设备 -> App Notify

  static const deviceNames = ['Aurora-Knob', 'OffRoad-Light', 'Aurora-Camp'];
  static const magic = 0xA5;

  /// 支持的固件协议版本：20 = 2.0 经典控制板，21 = 2.0 智能语音旋钮。
  static const fwVersionMin = 20;
  static const fwVersionKnob = 21;

  // ---- 基础控灯（App -> 设备，兼容 2.0） ----
  static const opAltitude = 0x60;
  static const opText = 0x01;
  static const opSetVoiceServer = 0x3a;
  static const opVoiceEvent = 0x3b;
  static const opChMask = 0x11; // [b3,b2,b1,b0]
  static const opCh = 0x12; // [ch, on]
  static const opBright = 0x14; // [duty 0~100]
  static const opQuery = 0x15; // []
  static const opGroupSet = 0x16; // [groups, act]
  static const opApplyActions = 0x18;
  static const opForgetWifi = 0x3e;
  static const opParty = 0x17; // [on]

  // ---- 旋钮扩展指令（App -> 设备） ----
  static const opStrobeSpeed = 0x22;
  static const opAdjustment = 0x23;
  static const opInstrument = 0x24;
  static const opWifiScan = 0x30; // [] 触发 ESP32-S3 扫描周围 2.4G Wi-Fi
  static const opWifiConnect = 0x32; // UTF-8 JSON: {"ssid":"...","pwd":"..."}
  static const opSetDial = 0x34; // [dialId 0..6]，渲染完成由 0x21 的 dial 确认
  static const opOtaStart = 0x35; // FLS32 target version. 1.2.2 sends an empty frame.
  static const opCalibrateImu =
      0x37; // [request id, uint32 big endian] 六轴姿态仪一键水平归零
  static const opPairFront = 0x38; // [] 触发车内 S3 与前舱 C3 BLE 配对
  static const opSetAiConfig = 0x39; // UTF-8 JSON: {"enabled":true,"role":"...","tone":"...","memory":true}

  // ---- 露营电机控制盒指令（App -> 设备，选配模块） ----
  static const opMotorJog =
      0x40; // [ch(0=顶帐 1=侧帐 2=车尾), dir(0=停 1=展开 2=收回)] 点动心跳350ms
  static const opMotorStopAll = 0x41; // [] 三路电机紧急全停
  static const opPairRear = 0x42; // [] 触发车内 S3 与车尾 C3 电机盒 BLE 配对

  // ---- 设备主动上报（Notify） ----
  static const opStatus =
      0x20; // [party, flash, dim, bright, ver, m3, m2, m1, m0, boards]
  static const opTelemetry =
      0x21; // JSON：电量/充电/前舱与车尾链路/caps/电瓶mV/roll/pitch/dial
  static const opWifiScanResp =
      0x31; // UTF-8 JSON list: [{"s":"SSID","r":-52,"e":1}, ...]
  static const opWifiState =
      0x33; // UTF-8 JSON: {"st":2,"s":"SSID","r":-50,"ip":"192.168.43.12"}
  static const opOtaProgress = 0x36; // [phase, progress 0~100]
  static const opMotorStatus = 0x43; // UTF-8 JSON: {"park":true,"busy":-1,"dir":0,"lim":0,"cur":0,"sec":0}

  static Uint8List frame(int op, List<int> payload) {
    final len = payload.length;
    final out = Uint8List(4 + len);
    out[0] = magic;
    out[1] = op;
    out[2] = (len >> 8) & 0xFF;
    out[3] = len & 0xFF;
    out.setRange(4, 4 + len, payload);
    return out;
  }

  static Uint8List jsonFrame(int op, Map<String, Object?> map) =>
      frame(op, utf8.encode(jsonEncode(map)));

  static Uint8List chMask(int mask) => frame(opChMask, [
    (mask >> 24) & 0xFF,
    (mask >> 16) & 0xFF,
    (mask >> 8) & 0xFF,
    mask & 0xFF,
  ]);

  static Uint8List channel(int ch, bool on) =>
      frame(opCh, [ch & 0xFF, on ? 1 : 0]);

  static Uint8List brightness(int duty) =>
      frame(opBright, [duty.clamp(0, 100)]);

  static Uint8List query() => frame(opQuery, const []);

  static Uint8List groupSet(int groups, int act) =>
      frame(opGroupSet, [groups & 0xFF, act & 0xFF]);

  static Uint8List party(bool on) => frame(opParty, [on ? 1 : 0]);

  // 保留八字节帧长，前七字节置零。背光由独立的 0x23 指令控制。
  static Uint8List strobeSpeed(int speed) =>
      frame(opStrobeSpeed, [0, 0, 0, 0, 0, 0, 0, speed.clamp(0, 2)]);

  static Uint8List wifiScan() => frame(opWifiScan, const []);

  static Uint8List wifiConnect(String ssid, String password) =>
      jsonFrame(opWifiConnect, {'ssid': ssid, 'pwd': password});

  static Uint8List altitude(int? metres, int seconds) {
    if (metres == null) return frame(opAltitude, const [1, 0, 0, 0]);
    if (metres < -500 || metres > 10000 || seconds < 1 || seconds > 15) {
      throw ArgumentError('Invalid altitude or expiry');
    }
    return frame(opAltitude, [1, seconds, (metres >> 8) & 255, metres & 255]);
  }

  // Only called for an altitude frame, immediately before the queued write.
  static Uint8List? pendingAltitude(Uint8List frame, int elapsedMs) {
    if (frame.length != 8 || frame[4] != 1 || elapsedMs < 0) return null;
    if (frame[5] == 0) return frame;
    final remaining = frame[5] - elapsedMs ~/ 1000;
    if (remaining <= 0) return null;
    return Uint8List.fromList(frame)..[5] = remaining;
  }

  static Uint8List weather(Map<String, dynamic> forecast) => jsonFrame(0x3f, forecast);

  static Uint8List setDial(int dialId) {
    RangeError.checkValueInInterval(dialId, 0, 6, 'dialId');
    return frame(opSetDial, [dialId]);
  }

  static Uint8List voiceServer(String url, String token) =>
      jsonFrame(opSetVoiceServer, {'url': url, 'token': token});

  static Uint8List otaStart([String version = '']) =>
      frame(opOtaStart, utf8.encode(version));

  static Uint8List calibrateImu(int request) => frame(opCalibrateImu, [
    request >> 24,
    (request >> 16) & 255,
    (request >> 8) & 255,
    request & 255,
  ]);

  static Uint8List adjust(int channel, int value) =>
      frame(opAdjustment, [channel, value.clamp(channel == 1 ? 5 : 0, 100)]);

  static Uint8List pairFrontBoard() => frame(opPairFront, const []);

  static Uint8List motorJog(int ch, int dir) =>
      frame(opMotorJog, [ch & 0xFF, dir & 0xFF]);

  static Uint8List motorStopAll() => frame(opMotorStopAll, const []);

  static Uint8List pairRearBoard() => frame(opPairRear, const []);

  static Uint8List setAiConfig({
    required bool enabled,
    required String roleId,
    required String toneId,
    required bool longTermMemory,
    int? request,
  }) => jsonFrame(opSetAiConfig, {
    'enabled': enabled,
    'role': roleId,
    'tone': toneId,
    'memory': longTermMemory,
    'req': ?request,
  });
}

class DeviceStatus {
  final bool party;
  final int flashMask;
  final int dimMask;
  final int brightness;
  final int version;
  final int chMask;
  final int boards;

  const DeviceStatus({
    required this.party,
    required this.flashMask,
    required this.dimMask,
    required this.brightness,
    required this.version,
    required this.chMask,
    required this.boards,
  });

  static DeviceStatus? parse(List<int> p) {
    if (p.length < 5) return null;
    final ver = p[4];
    if (p.length < 9) {
      return DeviceStatus(
        party: false,
        flashMask: 0,
        dimMask: 0,
        brightness: 0,
        version: ver,
        chMask: 0,
        boards: 0x03,
      );
    }
    return DeviceStatus(
      party: p[0] != 0,
      flashMask: p[1],
      dimMask: p[2],
      brightness: p[3],
      version: ver,
      chMask: (p[5] << 24) | (p[6] << 16) | (p[7] << 8) | p[8],
      boards: p.length >= 10 ? p[9] & 0x03 : 0x03,
    );
  }
}

/// 解析 0x21 旋钮遥测帧（UTF-8 JSON，便于固件端灵活扩展字段）。
class TelemetryPacket {
  final int? batteryPct;
  final int? bars;
  final bool? charging;
  final String? powerSource;
  final int? batteryMv;
  final int? vehicleMv;
  final bool? frontLinked;
  final bool? rearLinked;
  final int? caps;
  final bool? parked;
  final double? roll;
  final double? pitch;
  final int? dialId;
  final bool? testBoard;
  final bool? voiceOnline;
  final bool instrument;
  final bool clearBattery;
  final bool clearAttitude;
  final int? mode;
  final String? knobFw;
  final String? frontFw;
  final String? rearFw;

  const TelemetryPacket({
    this.batteryPct,
    this.bars,
    this.charging,
    this.powerSource,
    this.batteryMv,
    this.vehicleMv,
    this.frontLinked,
    this.rearLinked,
    this.caps,
    this.parked,
    this.roll,
    this.pitch,
    this.dialId,
    this.testBoard,
    this.voiceOnline,
    this.instrument = false,
    this.clearBattery = false,
    this.clearAttitude = false,
    this.mode,
    this.knobFw,
    this.frontFw,
    this.rearFw,
  });

  static TelemetryPacket? parse(List<int> payload) {
    try {
      final raw = jsonDecode(utf8.decode(payload));
      if (raw is! Map<String, dynamic>) return null;
      final dial = raw['dial'];
      return TelemetryPacket(
        testBoard: raw['test'] as bool?,
        voiceOnline: raw['voice_online'] as bool?,
        instrument: raw['instrument'] == 1,
        clearBattery: raw.containsKey('bat') && raw['bat'] == null,
        clearAttitude: raw['imu'] == false,
        mode: raw['mode'] as int?,
        bars: switch (raw['bars']) { int v when v >= 0 && v <= 5 => v, _ => null },
        batteryPct: (raw['bat'] as num?)?.toInt(),
        charging: raw['chg'] is bool
            ? raw['chg'] as bool
            : raw.containsKey('chg') || raw.containsKey('pwr')
            ? false
            : null,
        powerSource: raw.containsKey('pwr') || raw.containsKey('chg')
            ? switch (raw['pwr']) {
                'usb' => 'usb',
                'rise' when raw['bat'] is num => 'rise',
                'bat' => 'bat',
                _ => '',
              }
            : null,
        batteryMv: raw['bat_mv'] is num ? (raw['bat_mv'] as num).toInt() : null,
        vehicleMv: (raw['vmv'] as num?)?.toInt(),
        frontLinked: raw['flk'] is bool ? raw['flk'] as bool : null,
        rearLinked: raw['rlk'] is bool ? raw['rlk'] as bool : null,
        caps: (raw['caps'] as num?)?.toInt(),
        parked: raw['park'] is bool ? raw['park'] as bool : null,
        roll: (raw['roll'] as num?)?.toDouble(),
        pitch: (raw['pitch'] as num?)?.toDouble(),
        dialId: dial is int && dial >= 0 && dial <= 6 ? dial : null,
        knobFw: raw['kfw'] as String?,
        frontFw: raw['ffw'] as String?,
        rearFw: raw['rfw'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

/// 解析 0x43 车尾露营电机状态上报帧（UTF-8 JSON）。
class MotorStatusPacket {
  final bool? parked;
  final int? activeCh;
  final int? activeDir;
  final int? limitMask;
  final int? currentMa;
  final int? runSeconds;

  const MotorStatusPacket({
    this.parked,
    this.activeCh,
    this.activeDir,
    this.limitMask,
    this.currentMa,
    this.runSeconds,
  });

  static MotorStatusPacket? parse(List<int> payload) {
    try {
      final raw = jsonDecode(utf8.decode(payload));
      if (raw is! Map<String, dynamic>) return null;
      return MotorStatusPacket(
        parked: raw['park'] is bool ? raw['park'] as bool : null,
        activeCh: (raw['busy'] as num?)?.toInt(),
        activeDir: (raw['dir'] as num?)?.toInt(),
        limitMask: (raw['lim'] as num?)?.toInt(),
        currentMa: (raw['cur'] as num?)?.toInt(),
        runSeconds: (raw['sec'] as num?)?.toInt(),
      );
    } catch (_) {
      return null;
    }
  }
}
