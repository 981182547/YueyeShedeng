import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/cloud_api.dart';
import '../ble/ble_manager.dart';
import '../ble/protocol.dart';
import '../i18n/strings.dart';
import '../models/knob_models.dart';
import '../models/lamp.dart';
import '../theme.dart';

enum ConnState { disconnected, connecting, connected }

/// 全局状态管理 —— 同时支撑「真实 BLE + FastAPI 后台」与「一键模拟演示模式」。
class AppState extends ChangeNotifier {
  final SharedPreferences prefs;
  late final CloudApi api;
  BleManager? ble;
  void Function(String msg)? onToast;

  AppState(this.prefs) {
    api = CloudApi(
      baseUrl: prefs.getString('server_url') ?? 'https://api.auroraspotlight.example.com',
      authToken: prefs.getString('auth_token'),
    );
  }

  static Future<AppState> create() async {
    final st = AppState(await SharedPreferences.getInstance());
    st._loadPrefs();
    return st;
  }

  void _loadPrefs() {
    lang = prefs.getString('lang') == 'en' ? AppLang.en : AppLang.zh;
    demoMode = prefs.getBool('demo_mode') ?? false;
    aiEnabled = prefs.getBool('ai_enabled') ?? true;
    aiRoleId = prefs.getString('ai_role') ?? kAiRoles.first.id;
    aiToneId = prefs.getString('ai_tone') ?? kVoiceTones.first.id;
    savedHotspots = prefs.getStringList('saved_hotspots') ?? ['Jeep-CarWiFi'];
    if (demoMode) _startDemoSimulation();
  }

  void _toast(String msg) {
    statusLog = msg;
    onToast?.call(msg);
  }

  // ---- 语言 ----
  AppLang lang = AppLang.zh;
  S get s => S(lang);
  bool get zh => lang == AppLang.zh;

  void toggleLang() {
    lang = lang == AppLang.zh ? AppLang.en : AppLang.zh;
    prefs.setString('lang', lang == AppLang.en ? 'en' : 'zh');
    notifyListeners();
  }

  // ---- 模拟演示模式 ----
  bool demoMode = false;
  Timer? _demoTimer;
  Timer? _otaTimer;
  Timer? _toneTimer;
  double _demoTick = 0;

  void setDemoMode(bool on) {
    if (demoMode == on) return;
    demoMode = on;
    prefs.setBool('demo_mode', on);
    if (on) {
      ble?.disconnect(silent: true);
      _startDemoSimulation();
      _toast(zh ? '已开启模拟演示模式' : 'Demo simulation mode ON');
    } else {
      _stopDemoSimulation();
      conn = ConnState.disconnected;
      synced = false;
      wifiStatus = const WifiStatus();
      _toast(zh ? '已切回真实硬件模式' : 'Switched to real hardware mode');
    }
    notifyListeners();
  }

  void _startDemoSimulation() {
    _demoTimer?.cancel();
    conn = ConnState.connected;
    synced = true;
    deviceVersion = Protocol.fwVersionKnob;
    boards = kAllBoards;
    chMask = (1 << chOf(0, LampFn.spot)) |
        (1 << chOf(1, LampFn.spot)) |
        (1 << chOf(2, LampFn.spot)) |
        (1 << chOf(3, LampFn.spot));
    brightness = 85;
    wifiStatus = const WifiStatus(
      state: WifiConnState.connected,
      ssid: 'Jeep-CarWiFi',
      rssi: -48,
      ip: '192.168.43.18',
    );
    wifiScanResults = const [
      WifiNetwork(ssid: 'Jeep-CarWiFi', rssi: -48),
      WifiNetwork(ssid: 'iPhone 16 Pro', rssi: -55),
      WifiNetwork(ssid: 'Camp-Starlink-2.4G', rssi: -69),
      WifiNetwork(ssid: 'Garage_AP', rssi: -78),
    ];
    telemetry = const KnobTelemetry(
      batteryPct: 84,
      charging: false,
      vehicleBatteryMv: 12600,
      frontBoardLinked: true,
      rollDeg: 4.5,
      pitchDeg: 7.2,
      activeDialId: 0,
      knobFw: '2.0.1',
      frontFw: '2.0.0',
    );
    _demoTimer = Timer.periodic(const Duration(milliseconds: 900), (_) {
      _demoTick += 0.35;
      telemetry = telemetry.copyWith(
        rollDeg: double.parse((math.sin(_demoTick) * 6.5).toStringAsFixed(1)),
        pitchDeg: double.parse((3.0 + math.cos(_demoTick * 0.7) * 5.0).toStringAsFixed(1)),
      );
      notifyListeners();
    });
  }

  void _stopDemoSimulation() {
    _demoTimer?.cancel();
    _demoTimer = null;
    _otaTimer?.cancel();
    _otaTimer = null;
  }

  // ---- 连接 & 绑定 ----
  ConnState conn = ConnState.disconnected;
  String statusLog = '';
  bool synced = false;
  int? deviceVersion;
  int reportCount = 0;

  bool get isConnected => demoMode || conn == ConnState.connected;
  bool get versionMismatch =>
      !demoMode && deviceVersion != null && deviceVersion! < Protocol.fwVersionMin;

  String? get savedDeviceId => prefs.getString('device_id');
  String get boundDeviceName => demoMode
      ? 'Aurora-Knob-2.0 (Demo)'
      : (ble?.deviceLabel ?? prefs.getString('device_name') ?? s.disconnected);
  String get boundDeviceId =>
      demoMode ? 'KNOB-S3-8F2A91' : (ble?.deviceId ?? savedDeviceId ?? 'UNBOUND');

  void rememberDevice(String id, String name) {
    prefs.setString('device_id', id);
    prefs.setString('device_name', name);
    notifyListeners();
  }

  void setLog(String msg) {
    statusLog = msg;
    notifyListeners();
  }

  void setConn(ConnState c) {
    if (demoMode) return;
    conn = c;
    if (c != ConnState.connected) {
      synced = false;
      reportCount = 0;
      deviceVersion = null;
      boards = kAllBoards;
    }
    notifyListeners();
  }

  // ---- 灯光状态 ----
  int chMask = kBootMask;
  int flashMask = 0;
  int dimMask = 0;
  bool party = false;
  int brightness = 100;
  int boards = kAllBoards;

  // ---- 旋钮遥测 / 传感器 / Wi-Fi / OTA / AI ----
  KnobTelemetry telemetry = const KnobTelemetry();
  SensorConfig sensor = const SensorConfig();
  int selectedDialId = 0;
  bool wifiScanning = false;
  List<WifiNetwork> wifiScanResults = const [];
  WifiStatus wifiStatus = const WifiStatus();
  List<String> savedHotspots = const [];
  OtaState ota = const OtaState();

  bool aiEnabled = true;
  String aiRoleId = kAiRoles.first.id;
  String aiToneId = kVoiceTones.first.id;
  String? playingToneId;
  AiQuota aiQuota = const AiQuota();
  String lastVoiceTranscript = '';
  String lastVoiceReply = '';

  String get serverUrl => api.baseUrl;
  void setServerUrl(String url) {
    api.baseUrl = url.trim();
    prefs.setString('server_url', api.baseUrl);
    notifyListeners();
    _toast(zh ? '后台地址已保存' : 'Server URL saved');
  }

  // ---- 设备 Notify 消息分发 ----
  void onDeviceMessage(int op, List<int> payload) {
    if (demoMode) return;
    switch (op) {
      case Protocol.opStatus:
        final st = DeviceStatus.parse(payload);
        if (st == null) return;
        deviceVersion = st.version;
        if (versionMismatch) {
          notifyListeners();
          return;
        }
        chMask = st.chMask & kChMaskAll;
        flashMask = st.flashMask & kGroupsAll;
        dimMask = st.dimMask & kGroupsAll;
        party = st.party;
        brightness = st.brightness;
        boards = st.boards;
        synced = true;
        reportCount++;
        notifyListeners();

      case Protocol.opTelemetry:
        final t = TelemetryPacket.parse(payload);
        if (t == null) return;
        telemetry = telemetry.copyWith(
          batteryPct: t.batteryPct,
          charging: t.charging,
          vehicleBatteryMv: t.vehicleMv,
          frontBoardLinked: t.frontLinked,
          rollDeg: t.roll,
          pitchDeg: t.pitch,
          activeDialId: t.dialId,
          knobFw: t.knobFw,
          frontFw: t.frontFw,
        );
        if (t.dialId != null) selectedDialId = t.dialId!;
        sensor = sensor.copyWith(
          currentLux: t.lux,
          isNight: t.night,
          isRaining: t.rain,
        );
        notifyListeners();

      case Protocol.opWifiScanResp:
        try {
          final list = jsonDecode(utf8.decode(payload)) as List<dynamic>;
          wifiScanResults = list
              .whereType<Map<String, dynamic>>()
              .map((m) => WifiNetwork(
                    ssid: (m['s'] as String?) ?? '',
                    rssi: (m['r'] as num?)?.toInt() ?? -80,
                    secured: ((m['e'] as num?)?.toInt() ?? 1) != 0,
                  ))
              .where((w) => w.ssid.isNotEmpty)
              .toList()
            ..sort((a, b) => b.rssi.compareTo(a.rssi));
          wifiScanning = false;
          notifyListeners();
        } catch (_) {}

      case Protocol.opWifiState:
        try {
          final m = jsonDecode(utf8.decode(payload)) as Map<String, dynamic>;
          final stIdx = (m['st'] as num?)?.toInt() ?? 0;
          final st = switch (stIdx) {
            1 => WifiConnState.connecting,
            2 => WifiConnState.connected,
            3 => WifiConnState.authFailed,
            _ => WifiConnState.disconnected,
          };
          final ssid = (m['s'] as String?) ?? '';
          wifiStatus = WifiStatus(
            state: st,
            ssid: ssid,
            rssi: (m['r'] as num?)?.toInt() ?? 0,
            ip: (m['ip'] as String?) ?? '',
          );
          if (st == WifiConnState.connected && ssid.isNotEmpty) {
            _rememberHotspot(ssid);
          }
          notifyListeners();
        } catch (_) {}

      case Protocol.opOtaProgress:
        if (payload.length >= 2) {
          final ph = payload[0];
          final pct = payload[1].clamp(0, 100);
          final phase = switch (ph) {
            1 => OtaPhase.downloading,
            2 => OtaPhase.flashing,
            3 => OtaPhase.done,
            4 => OtaPhase.error,
            _ => OtaPhase.idle,
          };
          ota = ota.copyWith(phase: phase, progress: pct);
          notifyListeners();
        }
    }
  }

  // ---- 灯光查询 ----
  bool isChOn(int ch) => (chMask & (1 << ch)) != 0;
  bool isGroupFnOn(int groupId, int fn) => isChOn(chOf(groupId, fn));
  bool isGroupLit(int groupId) =>
      LampFn.all.any((fn) => isChOn(chOf(groupId, fn)));
  bool isGroupFlashing(int groupId) => ((flashMask >> groupId) & 1) == 1;
  bool isGroupDim(int groupId) => ((dimMask >> groupId) & 1) == 1;
  bool isBoardPresent(int board) => ((boards >> board) & 1) == 1;
  bool isGroupPresent(int groupId) => isBoardPresent(boardOf(groupId));
  bool isSectionPresent(Section sec) => isBoardPresent(sec.board);

  int get presentChMask {
    var m = 0;
    for (final g in kGroups) {
      if (isGroupPresent(g.id)) m |= groupBits(g.id);
    }
    return m;
  }

  bool get allDark => (chMask & presentChMask) == 0 && !party;
  int get presentGroupCount =>
      kGroups.where((g) => isGroupPresent(g.id)).length;
  int get onGroupCount =>
      kGroups.where((g) => isGroupPresent(g.id) && isGroupLit(g.id)).length;
  List<int> get partyOrder =>
      [for (final g in kPartyOrder) if (isGroupPresent(g)) g];

  int? groupAct(int groupId) =>
      groupActOf(chMask, flashMask, dimMask, groupId);

  int? sectionAct(Section sec) {
    int? act;
    for (final g in sec.groupIds) {
      final a = groupAct(g);
      if (a == null) return null;
      if (act == null) {
        act = a;
      } else if (act != a) {
        return null;
      }
    }
    return act;
  }

  bool get anyCustom =>
      kGroups.any((g) => isGroupPresent(g.id) && groupAct(g.id) == null);

  int fnDuty(int groupId, int fn) => switch (fn) {
        LampFn.spot => isGroupDim(groupId) ? FixedDuty.dim : brightness,
        LampFn.drl => FixedDuty.drl,
        LampFn.ambient => FixedDuty.ambient,
        _ => 0,
      };

  double fnIntensity(int groupId, int fn) =>
      ((fnDuty(groupId, fn) / 100) * fnDisplayScale(fn)).clamp(0.0, 1.0);

  bool get brightnessAdjustable =>
      !party &&
      kGroups.any((g) =>
          isGroupPresent(g.id) &&
          isGroupFnOn(g.id, LampFn.spot) &&
          !isGroupFlashing(g.id) &&
          !isGroupDim(g.id));

  Color groupLitColor(int groupId) {
    if (isGroupFnOn(groupId, LampFn.spot) || isGroupFnOn(groupId, LampFn.drl)) {
      return AppColors.lightWhite;
    }
    if (isGroupFnOn(groupId, LampFn.ambient)) return AppColors.lightYellow;
    return AppColors.lightWhite;
  }

  Color get litColor {
    if (party) return AppColors.lightWhite;
    final present = kGroups.where((g) => isGroupPresent(g.id));
    if (present.any((g) =>
        isGroupFnOn(g.id, LampFn.spot) || isGroupFnOn(g.id, LampFn.drl))) {
      return AppColors.lightWhite;
    }
    if (present.any((g) => isGroupFnOn(g.id, LampFn.ambient))) {
      return AppColors.lightYellow;
    }
    return AppColors.lightWhite;
  }

  // ---- 灯光操作 ----
  void applyGroups(int groups, int act) {
    party = false;
    for (var g = 0; g < kGroupCount; g++) {
      if (((groups >> g) & 1) == 0) continue;
      final gb = 1 << g;
      chMask &= ~groupBits(g);
      flashMask &= ~gb;
      dimMask &= ~gb;
      final spot = 1 << chOf(g, LampFn.spot);
      switch (act) {
        case GroupAct.white:
          chMask |= spot;
        case GroupAct.drl:
          chMask |= 1 << chOf(g, LampFn.drl);
        case GroupAct.ambient:
          chMask |= 1 << chOf(g, LampFn.ambient);
        case GroupAct.flash:
          chMask |= spot;
          flashMask |= gb;
        case GroupAct.dim:
          chMask |= spot | (1 << chOf(g, LampFn.drl));
          dimMask |= gb;
      }
    }
    notifyListeners();
    if (!demoMode) ble?.send(Protocol.groupSet(groups, act));
  }

  void applySection(Section sec, int act) => applyGroups(sec.groups, act);

  void toggleParty() {
    party = !party;
    notifyListeners();
    if (!demoMode) ble?.send(Protocol.party(party));
  }

  void _setMask(int mask) {
    party = false;
    chMask = mask & kChMaskAll;
    for (var g = 0; g < kGroupCount; g++) {
      if (!isGroupFnOn(g, LampFn.spot)) {
        flashMask &= ~(1 << g);
        dimMask &= ~(1 << g);
      }
    }
  }

  void toggleCh(int ch) {
    final on = !isChOn(ch);
    _setMask(on ? (chMask | (1 << ch)) : (chMask & ~(1 << ch)));
    notifyListeners();
    if (!demoMode) ble?.send(Protocol.channel(ch, on));
  }

  void setChMask(int mask) {
    _setMask(mask);
    notifyListeners();
    if (!demoMode) ble?.send(Protocol.chMask(chMask));
  }

  void allOn() => setChMask(kChMaskAll);
  void allOff() => setChMask(0);

  void toggleGroup(LampGroup g) {
    if (isGroupLit(g.id) && !party) {
      applyGroups(1 << g.id, GroupAct.off);
      return;
    }
    var act = GroupAct.white;
    for (final other in sectionOf(g.id).groupIds) {
      final a = groupAct(other);
      if (other != g.id && a != null && a != GroupAct.off) {
        act = a;
        break;
      }
    }
    applyGroups(1 << g.id, act);
  }

  DateTime _lastBrightSend = DateTime.fromMillisecondsSinceEpoch(0);
  void setBrightness(int duty, {bool commit = false}) {
    final v = duty.clamp(0, 100);
    if (v != brightness) {
      brightness = v;
      notifyListeners();
    }
    final now = DateTime.now();
    if (!demoMode &&
        (commit || now.difference(_lastBrightSend).inMilliseconds >= 120)) {
      _lastBrightSend = now;
      ble?.send(Protocol.brightness(brightness));
    }
  }

  void commitBrightness() => setBrightness(brightness, commit: true);

  void togglePower() {
    if (allDark) {
      final sec = isSectionPresent(kSectionMain) ? kSectionMain : kSectionAux;
      applySection(sec, GroupAct.drl);
    } else {
      applyGroups(kGroupsAll, GroupAct.off);
    }
  }

  // ---- 光敏 / 雨滴 / 爆闪 / 背光参数 ----
  void updateSensor(SensorConfig next) {
    sensor = next;
    notifyListeners();
    if (!demoMode) ble?.send(Protocol.sensorConfig(sensor));
  }

  void calibrateImu() {
    if (demoMode) {
      telemetry = telemetry.copyWith(rollDeg: 0.0, pitchDeg: 0.0);
      notifyListeners();
    } else {
      ble?.send(Protocol.calibrateImu());
    }
    _toast(s.calibrateDone);
  }

  // ---- 表盘切换 ----
  void previewDial(int id) {
    selectedDialId = id;
    notifyListeners();
  }

  void pushDialToKnob(int id) {
    selectedDialId = id;
    telemetry = telemetry.copyWith(activeDialId: id);
    notifyListeners();
    if (!demoMode) ble?.send(Protocol.setDial(id));
    final d = kDialThemes.firstWhere((e) => e.id == id);
    _toast(zh ? '已切换旋钮表盘：${d.nameZh}' : 'Knob dial set: ${d.nameEn}');
  }

  // ---- Wi-Fi 配网 ----
  void _rememberHotspot(String ssid) {
    final next = [ssid, ...savedHotspots.where((e) => e != ssid)].take(3).toList();
    savedHotspots = next;
    prefs.setStringList('saved_hotspots', next);
  }

  void removeSavedHotspot(String ssid) {
    savedHotspots = savedHotspots.where((e) => e != ssid).toList();
    prefs.setStringList('saved_hotspots', savedHotspots);
    notifyListeners();
  }

  Future<void> triggerWifiScan() async {
    wifiScanning = true;
    notifyListeners();
    if (demoMode) {
      await Future<void>.delayed(const Duration(milliseconds: 900));
      wifiScanResults = const [
        WifiNetwork(ssid: 'Jeep-CarWiFi', rssi: -46),
        WifiNetwork(ssid: 'iPhone 16 Pro', rssi: -53),
        WifiNetwork(ssid: 'Camp-Starlink-2.4G', rssi: -68),
        WifiNetwork(ssid: 'Tank300_Hotspot', rssi: -74),
        WifiNetwork(ssid: 'Open_Camp_WiFi', rssi: -82, secured: false),
      ];
      wifiScanning = false;
      notifyListeners();
      return;
    }
    if (!isConnected) {
      wifiScanning = false;
      notifyListeners();
      _toast(zh ? '请先蓝牙连接旋钮设备' : 'Connect knob via BLE first');
      return;
    }
    await ble?.send(Protocol.wifiScan());
    Future<void>.delayed(const Duration(seconds: 8), () {
      if (wifiScanning) {
        wifiScanning = false;
        notifyListeners();
      }
    });
  }

  Future<void> connectWifi(String ssid, String password) async {
    wifiStatus = WifiStatus(state: WifiConnState.connecting, ssid: ssid);
    notifyListeners();
    if (demoMode) {
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      _rememberHotspot(ssid);
      wifiStatus = WifiStatus(
        state: WifiConnState.connected,
        ssid: ssid,
        rssi: -49,
        ip: '192.168.43.21',
      );
      notifyListeners();
      _toast(zh ? '旋钮已连上 $ssid' : 'Knob connected to $ssid');
      return;
    }
    _rememberHotspot(ssid);
    await ble?.send(Protocol.wifiConnect(ssid, password));
    _toast(zh ? '已下发 Wi-Fi 凭证到旋钮…' : 'Wi-Fi credentials sent…');
  }

  // ---- 前舱 BLE 配对 ----
  Future<void> pairFrontBoard() async {
    if (demoMode) {
      telemetry = telemetry.copyWith(frontBoardLinked: false);
      notifyListeners();
      _toast(zh ? '正在搜索并配对前舱灯控板…' : 'Pairing front controller…');
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      telemetry = telemetry.copyWith(frontBoardLinked: true);
      notifyListeners();
      _toast(zh ? '前舱 BLE 链路已重新配对成功' : 'Front board paired via BLE');
      return;
    }
    await ble?.send(Protocol.pairFrontBoard());
    _toast(zh ? '已通知旋钮进入前舱配对模式' : 'Front pairing command sent');
  }

  // ---- 固件 OTA ----
  Future<void> checkOtaUpdate() async {
    ota = ota.copyWith(phase: OtaPhase.checking, progress: 0);
    notifyListeners();
    if (demoMode) {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      final alreadyNew = telemetry.knobFw == ota.latestVersion;
      ota = ota.copyWith(
        phase: alreadyNew ? OtaPhase.upToDate : OtaPhase.available,
      );
      notifyListeners();
      return;
    }
    try {
      final res = await api.checkOta(telemetry.knobFw);
      final latest = (res['version'] as String?) ?? telemetry.knobFw;
      ota = ota.copyWith(
        latestVersion: latest,
        changelogZh: (res['notes_zh'] as String?) ?? ota.changelogZh,
        changelogEn: (res['notes_en'] as String?) ?? ota.changelogEn,
        phase: latest == telemetry.knobFw ? OtaPhase.upToDate : OtaPhase.available,
      );
    } catch (e) {
      ota = ota.copyWith(phase: OtaPhase.error, message: '$e');
      _toast(zh ? '检查更新失败，请确认后台地址' : 'Update check failed');
    }
    notifyListeners();
  }

  void startOtaUpgrade() {
    if (demoMode) {
      _otaTimer?.cancel();
      ota = ota.copyWith(phase: OtaPhase.downloading, progress: 0);
      notifyListeners();
      _otaTimer = Timer.periodic(const Duration(milliseconds: 120), (t) {
        final next = ota.progress + 4;
        if (next < 70) {
          ota = ota.copyWith(phase: OtaPhase.downloading, progress: next);
        } else if (next < 100) {
          ota = ota.copyWith(phase: OtaPhase.flashing, progress: next);
        } else {
          t.cancel();
          telemetry = telemetry.copyWith(knobFw: ota.latestVersion);
          ota = ota.copyWith(phase: OtaPhase.done, progress: 100);
          _toast(zh ? '固件升级完成，旋钮已重启至 v${ota.latestVersion}' : 'OTA done: v${ota.latestVersion}');
        }
        notifyListeners();
      });
      return;
    }
    ota = ota.copyWith(phase: OtaPhase.downloading, progress: 0);
    notifyListeners();
    ble?.send(Protocol.otaStart());
    _toast(zh ? '已下发 OTA 指令，旋钮将通过 Wi-Fi 拉取固件' : 'OTA triggered via knob Wi-Fi');
  }

  // ---- AI 语音配置 & 额度 ----
  void updateAiSettings({
    bool? enabled,
    String? roleId,
    String? toneId,
    bool? longTermMemory,
  }) {
    if (enabled != null) {
      aiEnabled = enabled;
      prefs.setBool('ai_enabled', enabled);
    }
    if (roleId != null) {
      aiRoleId = roleId;
      prefs.setString('ai_role', roleId);
    }
    if (toneId != null) {
      aiToneId = toneId;
      prefs.setString('ai_tone', toneId);
    }
    if (longTermMemory != null) {
      aiQuota = aiQuota.copyWith(longTermMemory: longTermMemory);
    }
    notifyListeners();
    if (!demoMode) {
      ble?.send(Protocol.setAiConfig(
        enabled: aiEnabled,
        roleId: aiRoleId,
        toneId: aiToneId,
        longTermMemory: aiQuota.longTermMemory,
      ));
      api
          .updateAiConfig(
            deviceId: boundDeviceId,
            enabled: aiEnabled,
            roleId: aiRoleId,
            toneId: aiToneId,
            longTermMemory: aiQuota.longTermMemory,
          )
          .catchError((_) {});
    }
    _toast(s.aiSyncDone);
  }

  void toggleTonePreview(String toneId) {
    _toneTimer?.cancel();
    if (playingToneId == toneId) {
      playingToneId = null;
      notifyListeners();
      return;
    }
    playingToneId = toneId;
    notifyListeners();
    _toneTimer = Timer(const Duration(seconds: 3), () {
      playingToneId = null;
      notifyListeners();
    });
  }

  /// 模拟一条自然语言语音控灯并联动真实灯光状态 + 额度扣减。
  void simulateVoiceCommand(String phrase, VoidCallback lightAction, String reply) {
    lastVoiceTranscript = phrase;
    lastVoiceReply = reply;
    lightAction();
    aiQuota = aiQuota.copyWith(
      todayUsed: (aiQuota.todayUsed + 1).clamp(0, aiQuota.todayLimit),
      monthUsed: (aiQuota.monthUsed + 1).clamp(0, aiQuota.monthLimit),
    );
    notifyListeners();
    _toast(reply);
  }

  Future<bool> redeemActivationCode(String code) async {
    final trimmed = code.trim().toUpperCase();
    if (trimmed.length < 6) return false;
    if (demoMode) {
      aiQuota = aiQuota.copyWith(
        planNameZh: '尊享年卡 · 已续期',
        planNameEn: 'Annual Plan · Renewed',
        expireDate: '2028-12-08',
        monthLimit: aiQuota.monthLimit + 1000,
      );
      notifyListeners();
      _toast(zh ? '激活码兑换成功，有效期延至 2028-12-08' : 'Code redeemed! Extended to 2028-12-08');
      return true;
    }
    try {
      await api.redeemCode(boundDeviceId, trimmed);
      aiQuota = await api.fetchQuota(boundDeviceId);
      notifyListeners();
      _toast(zh ? '激活码兑换成功' : 'Code redeemed');
      return true;
    } catch (_) {
      _toast(zh ? '兑换失败，请检查激活码或后台连接' : 'Redeem failed');
      return false;
    }
  }

  @override
  void dispose() {
    _stopDemoSimulation();
    _toneTimer?.cancel();
    ble?.dispose();
    super.dispose();
  }
}
