import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../api/cloud_api.dart';
import '../ble/ble_manager.dart';
import '../ble/protocol.dart';
import '../i18n/strings.dart';
import '../models/knob_models.dart';
import '../models/binding_policy.dart';
import '../models/dial_transfer.dart';
import '../models/instrument.dart';

import 'dart:typed_data';

import '../models/lamp.dart';
import '../theme.dart';

enum ConnState { disconnected, connecting, connected }

/// 全局状态管理 —— 同时支撑「真实 BLE + FastAPI 后台」与「一键模拟演示模式」。
class AppState extends ChangeNotifier {
  final SharedPreferences prefs;
  late final CloudApi api;
  BleManager? ble;
  void Function(String msg)? onToast;
  void Function(int tabIndex)? onNavigateTab;

  AppState(this.prefs) {
    api = CloudApi();
    api.onUnauthorized = () {
      _credentialExpires = 0;
    };
    _audioCompleted = _audioPlayer.onPlayerComplete.listen((_) {
      if (_disposed) return;
      playingToneId = null;
      speakingReply = false;
      speechLoading = false;
      notifyListeners();
    });
  }

  static Future<AppState> create() async {
    final st = AppState(await SharedPreferences.getInstance());
    await st.prefs.remove('auth_token');
    await st.prefs.remove('server_url');
    st._loadPrefs();
    await st._loadBinding(st.boundDeviceId);
    return st;
  }

  void _loadPrefs() {
    lang = prefs.getString('lang') == 'en' ? AppLang.en : AppLang.zh;
    demoMode = prefs.getBool('demo_mode') ?? false;
    autoSpeak = prefs.getBool('auto_speak') ?? true;
    savedHotspots = prefs.getStringList('saved_hotspots') ?? [];
    campModuleManual = prefs.getBool('camp_module_enabled') ?? false;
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

  // ---- 模拟演示模式 & 硬件套装兼容 ----
  bool demoMode = false;
  bool campModuleManual = false; // 用户手动开启的露营模块（默认 false，纯射灯客户零干扰）
  bool campModuleDetected = false; // 硬件上报 rlk/caps 自动探测到的露营模块
  Timer? _demoTimer;
  Timer? _otaTimer;
  final AudioPlayer _audioPlayer = AudioPlayer();
  StreamSubscription<void>? _audioCompleted;
  int _speechGeneration = 0;
  bool _disposed = false;
  bool autoSpeak = true;
  bool speechLoading = false;
  bool speakingReply = false;
  Timer? _motorJogTimer;
  double _demoTick = 0;
  bool voiceBusy = false;

  /// 是否显示第 5 个「露营」Tab（硬件自动探测到车尾盒 或 用户手动开启）。
  bool testBoard = false;
  bool _accessGranted = true;
  bool _requiresNewPhone = false;
  bool _syncV2 = false, _pairingOpen = false;
  bool get canProvision =>
      canControl || (isConnected && !waitingForStatus && _pairingOpen);
  bool get canForgetWifi =>
      _syncV2 && canControl && wifiStatus.state == WifiConnState.connected;
  bool _checkWifiAccess() => canProvision || _requireControl();
  bool get aiConfigPending => _configPending;
  bool aiConfigDiverged = false;
  bool _voiceActive = false;
  bool get voiceActive => _voiceActive;
  int _lightRevision = 0;
  int _nextReq = 1 + math.Random.secure().nextInt(0x3fffffff);
  final _acks = <int, ({String kind, Completer<bool> result})>{};
  String? _receiptId;
  Completer<bool>? _receipt;
  int? _configRequest;
  bool? _cloudEnabled;
  Timer? _voiceRefresh;

  Future<bool> _sendConfirmed(
    int op,
    Map<String, Object?> payload,
    String kind,
  ) async {
    final req = ++_nextReq;
    final ack = Completer<bool>();
    _acks[req] = (kind: kind, result: ack);
    try {
      final frame = Protocol.jsonFrame(op, {...payload, 'req': req});
      if (frame.length > 2052) return false;
      await ble!.send(frame, reportErrors: true);
      return await ack.future.timeout(
        const Duration(seconds: 4),
        onTimeout: () => false,
      );
    } catch (_) {
      return false;
    } finally {
      _acks.remove(req);
    }
  }

  void _finishReceipt(bool ok) {
    final ack = _receipt;
    if (ack != null && !ack.isCompleted) ack.complete(ok);
  }

  bool get waitingForStatus =>
      !demoMode &&
      isConnected &&
      (ble?.notifyReady != true || ble?.waitingForStatus == true);
  bool get canControl =>
      demoMode || (isConnected && !waitingForStatus && _accessGranted);
  String get linkLabel => demoMode
      ? s.demoMode
      : switch (conn) {
          ConnState.disconnected => s.disconnected,
          ConnState.connecting => s.connecting,
          ConnState.connected =>
            waitingForStatus
                ? s.syncing
                : !_accessGranted
                ? s.verifying
                : s.controlsReady,
        };
  String get controlHint => !isConnected
      ? s.dialConnectFirst
      : waitingForStatus
      ? (statusLog == s.syncTimeout ? s.syncTimeout : s.syncPairing)
      : _pairingOpen && !_accessGranted
      ? (zh
            ? '可先设置 Wi-Fi，绑定后自动解锁控制'
            : 'Set up Wi-Fi. Controls unlock after binding.')
      : _requiresNewPhone
      ? s.allowNewPhoneHint
      : (zh ? '正在验证本机，请稍候' : 'Verifying this phone…');

  bool _requireControl() {
    if (canControl) return true;
    _toast(controlHint);
    return false;
  }

  bool get hasCampModule =>
      !testBoard && (campModuleDetected || campModuleManual);
  bool get vehicleOptions =>
      demoMode || (isConnected && !testBoard && telemetry.frontBoardLinked);
  int defaultLightMode = GroupAct.white;
  bool _browsing = false;
  bool instrumentPanel = false;
  void openInstrumentPanel(bool show) {
    instrumentPanel = show;
    notifyListeners();
  }

  int _session = 0;
  bool _current(int session) => !_disposed && _session == session;
  bool _hasQuota = false;
  bool loadingQuota = false;
  bool _quotaAttempted = false;
  bool _configPending = false;
  bool _savedMemory = true;
  String _savedRole = kAiRoles.first.id;
  String _savedTone = kVoiceTones.first.id;
  int _configRevision = 0;
  Timer? _configTimer;
  Future<void> _configWrites = Future.value();
  Completer<bool>? _configAck;
  int _scan = 0;

  void _cancelSession() {
    _session++;
    _voiceRefresh?.cancel();
    _finishReceipt(false);
    _receipt = null;
    _receiptId = null;
    for (final entry in _acks.values) {
      if (!entry.result.isCompleted) entry.result.complete(false);
    }
    _acks.clear();
    _pairingOpen = _syncV2 = _voiceActive = aiConfigDiverged = false;
    _configRequest = null;
    _cloudEnabled = null;
    _lightRevision++;
    _speechGeneration++;
    if (!_disposed &&
        (playingToneId != null || speakingReply || speechLoading)) {
      playingToneId = null;
      speakingReply = speechLoading = false;
      unawaited(_audioPlayer.stop());
    }
    _scan++;
    _configRevision++;
    _configTimer?.cancel();
    _configPending = false;
    final ack = _configAck;
    if (ack != null && !ack.isCompleted) ack.complete(false);
    _configAck = null;
    _configWrites = Future.value();
    voiceBusy = false;
    _hasQuota = _quotaAttempted = loadingQuota = false;
  }

  late final instrument = Instrument(
    write: (bytes) => canControl
        ? ble!.send(Uint8List.fromList(bytes), reportErrors: true)
        : Future<void>.error(StateError('Device is not ready')),
    changed: notifyListeners,
    feedback: (key) => _toast(s.levelMessage(key)),
  );
  void _resetInstrument({bool demo = false}) {
    _cancelSession();
    aiEnabled = true;
    aiRoleId = _savedRole = kAiRoles.first.id;
    aiToneId = _savedTone = kVoiceTones.first.id;
    aiQuota = demo ? AiQuota.demo : const AiQuota();
    instrument.reset(demo: demo);
    _browsing = false;
    testBoard = false;
    _accessGranted = true;
    _requiresNewPhone = false;
    _bindingChallenge = null;
    _lastBindAttempt = DateTime.fromMillisecondsSinceEpoch(0);
    defaultLightMode = GroupAct.white;
    strobeSpeed = 1;
    _brightnessLock?.cancel();
    _brightnessLock = null;
    _brightnessPending = null;
    party = false;
    flashMask = dimMask = chMask = 0;
    hardwareVoiceOnline = false;
    wifiStatus = const WifiStatus();
    wifiScanResults = const [];
    wifiScanning = false;
  }

  /// 是否连接了经典 v20 纯射灯板（无旋钮与露营模块）。
  bool get isClassicLightOnly =>
      !demoMode && deviceVersion == Protocol.fwVersionMin && !hasCampModule;

  void setCampModuleEnabled(bool on) {
    campModuleManual = on;
    if (!on && !telemetry.hasCampCapability) {
      campModuleDetected = false;
    }
    prefs.setBool('camp_module_enabled', on);
    if (demoMode) {
      telemetry = telemetry.copyWith(
        rearBoardLinked: on,
        capabilities: DeviceCap.lights | (on ? DeviceCap.camp : 0),
      );
    }
    if (!demoMode) {
      api
          .updateModules(boundDeviceId, hasCampModule: hasCampModule)
          .catchError((_) {});
    }
    notifyListeners();
    _toast(
      on
          ? (zh ? '已开启露营控制模块（车顶/侧边帐/车尾收缩）' : 'Camping gear module enabled')
          : (zh ? '已切换为纯射灯极简界面' : 'Switched to lights-only clean UI'),
    );
  }

  void setDemoMode(bool on, {bool? withCamp}) {
    if (withCamp != null) {
      campModuleManual = withCamp;
      prefs.setBool('camp_module_enabled', withCamp);
    }
    if (demoMode == on) {
      if (on && withCamp != null) {
        telemetry = telemetry.copyWith(
          rearBoardLinked: withCamp,
          capabilities: DeviceCap.lights | (withCamp ? DeviceCap.camp : 0),
        );
        campModuleDetected = withCamp;
        notifyListeners();
      }
      return;
    }
    _dialTransfer.cancel();
    _clearHardwareVoice();
    demoMode = on;
    prefs.setBool('demo_mode', on);
    if (on) {
      ble?.disconnect(silent: true);
      _startDemoSimulation();
      _toast(zh ? '已开启模拟演示模式' : 'Demo simulation mode ON');
    } else {
      _stopDemoSimulation();
      _resetInstrument();
      conn = ConnState.disconnected;
      synced = false;
      campModuleDetected = false;
      telemetry = const KnobTelemetry();
      wifiStatus = const WifiStatus();
      _toast(zh ? '已切回真实硬件模式' : 'Switched to real hardware mode');
    }
    notifyListeners();
  }

  void _startDemoSimulation() {
    _demoTimer?.cancel();
    _resetInstrument(demo: true);
    selectedDialId = 0;
    conn = ConnState.connected;
    synced = true;
    deviceVersion = Protocol.fwVersionKnob;
    boards = kAllBoards;
    chMask =
        (1 << chOf(0, LampFn.spot)) |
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
    telemetry = KnobTelemetry(
      batteryPct: 84,
      charging: false,
      vehicleBatteryMv: 12600,
      frontBoardLinked: true,
      rearBoardLinked: campModuleManual,
      capabilities: DeviceCap.lights | (campModuleManual ? DeviceCap.camp : 0),
      rollDeg: 4.5,
      pitchDeg: 7.2,
      activeDialId: 0,
      knobFw: '2.0.1',
      frontFw: '2.0.0',
      rearFw: '2.0.0',
    );
    campModuleDetected = campModuleManual;
    camp = const CampState(parked: true);
    _demoTimer = Timer.periodic(const Duration(milliseconds: 900), (_) {
      _demoTick += 0.35;
      telemetry = telemetry.copyWith(
        rollDeg: double.parse((math.sin(_demoTick) * 6.5).toStringAsFixed(1)),
        pitchDeg: double.parse(
          (3.0 + math.cos(_demoTick * 0.7) * 5.0).toStringAsFixed(1),
        ),
      );
      notifyListeners();
    });
  }

  void _stopDemoSimulation() {
    _demoTimer?.cancel();
    _demoTimer = null;
    _otaTimer?.cancel();
    _otaTimer = null;
    _motorJogTimer?.cancel();
    _motorJogTimer = null;
  }

  // ---- 连接 & 绑定 ----
  ConnState conn = ConnState.disconnected;
  String statusLog = '';
  bool synced = false;
  int? deviceVersion;
  int reportCount = 0;

  bool get isConnected => demoMode || conn == ConnState.connected;
  bool get versionMismatch =>
      !demoMode &&
      deviceVersion != null &&
      deviceVersion! < Protocol.fwVersionMin;

  String? get savedDeviceId => prefs.getString('device_id');
  String get boundDeviceName => demoMode
      ? 'Aurora-Knob-2.0 (Demo)'
      : (ble?.deviceLabel ?? prefs.getString('device_name') ?? s.disconnected);
  String get boundDeviceId => demoMode
      ? 'KNOB-S3-8F2A91'
      : (prefs.getString('hardware_id_${ble?.deviceId ?? savedDeviceId}') ??
            ble?.deviceId ??
            savedDeviceId ??
            'UNBOUND');

  void rememberDevice(String id, String name) {
    prefs.setString('device_id', id);
    prefs.setString('device_name', name);
    if (name.startsWith('Aurora-Camp')) {
      campModuleDetected = true;
    }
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
      if (instrument.busy) _toast(s.levelMessage('disconnected'));
      _resetInstrument();
      if (pendingDialId != null) {
        _dialTransfer.cancel();
        _toast(s.dialDisconnected);
      }
      telemetry = const KnobTelemetry();
      _clearHardwareVoice();
      _localNonce = '';
      cloudSetupStatus = zh ? '请连接设备' : 'Connect your device';
      hardwareVoiceOnline = false;
      _motorJogTimer?.cancel();
      _motorJogTimer = null;
      camp = camp.copyWith(
        activeCh: -1,
        activeDir: CampMotorDir.stop,
        runSeconds: 0,
      );
      synced = false;
      reportCount = 0;
      deviceVersion = null;
      boards = kAllBoards;
      campModuleDetected = false;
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

  // ---- 旋钮遥测 / 露营电机 / 传感器 / Wi-Fi / OTA / AI ----
  KnobTelemetry telemetry = const KnobTelemetry();
  CampState camp = const CampState();
  int strobeSpeed = 1;
  int selectedDialId = 0;
  late final _dialTransfer = DialTransfer(
    onChanged: notifyListeners,
    onFinished: _onDialTransferFinished,
  );
  int? get pendingDialId => _dialTransfer.pendingDialId;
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
  String voiceProcessingText = '';
  String voiceErrorText = '';
  int? _hardwareVoiceTurn;
  String get voiceDisplayText => lastVoiceReply.isNotEmpty
      ? lastVoiceReply
      : voiceErrorText.isNotEmpty
      ? voiceErrorText
      : voiceProcessingText;

  void _clearHardwareVoice() {
    _hardwareVoiceTurn = null;
    voiceProcessingText = '';
    voiceErrorText = '';
    lastVoiceTranscript = '';
    lastVoiceReply = '';
  }

  // Device text is plain UI text, bounded and stripped of control characters.
  static String? _voiceEventText(Object? value) {
    if (value is! String) return null;
    final clean = value
        .replaceAll(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]'), '')
        .trim();
    return String.fromCharCodes(clean.runes.take(512));
  }

  static const _vault = FlutterSecureStorage();
  String cloudSetupStatus = '请连接设备';
  bool hardwareVoiceOnline = false;
  bool _identityBusy = false;
  bool _bindingInFlight = false;
  String _credentialDevice = '', _bleKey = '', _localNonce = '';
  int _credentialExpires = 0;
  DateTime _lastBindAttempt = DateTime.fromMillisecondsSinceEpoch(0);
  Map<String, dynamic>? _bindingChallenge;

  String get _clientId {
    var id = prefs.getString('installation_id');
    if (id == null) {
      final random = math.Random.secure();
      id = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      prefs.setString('installation_id', id);
    }
    return id;
  }

  Future<void> _loadBinding(String did) async {
    _credentialDevice = did;
    api.authToken = null;
    _bleKey = '';
    _credentialExpires = 0;
    try {
      final saved = await _vault.read(key: 'binding_$did');
      if (saved != null && _credentialDevice == did) {
        final data = jsonDecode(saved) as Map<String, dynamic>;
        api.authToken = data['access_token'] as String?;
        _bleKey = data['ble_key'] as String? ?? '';
        _credentialExpires = (data['expires_at'] as num?)?.toInt() ?? 0;
      }
    } catch (_) {
      cloudSetupStatus = s.allowNewPhoneHint;
    }
  }

  Future<void> _identity(Map raw, String did) async {
    if (_identityBusy || _disposed) return;
    _identityBusy = true;
    final peripheral = ble?.deviceId;
    final session = _session;
    try {
      if (_credentialDevice != did) await _loadBinding(did);
      if (!_current(session) || peripheral != ble?.deviceId || !isConnected) {
        return;
      }

      cloudSetupStatus =
          raw['setup_message'] as String? ?? (zh ? '等待配网' : 'Set up Wi-Fi');
      final nonce = raw['ble_nonce'] as String? ?? '';
      if (nonce.isNotEmpty && nonce != _localNonce && _bleKey.length == 64) {
        final key = List.generate(
          32,
          (i) => int.parse(_bleKey.substring(i * 2, i * 2 + 2), radix: 16),
        );
        final proof = Hmac(
          sha256,
          key,
        ).convert(utf8.encode('local|$did|$nonce|$_clientId')).toString();
        await ble?.send(
          Protocol.jsonFrame(0x3d, {'client_id': _clientId, 'proof': proof}),
          reportErrors: true,
        );
        if (!_current(session) || peripheral != ble?.deviceId || !isConnected) {
          return;
        }
        _localNonce = nonce;
      }
      final renew = BindingPolicy.needsVerification(
        hasToken: api.authToken != null,
        expiresAt: _credentialExpires,
        now: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        deviceBound: raw['bound'] == true,
        localAuthorized: raw['local_authorized'] == true,
        pairingOpen: raw['pairing_open'] == true,
      );
      if (raw['activated'] == true &&
          (raw['pairing_open'] == true || raw['local_authorized'] == true) &&
          renew &&
          !_bindingInFlight &&
          _bindingChallenge == null &&
          DateTime.now().difference(_lastBindAttempt).inSeconds >= 10) {
        _lastBindAttempt = DateTime.now();
        final challenge = await api.bindingChallenge(did, _clientId);
        if (!_current(session) || peripheral != ble?.deviceId || !isConnected) {
          return;
        }
        _bindingChallenge = {
          ...challenge,
          'client_id': _clientId,
          'peripheral': peripheral,
        };
        Future<void>.delayed(const Duration(seconds: 12), () {
          if (_bindingChallenge?['challenge_id'] == challenge['challenge_id']) {
            _bindingChallenge = null;
          }
        });
        await ble!.send(
          Protocol.jsonFrame(0x3c, {...challenge, 'client_id': _clientId}),
          reportErrors: true,
        );
      }
      if (api.authToken != null && raw['local_authorized'] == true) {
        if (!renew && !_quotaAttempted && !_bindingInFlight) {
          unawaited(refreshQuota(silent: true));
        }
        cloudSetupStatus = !aiEnabled
            ? (zh ? '已绑定 · 语音已关闭' : 'Bound · Voice disabled')
            : hardwareVoiceOnline
            ? (zh ? '已绑定 · 语音在线' : 'Bound · Voice online')
            : (zh ? '已绑定 · 等待语音连接' : 'Bound · Voice connecting');
      }
    } catch (_) {
      if (!_current(session)) return;
      cloudSetupStatus = zh
          ? '自动验证暂未完成，将自动重试'
          : 'Verification pending; retrying automatically';
    } finally {
      _identityBusy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _completeBinding(Map event) async {
    final session = _session;
    final challenge = _bindingChallenge;
    if (challenge == null ||
        event['challenge_id'] != challenge['challenge_id']) {
      return;
    }
    if (_bindingInFlight) return;
    _bindingInFlight = true;
    _bindingChallenge = null;
    try {
      final result = await api.completeBinding(
        challenge['challenge_id'] as String,
        event['proof'] as String,
      );
      final did = result['device_id'] as String;
      await _vault.write(key: 'binding_$did', value: jsonEncode(result));
      if (!_current(session) ||
          did != boundDeviceId ||
          challenge['peripheral'] != ble?.deviceId) {
        return;
      }
      await _loadBinding(did);
      if (!_current(session)) return;
      final receipt = _receipt = Completer<bool>();
      _receiptId = challenge['challenge_id'] as String;
      await ble!.send(
        Protocol.jsonFrame(0x3c, {...challenge, 'receipt': result['receipt']}),
        reportErrors: true,
      );
      if (!await receipt.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => false,
      )) {
        if (_current(session)) {
          _localNonce = '';
          _toast(zh ? '圆屏未确认绑定，将自动重试' : 'Binding not confirmed. Retrying.');
        }
        return;
      }
      if (!_current(session)) return;
      _localNonce = '';
      final account = await api.bindDevice(
        did,
        boundDeviceName,
        hasCampModule: hasCampModule,
      );
      if (!_current(session) || did != boundDeviceId) return;
      _applyAccount(account);
      _toast(zh ? '设备已自动激活并绑定，可以使用了' : 'Device activated and bound');
    } catch (_) {
      if (!_current(session)) return;
      cloudSetupStatus = zh ? '绑定未完成，将自动重试' : 'Binding pending; retrying';
    } finally {
      _bindingInFlight = false;
      _receipt = null;
      _receiptId = null;
    }
    if (!_disposed) notifyListeners();
  }

  // ---- 设备 Notify 消息分发 ----
  void onDeviceMessage(int op, List<int> payload) {
    if (demoMode || _disposed) return;
    if (conn != ConnState.connected) return;
    if (op == Protocol.opInstrument) {
      final sample = instrument.receive(payload);
      if (sample == null) return;
      telemetry = telemetry.copyWith(
        rollDeg: sample.roll,
        pitchDeg: sample.pitch,
        clearAttitude: sample.roll == null,
      );
      notifyListeners();
      return;
    }
    if (op == Protocol.opVoiceEvent) {
      try {
        final event = jsonDecode(utf8.decode(payload));
        if (event is! Map<String, dynamic>) return;
        final text = _voiceEventText(event['text']);
        final kind = event['event'];
        if (kind == 'light_ack' || kind == 'wifi_forgot') {
          final ack = _acks[event['req']];
          if (ack == null || ack.kind != kind || ack.result.isCompleted) return;
          if (kind == 'light_ack' && event['ok'] == true) {
            final mask = event['ch_mask'],
                flash = event['flash_mask'],
                dim = event['dim_mask'];
            final duty = event['brightness'],
                enabled = event['party'],
                mode = event['mode'];
            if (mask is! int ||
                flash is! int ||
                dim is! int ||
                enabled is! bool ||
                duty is! int ||
                duty < 0 ||
                duty > 100 ||
                mode is! int ||
                mode < 1 ||
                mode > 4) {
              ack.result.complete(false);
              return;
            }
            chMask = mask & kChMaskAll;
            flashMask = flash & kGroupsAll;
            dimMask = dim & kGroupsAll;
            brightness = duty;
            party = enabled;
            defaultLightMode = mode;
            _brightnessPending = null;
            _brightnessLock?.cancel();
          }
          ack.result.complete(event['ok'] == true);
          notifyListeners();
          return;
        }
        if (kind == 'bound' || kind == 'bind_failed') {
          if (_syncV2 &&
              kind == 'bound' &&
              event['challenge_id'] != _receiptId) {
            return;
          }
          _finishReceipt(kind == 'bound');
        }
        if (kind == 'level_busy' && event['req'] is int) {
          instrument.rejectBusy(event['req'] as int);
          return;
        }
        if (kind == 'dial_busy') {
          if (pendingDialId != null) {
            _dialTransfer.cancel();
            _toast(zh ? '请在语音结束后切换表盘' : 'Wait for voice to finish.');
            notifyListeners();
          }
          return;
        }
        if (kind == 'finished' || kind == 'cancelled' ||
            kind == 'listening' || kind == 'relistening') {
          final turn = event['turn'];
          if (turn is! int || turn < (_hardwareVoiceTurn ?? 0)) return;
          if (kind == 'listening' || kind == 'relistening') {
            unawaited(stopSpeech());
            if (kind == 'listening') _clearHardwareVoice();
            voiceErrorText = '';
            _voiceActive = true;
            voiceProcessingText = zh
                ? '正在聆听，说完自动发送'
                : 'Listening. Pause to send.';
            statusLog = voiceProcessingText;
          } else {
            _voiceActive = false;
            if (statusLog == voiceProcessingText) statusLog = '';
            voiceProcessingText = '';
          }
          _hardwareVoiceTurn = turn;
          notifyListeners();
          return;
        }
        if (kind == 'ai_saved' || kind == 'ai_save_failed') {
          if (_syncV2 && event['req'] != _configRequest) return;
          final ack = _configAck;
          if (ack != null && !ack.isCompleted) ack.complete(kind == 'ai_saved');
          return;
        }
        if (kind == 'wifi_error') {
          wifiScanning = false;
          if (wifiStatus.state == WifiConnState.connecting) {
            wifiStatus = const WifiStatus();
          }
          _toast(
            zh && text != null && text.isNotEmpty
                ? text
                : (zh ? '配网未完成，请重试' : 'Check Wi-Fi settings and retry.'),
          );
          notifyListeners();
          return;
        }
        if (kind == 'processing' ||
            kind == 'stt' ||
            kind == 'reply' ||
            kind == 'error') {
          if (text == null) return;
          final turn = event['turn'];
          if (turn != null && (turn is! int || turn < 0)) return;
          if (turn is int) {
            if (_hardwareVoiceTurn != null && turn < _hardwareVoiceTurn!) {
              return;
            }
            if (turn != _hardwareVoiceTurn) {
              _clearHardwareVoice();
              _hardwareVoiceTurn = turn;
            }
          } else if (_hardwareVoiceTurn == null &&
              (kind == 'stt' ||
                  (kind == 'processing' &&
                      (event['stage'] == 'asr' || text == '正在识别')))) {
            // Older firmware: only STT / initial ASR starts a fresh context.
            _clearHardwareVoice();
          }
        }
        if (event['event'] == 'processing') {
          if (text == null) return;
          voiceErrorText = '';
          voiceProcessingText = text.isEmpty ? s.voiceProcessing : text;
          statusLog = voiceProcessingText;
        } else if (event['event'] == 'stt') {
          if (text == null) return;
          lastVoiceTranscript = text;
          lastVoiceReply = '';
          voiceErrorText = '';
          voiceProcessingText = s.voiceProcessing;
          statusLog = voiceProcessingText;
        } else if (event['event'] == 'reply') {
          if (text == null) return;
          voiceProcessingText = '';
          voiceErrorText = '';
          lastVoiceReply = text;
          _voiceRefresh?.cancel();
          if (_hasQuota) {
            _voiceRefresh = Timer(const Duration(milliseconds: 500), () {
              if (canControl && !_configPending) {
                unawaited(refreshQuota(silent: true));
              }
            });
          }
          _toast(text);
        }
        if (event['event'] == 'binding_proof') {
          unawaited(_completeBinding(event));
        }
        if (kind == 'local_ready' || kind == 'bound') _accessGranted = true;
        if (event['event'] == 'pairing_required') {
          _accessGranted = false;
          _requiresNewPhone = true;
          _toast(s.allowNewPhoneHint);
        } else if (event['event'] == 'error') {
          if (text == null) return;
          voiceProcessingText = '';
          _voiceActive = false;
          voiceErrorText = text.isEmpty ? s.voiceDeviceError : text;
          _toast(voiceErrorText);
        }
        notifyListeners();
      } catch (_) {}
      return;
    }
    if (op == Protocol.opTelemetry) {
      try {
        final raw = jsonDecode(utf8.decode(payload));
        if (raw is Map && raw['auth_version'] == 1) {
          _syncV2 = raw['sync'] == 2;
          _pairingOpen = raw['pairing_open'] == true;
          _accessGranted =
              raw['local_authorized'] == true || (!_syncV2 && _pairingOpen);
          final phase = raw['voice_phase'], turn = raw['turn'];
          if (phase is int &&
              turn is int &&
              turn >= (_hardwareVoiceTurn ?? 0)) {
            _voiceActive = phase >= 2 && phase <= 4;
            if (!_voiceActive && _hardwareVoiceTurn != null) {
              voiceProcessingText = '';
            }
          }
          if (_accessGranted) {
            _requiresNewPhone = false;
          } else if (_credentialDevice == raw['did'] &&
              _bleKey.isEmpty &&
              !_identityBusy) {
            _requiresNewPhone = true;
          }
        }
        if (raw is Map && raw['ai_enabled'] is bool && !_configPending) {
          aiEnabled = raw['ai_enabled'] as bool;
          if (_cloudEnabled != null && _cloudEnabled != aiEnabled) {
            aiConfigDiverged = true;
          }
        }
        final did = raw is Map ? raw['did'] : null;
        if (did is String &&
            RegExp(r'^(?:[0-9a-f]{2}:){5}[0-9a-f]{2}$').hasMatch(did)) {
          final key = 'hardware_id_${ble?.deviceId ?? savedDeviceId}';
          if (prefs.getString(key) != did) {
            prefs.setString(key, did);
          }
          if (raw['auth_version'] == 1) unawaited(_identity(raw as Map, did));
        }
      } catch (_) {}
    }
    switch (op) {
      case Protocol.opStatus:
        final st = DeviceStatus.parse(payload);
        if (st == null) return;
        deviceVersion = st.version;
        if (versionMismatch) {
          notifyListeners();
          return;
        }
        if (synced &&
            (chMask != (st.chMask & kChMaskAll) ||
                flashMask != st.flashMask ||
                dimMask != st.dimMask ||
                party != st.party ||
                brightness != st.brightness)) {
          _lightRevision++;
        }
        chMask = st.chMask & kChMaskAll;
        flashMask = st.flashMask & kGroupsAll;
        dimMask = st.dimMask & kGroupsAll;
        party = st.party;
        if (st.brightness == _brightnessPending) {
          _brightnessPending = null;
          _brightnessLock?.cancel();
        }
        if (_brightnessPending == null) brightness = st.brightness;
        boards = st.boards;
        synced = true;
        reportCount++;
        notifyListeners();

      case Protocol.opTelemetry:
        final t = TelemetryPacket.parse(payload);
        if (t == null) return;
        testBoard = t.testBoard ?? testBoard;
        if (t.instrument) instrument.supported = true;
        hardwareVoiceOnline = t.voiceOnline ?? hardwareVoiceOnline;
        if (t.mode != null && t.mode! >= 1 && t.mode! <= 4) {
          if (defaultLightMode != t.mode!) _lightRevision++;
          defaultLightMode = t.mode!;
        }
        if (t.dialId != null && (!_browsing || selectedDialId == t.dialId)) {
          selectedDialId = t.dialId!;
          _browsing = false;
        }
        telemetry = telemetry.copyWith(
          clearAttitude: t.clearAttitude,
          clearBattery: t.clearBattery,
          batteryPct: t.batteryPct,
          charging: t.charging,
          vehicleBatteryMv: t.vehicleMv,
          frontBoardLinked: t.frontLinked,
          rearBoardLinked: t.rearLinked,
          capabilities: t.caps,
          rollDeg: t.roll,
          pitchDeg: t.pitch,
          activeDialId: t.dialId,
          knobFw: t.knobFw,
          frontFw: t.frontFw,
          rearFw: t.rearFw,
        );
        if (telemetry.hasCampCapability) {
          campModuleDetected = true;
        }
        if (t.parked != null) {
          camp = camp.copyWith(parked: t.parked);
        }
        // Only a matching rendered dial completes a pending transfer.
        if (t.dialId != null && conn == ConnState.connected) {
          _dialTransfer.acknowledge(t.dialId!);
        }
        notifyListeners();

      case Protocol.opMotorStatus:
        final ms = MotorStatusPacket.parse(payload);
        if (ms == null) return;
        campModuleDetected = true;
        camp = camp.copyWith(
          parked: ms.parked,
          activeCh: ms.activeCh,
          activeDir: ms.activeDir,
          limitMask: ms.limitMask,
          currentMa: ms.currentMa,
          runSeconds: ms.runSeconds,
        );
        notifyListeners();

      case Protocol.opWifiScanResp:
        try {
          final list = jsonDecode(utf8.decode(payload)) as List<dynamic>;
          wifiScanResults =
              list
                  .whereType<Map<String, dynamic>>()
                  .map(
                    (m) => WifiNetwork(
                      ssid: (m['s'] as String?) ?? '',
                      rssi: (m['r'] as num?)?.toInt() ?? -80,
                      secured: ((m['e'] as num?)?.toInt() ?? 1) != 0,
                    ),
                  )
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
  List<int> get partyOrder => [
    for (final g in kPartyOrder)
      if (isGroupPresent(g)) g,
  ];

  int? groupAct(int groupId) => groupActOf(chMask, flashMask, dimMask, groupId);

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
      kGroups.any(
        (g) =>
            isGroupPresent(g.id) &&
            isGroupFnOn(g.id, LampFn.spot) &&
            !isGroupFlashing(g.id) &&
            !isGroupDim(g.id),
      );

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
    if (present.any(
      (g) => isGroupFnOn(g.id, LampFn.spot) || isGroupFnOn(g.id, LampFn.drl),
    )) {
      return AppColors.lightWhite;
    }
    if (present.any((g) => isGroupFnOn(g.id, LampFn.ambient))) {
      return AppColors.lightYellow;
    }
    return AppColors.lightWhite;
  }

  // ---- 灯光操作 ----
  void setLightMode(int act) {
    if (!instrument.supported || act < 1 || act > 4) return;
    var groups = 0;
    for (final g in kGroups) {
      if (isGroupLit(g.id)) groups |= 1 << g.id;
    }
    applyGroups(groups, act);
  }

  void applyGroups(int groups, int act) {
    if (!_requireControl()) return;
    if (act >= 1 && act <= 4) defaultLightMode = act;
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
    _writeLight(Protocol.groupSet(groups, act));
  }

  void applySection(Section sec, int act) => applyGroups(sec.groups, act);

  void _writeLight(Uint8List frame) {
    if (demoMode) return;
    final session = _session;
    _lightRevision++;
    unawaited(
      ble!.send(frame, reportErrors: true).catchError((_) {
        if (!_current(session)) return;
        _brightnessPending = null;
        _brightnessLock?.cancel();
        _toast(
          zh ? '控灯发送失败，正在读取圆屏状态' : 'Write failed. Refreshing from device.',
        );
        ble?.send(Protocol.query());
        notifyListeners();
      }),
    );
  }

  void toggleParty() {
    if (!_requireControl()) return;
    party = !party;
    notifyListeners();
    _writeLight(Protocol.party(party));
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
    if (!_requireControl()) return;
    final on = !isChOn(ch);
    _setMask(on ? (chMask | (1 << ch)) : (chMask & ~(1 << ch)));
    flashMask &= ~(1 << (ch ~/ 4));
    dimMask &= ~(1 << (ch ~/ 4));
    notifyListeners();
    _writeLight(Protocol.channel(ch, on));
  }

  void setChMask(int mask) {
    if (!_requireControl()) return;
    _setMask(mask);
    flashMask = dimMask = 0;
    notifyListeners();
    _writeLight(Protocol.chMask(chMask));
  }

  void allOn() => setChMask(kChMaskAll);
  void allOff() => setChMask(0);

  void toggleGroup(LampGroup g) {
    if (isGroupLit(g.id) && !party) {
      applyGroups(1 << g.id, GroupAct.off);
      return;
    }
    if (instrument.supported) {
      applyGroups(1 << g.id, defaultLightMode);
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

  int? _brightnessPending;
  Timer? _brightnessLock;
  DateTime _lastBrightSend = DateTime.fromMillisecondsSinceEpoch(0);
  void setBrightness(int duty, {bool commit = false}) {
    if (!_requireControl()) return;
    final v = duty.clamp(0, 100);
    if (!demoMode && isConnected) {
      _brightnessPending = v;
      _brightnessLock?.cancel();
      _brightnessLock = Timer(const Duration(seconds: 2), () {
        _brightnessPending = null;
        ble?.send(Protocol.query());
      });
    }
    if (v != brightness) {
      brightness = v;
      notifyListeners();
    }
    final now = DateTime.now();
    if (!demoMode &&
        (commit || now.difference(_lastBrightSend).inMilliseconds >= 120)) {
      _lastBrightSend = now;
      _writeLight(Protocol.brightness(brightness));
    }
  }

  void commitBrightness() => setBrightness(brightness, commit: true);

  void togglePower() {
    if (allDark) {
      final sec = isSectionPresent(kSectionMain) ? kSectionMain : kSectionAux;
      applySection(sec, instrument.supported ? defaultLightMode : GroupAct.drl);
    } else {
      applyGroups(kGroupsAll, GroupAct.off);
    }
  }

  void setStrobeSpeed(int speed) {
    if (!vehicleOptions || speed < 0 || speed > 2 || !_requireControl()) return;
    strobeSpeed = speed;
    notifyListeners();
    if (!demoMode) ble?.send(Protocol.strobeSpeed(speed));
  }

  void calibrateImu() {
    if (!_requireControl()) return;
    if (demoMode) {
      telemetry = telemetry.copyWith(rollDeg: 0.0, pitchDeg: 0.0);
      instrument.result = 'demo';
      notifyListeners();
      return;
    }
    if (!isConnected || ble?.notifyReady != true || !instrument.supported) {
      _toast(s.dialConnectFirst);
      return;
    }
    instrument.level();
  }

  // ---- 表盘切换 ----
  void previewDial(int id) {
    if (!kDialThemes.any((d) => d.id == id)) return;
    _browsing = id != telemetry.activeDialId;
    selectedDialId = id;
    notifyListeners();
  }

  void pushDialToKnob(int id) {
    if (_disposed || !kDialThemes.any((d) => d.id == id)) return;
    if (pendingDialId != null) return;
    if (_voiceActive) {
      _toast(zh ? '请在语音结束后切换表盘' : 'Wait for voice to finish.');
      return;
    }
    if (!demoMode &&
        (!isConnected ||
            ble?.isConnected != true ||
            ble?.notifyReady != true)) {
      _toast(s.dialConnectFirst);
      return;
    }
    if (!_requireControl()) return;
    selectedDialId = id;
    _browsing = !demoMode;
    if (demoMode) {
      telemetry = telemetry.copyWith(activeDialId: id);
      _toast(zh ? '已切换演示表盘' : 'Demo dial changed');
      notifyListeners();
      return;
    }
    _toast(s.dialWaiting);
    _dialTransfer.start(
      id,
      () => ble!.send(Protocol.setDial(id), reportErrors: true),
    );
  }

  void _onDialTransferFinished(int id, DialTransferResult result) {
    final d = kDialThemes.firstWhere((e) => e.id == id);
    _toast(switch (result) {
      DialTransferResult.confirmed =>
        zh ? '旋钮已显示表盘：${d.nameZh}' : 'Knob is displaying: ${d.nameEn}',
      DialTransferResult.timedOut => s.dialTimedOut,
      DialTransferResult.sendFailed => s.dialSendFailed,
    });
  }

  // ---- Wi-Fi 配网 ----
  void _rememberHotspot(String ssid) {
    if (savedHotspots.isNotEmpty && savedHotspots.first == ssid) return;
    final next = [
      ssid,
      ...savedHotspots.where((e) => e != ssid),
    ].take(3).toList();
    savedHotspots = next;
    prefs.setStringList('saved_hotspots', next);
  }

  void removeSavedHotspot(String ssid) {
    savedHotspots = savedHotspots.where((e) => e != ssid).toList();
    prefs.setStringList('saved_hotspots', savedHotspots);
    notifyListeners();
  }

  Future<void> forgetDeviceWifi(String ssid) async {
    if (!canForgetWifi || ssid.isEmpty || wifiStatus.ssid != ssid) return;
    final session = _session;
    final ok = await _sendConfirmed(Protocol.opForgetWifi, {
      'ssid': ssid,
    }, 'wifi_forgot');
    if (!_current(session)) return;
    if (ok) {
      if (wifiStatus.ssid == ssid) wifiStatus = const WifiStatus();
      removeSavedHotspot(ssid);
    }
    _toast(
      ok
          ? (zh ? '圆屏已忘记此网络' : 'Network forgotten on device.')
          : (zh ? '未收到忘记网络确认，请检查圆屏' : 'Device did not confirm. Check Wi-Fi.'),
    );
    ble?.send(Protocol.query());
    notifyListeners();
  }

  Future<void> triggerWifiScan() async {
    if (wifiScanning || !_checkWifiAccess()) return;
    final scan = ++_scan;
    wifiScanning = true;
    notifyListeners();
    if (demoMode) {
      await Future<void>.delayed(const Duration(milliseconds: 900));
      if (_disposed || scan != _scan) return;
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
    try {
      await ble!.send(Protocol.wifiScan(), reportErrors: true);
    } catch (_) {
      if (_disposed || scan != _scan) return;
      wifiScanning = false;
      _toast(zh ? '热点扫描请求发送失败' : 'Could not start scan');
      notifyListeners();
      return;
    }
    Future<void>.delayed(const Duration(seconds: 8), () {
      if (!_disposed && scan == _scan && wifiScanning) {
        _toast(zh ? '扫描超时，请重试' : 'Scan timed out. Try again.');
        wifiScanning = false;
        notifyListeners();
      }
    });
  }

  Future<void> connectWifi(String ssid, String password) async {
    if (!_checkWifiAccess()) return;
    final session = _session;
    if (ssid.trim().isEmpty ||
        utf8.encode(ssid).length > 32 ||
        utf8.encode(password).length > 63 ||
        ssid.contains('\x00') ||
        password.contains('\x00')) {
      _toast(
        zh
            ? '热点名称需 1–32 字节，密码最多 63 字节'
            : 'Use 1–32 bytes for the SSID and up to 63 for the password.',
      );
      return;
    }
    wifiStatus = WifiStatus(state: WifiConnState.connecting, ssid: ssid);
    notifyListeners();
    if (demoMode) {
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      if (!_current(session)) return;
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
    try {
      await ble!.send(Protocol.wifiConnect(ssid, password), reportErrors: true);
    } catch (_) {
      if (!_current(session)) return;
      wifiStatus = const WifiStatus();
      _toast(
        zh ? '配网发送失败，请重新连接设备' : 'Could not send Wi-Fi settings. Reconnect.',
      );
      notifyListeners();
      return;
    }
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

  // ---- 车尾露营电机盒配对 & 安全点动控制 ----
  Future<void> pairRearBoard() async {
    if (demoMode) {
      telemetry = telemetry.copyWith(rearBoardLinked: false);
      notifyListeners();
      _toast(zh ? '正在搜索并配对车尾电机控制盒…' : 'Pairing rear camp motor box…');
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      campModuleDetected = true;
      campModuleManual = true;
      prefs.setBool('camp_module_enabled', true);
      telemetry = telemetry.copyWith(
        rearBoardLinked: true,
        capabilities: DeviceCap.lights | DeviceCap.camp,
      );
      notifyListeners();
      _toast(
        zh ? '车尾电机盒配对成功，已解锁露营控制页' : 'Rear motor box paired — Camp tab unlocked',
      );
      return;
    }
    await ble?.send(Protocol.pairRearBoard());
    _toast(zh ? '已通知旋钮搜索车尾电机盒' : 'Rear box pairing command sent');
  }

  void toggleDemoParked() {
    if (!demoMode) return;
    final next = !camp.parked;
    if (!next && camp.isMoving) {
      emergencyStopMotors();
    }
    camp = camp.copyWith(parked: next);
    notifyListeners();
    _toast(
      next
          ? (zh ? '已切换：驻车状态（允许操作）' : 'Simulated: Parked (Unlocked)')
          : (zh ? '已切换：行车状态（互锁禁用）' : 'Simulated: Driving (Locked)'),
    );
  }

  /// 按住点动启动：立即发送 0x40，并每 350ms 续发心跳，超过 35s 自动安全保护断电。
  void startMotorJog(int ch, int dir) {
    if (dir == CampMotorDir.stop) {
      stopMotorJog(ch);
      return;
    }
    if (!camp.parked) {
      _toast(s.campDrivingLocked);
      return;
    }
    if (!isConnected) {
      _toast(zh ? '请先蓝牙连接旋钮或开启演示模式' : 'Connect knob or enable Demo mode first');
      return;
    }
    _motorJogTimer?.cancel();
    camp = camp.copyWith(
      activeCh: ch,
      activeDir: dir,
      currentMa: demoMode ? 9800 : camp.currentMa,
      runSeconds: 0,
    );
    notifyListeners();

    if (!demoMode) {
      ble?.send(Protocol.motorJog(ch, dir));
    }

    var ticks = 0;
    _motorJogTimer = Timer.periodic(const Duration(milliseconds: 350), (t) {
      ticks++;
      final sec = (ticks * 350) ~/ 1000;
      if (sec >= CampState.maxSafeSeconds) {
        stopMotorJog(ch);
        _toast(
          zh ? '已达 35 秒单次安全上限，电机自动断电保护' : '35s safety limit reached — stopped',
        );
        return;
      }
      if (!demoMode) {
        ble?.send(Protocol.motorJog(ch, dir));
      } else {
        camp = camp.copyWith(
          runSeconds: sec,
          currentMa: 9200 + (ticks % 4) * 350,
        );
        notifyListeners();
      }
    });
  }

  void stopMotorJog([int? ch]) {
    final target = ch ?? (camp.activeCh >= 0 ? camp.activeCh : 0);
    _motorJogTimer?.cancel();
    _motorJogTimer = null;
    if (camp.isMoving || ch != null) {
      camp = camp.copyWith(
        activeCh: -1,
        activeDir: CampMotorDir.stop,
        currentMa: 0,
        runSeconds: 0,
      );
      notifyListeners();
      if (!demoMode) {
        ble?.send(Protocol.motorJog(target, CampMotorDir.stop));
      }
    }
  }

  void emergencyStopMotors() {
    _motorJogTimer?.cancel();
    _motorJogTimer = null;
    camp = camp.copyWith(
      activeCh: -1,
      activeDir: CampMotorDir.stop,
      currentMa: 0,
      runSeconds: 0,
    );
    notifyListeners();
    if (!demoMode) {
      ble?.send(Protocol.motorStopAll());
      Future<void>.delayed(const Duration(milliseconds: 60), () {
        ble?.send(Protocol.motorStopAll());
      });
    }
    _toast(zh ? '已触发紧急全停！所有电机立即断电' : 'EMERGENCY STOP sent to all motors');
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
        phase: latest == telemetry.knobFw
            ? OtaPhase.upToDate
            : OtaPhase.available,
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
          _toast(
            zh
                ? '固件升级完成，旋钮已重启至 v${ota.latestVersion}'
                : 'OTA done: v${ota.latestVersion}',
          );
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
  void _applyAccount(AiQuota account) {
    _quotaAttempted = _hasQuota = true;
    if (_configPending || aiConfigDiverged) {
      aiQuota = account.copyWith(longTermMemory: aiQuota.longTermMemory);
      return;
    }
    aiQuota = account;
    _cloudEnabled = account.aiEnabled;
    if (_cloudEnabled != null && _cloudEnabled != aiEnabled) {
      aiConfigDiverged = true;
    }
    _savedMemory = account.longTermMemory;
    if (kAiRoles.any((role) => role.id == account.roleId)) {
      aiRoleId = _savedRole = account.roleId!;
    }
    if (kVoiceTones.any((tone) => tone.id == account.toneId)) {
      aiToneId = _savedTone = account.toneId!;
    }
  }

  Future<void> refreshQuota({bool silent = false}) async {
    if (demoMode || loadingQuota || _disposed) return;
    final id = boundDeviceId;
    if (api.authToken == null || _credentialDevice != id) {
      if (!silent) _toast(zh ? '请先完成设备绑定' : 'Bind your device first.');
      return;
    }
    final session = _session;
    final revision = _configRevision;
    _quotaAttempted = loadingQuota = true;
    notifyListeners();
    try {
      final account = await api.fetchQuota(id);
      if (_current(session) &&
          boundDeviceId == id &&
          revision == _configRevision) {
        _applyAccount(account);
      }
    } catch (_) {
      if (!silent && _current(session)) {
        _toast(zh ? '暂时无法同步套餐，请稍后刷新' : 'Unable to refresh plan. Try again.');
      }
    } finally {
      if (_current(session)) {
        loadingQuota = false;
        notifyListeners();
      }
    }
  }

  void updateAiSettings({
    bool? enabled,
    String? roleId,
    String? toneId,
    bool? longTermMemory,
  }) {
    if (!demoMode && (!_requireControl() || !_hasQuota)) {
      if (canControl) {
        _toast(zh ? '请等待设备配置同步，稍后再修改' : 'Wait for device settings to sync.');
        if (!loadingQuota) unawaited(refreshQuota());
      }
      return;
    }
    if (enabled != null) {
      aiEnabled = enabled;
    }
    if (roleId != null) {
      aiRoleId = roleId;
    }
    if (toneId != null) {
      unawaited(stopSpeech());
      aiToneId = toneId;
    }
    if (longTermMemory != null) {
      aiQuota = aiQuota.copyWith(longTermMemory: longTermMemory);
    }
    if (!demoMode) {
      final revision = ++_configRevision;
      _configPending = true;
      _configTimer?.cancel();
      _configTimer = Timer(const Duration(milliseconds: 320), () {
        _configWrites = _configWrites.then((_) => _syncSettings(revision));
      });
    }
    notifyListeners();
  }

  Future<void> _syncSettings(int revision) async {
    if (revision != _configRevision) return;
    final id = boundDeviceId;
    final session = _session;
    final enabled = aiEnabled;
    final role = aiRoleId;
    final tone = aiToneId;
    final memory = aiQuota.longTermMemory;
    final ack = _configAck = Completer<bool>();
    _configRequest = ++_nextReq;
    bool applied = false;
    bool syncedCloud = false;
    try {
      if (!canControl || api.authToken == null || _credentialDevice != id) {
        return;
      }
      await ble!.send(
        Protocol.setAiConfig(
          enabled: enabled,
          roleId: role,
          toneId: tone,
          longTermMemory: memory,
          request: _configRequest,
        ),
        reportErrors: true,
      );
      applied = await ack.future.timeout(
        const Duration(seconds: 3),
        onTimeout: () => false,
      );
      if (!applied ||
          revision != _configRevision ||
          boundDeviceId != id ||
          !canControl) {
        return;
      }
      await api.updateAiConfig(
        deviceId: id,
        enabled: enabled,
        roleId: role,
        toneId: tone,
        longTermMemory: memory,
      );
      if (_current(session)) {
        _cloudEnabled = enabled;
        aiConfigDiverged = false;
        _savedMemory = memory;
        _savedRole = role;
        _savedTone = tone;
      }
      syncedCloud = true;
    } catch (_) {
      // Report the last confirmed step below.
    } finally {
      if (_configAck == ack) _configAck = null;
      if (revision == _configRevision) {
        _configPending = false;
        if (syncedCloud) {
          _toast(s.aiSyncDone);
        } else {
          aiConfigDiverged = true;
          if (!applied) {
            aiRoleId = _savedRole;
            aiToneId = _savedTone;
            aiQuota = aiQuota.copyWith(longTermMemory: _savedMemory);
          }
          _toast(
            applied
                ? (zh
                      ? '圆屏已保存，云端同步失败，请重试'
                      : 'Saved on device. Retry cloud sync.')
                : (zh ? '圆屏未确认保存，请重试' : 'Device did not confirm. Try again.'),
          );
          if (!applied) unawaited(refreshQuota(silent: true));
        }
        notifyListeners();
      }
    }
  }

  Future<void> toggleTonePreview(String toneId) async {
    if (playingToneId == toneId) {
      await stopSpeech();
      return;
    }
    await _speak(toneId: toneId, preview: true);
  }

  void setAutoSpeak(bool enabled) {
    autoSpeak = enabled;
    prefs.setBool('auto_speak', enabled);
    if (!enabled) unawaited(stopSpeech());
    notifyListeners();
  }

  Future<void> stopSpeech() async {
    _speechGeneration++;
    playingToneId = null;
    speakingReply = false;
    speechLoading = false;
    if (!_disposed) notifyListeners();
    await _audioPlayer.stop();
  }

  Future<void> replayVoiceReply() async {
    if (speakingReply) {
      await stopSpeech();
    } else if (lastVoiceReply.isNotEmpty) {
      await _speak(toneId: aiToneId, text: lastVoiceReply);
    }
  }

  Future<void> _speak({
    required String toneId,
    String? text,
    bool preview = false,
  }) async {
    final generation = ++_speechGeneration;
    playingToneId = preview ? toneId : null;
    speakingReply = !preview;
    speechLoading = true;
    notifyListeners();
    try {
      await _audioPlayer.stop();
      if (_disposed || generation != _speechGeneration) return;
      final url = await api.synthesizeSpeech(
        deviceId: boundDeviceId,
        toneId: toneId,
        language: zh ? 'zh' : 'en',
        text: preview
            ? kVoiceTones.firstWhere((tone) => tone.id == toneId).sample(zh)
            : text,
      );
      if (_disposed || generation != _speechGeneration) return;
      await _audioPlayer.play(UrlSource(url));
      if (_disposed || generation != _speechGeneration) return;
      speechLoading = false;
      notifyListeners();
    } catch (_) {
      if (_disposed || generation != _speechGeneration) return;
      playingToneId = null;
      speakingReply = false;
      speechLoading = false;
      notifyListeners();
      _toast(
        zh
            ? '语音播放失败，请检查服务器语音接口和手机网络'
            : 'Speech playback failed. Check server and network.',
      );
    }
  }

  /// 模拟一条自然语言语音控灯并联动真实灯光状态 + 额度扣减。
  void runShortcut(String phrase, VoidCallback lightAction, String reply) {
    if (!aiEnabled) {
      _toast(zh ? '请先开启 AI 语音' : 'Enable AI voice first.');
      return;
    }
    if (!demoMode) {
      unawaited(sendVoiceText(phrase.replaceAll(RegExp('[“”]'), '')));
      return;
    }
    lastVoiceTranscript = phrase;
    voiceProcessingText = '';
    voiceErrorText = '';
    lastVoiceReply = reply;
    lightAction();
    aiQuota = aiQuota.copyWith(
      todayUsed: (aiQuota.todayUsed + 1).clamp(0, aiQuota.todayLimit),
      monthUsed: (aiQuota.monthUsed + 1).clamp(0, aiQuota.monthLimit),
    );
    notifyListeners();
    _toast(reply);
  }

  /// 发送文字对话给 FastAPI 后台（含多轮记忆与工具调用），并自动执行返回的控灯/页面动作。
  Future<void> sendVoiceText(String rawText) async {
    final session = _session;
    final text = rawText.trim();
    if (text.isEmpty || voiceBusy || !_requireControl()) return;
    if (!aiEnabled || _configPending || aiConfigDiverged || _voiceActive) {
      _toast(
        !aiEnabled
            ? (zh ? '请先开启 AI 语音' : 'Enable AI voice first.')
            : _voiceActive
            ? (zh ? '请等待圆屏语音结束' : 'Wait for device voice to finish.')
            : (zh ? '请先完成语音设置同步' : 'Sync voice settings first.'),
      );
      return;
    }
    final lightsAtStart = _lightRevision;
    final configAtStart = _configRevision;
    final turnAtStart = _hardwareVoiceTurn;
    unawaited(stopSpeech());
    voiceProcessingText = '';
    voiceErrorText = '';
    lastVoiceReply = '';
    lastVoiceTranscript = '“$text”';
    voiceBusy = true;
    notifyListeners();

    if (demoMode) {
      await Future<void>.delayed(const Duration(milliseconds: 450));
      if (!_current(session)) return;
      voiceBusy = false;
      final lower = text.toLowerCase();
      if (lower.contains('帐篷') ||
          lower.contains('车尾') ||
          lower.contains('tent')) {
        if (hasCampModule) {
          onNavigateTab?.call(1);
          lastVoiceReply = zh
              ? '已为您切换到露营控制页，请确认周围无障碍物后长按点动操作。'
              : 'Opened Camp control tab. Check clearance and hold to operate.';
        } else {
          lastVoiceReply = zh ? '当前为纯射灯模式，未检测到车尾电机盒，可在设备页开启露营扩展。' : 'Lights-only mode active. Enable rear camp box in Device tab first.';
        }
      } else if (lower.contains('氛围') ||
          lower.contains('营地') ||
          lower.contains('amber')) {
        applyGroups(kGroupsAll, GroupAct.ambient);
        lastVoiceReply = zh
            ? '好的，已切换全车暖黄氛围灯。'
            : 'Switched all groups to amber ambient.';
      } else if (lower.contains('娱乐') || lower.contains('party')) {
        if (!party) toggleParty();
        lastVoiceReply = zh ? '已开启娱乐模式，8 组射灯轮流爆闪。' : 'Party mode started!';
      } else if (lower.contains('全关') ||
          lower.contains('关灯') ||
          lower.contains('off')) {
        allOff();
        lastVoiceReply = zh ? '已关闭全部外置射灯。' : 'All lights turned off.';
      } else {
        applySection(kSectionMain, GroupAct.white);
        lastVoiceReply = zh
            ? '收到（演示模式），已为您点亮主灯白光，当前电瓶 ${telemetry.vehicleVolts?.toStringAsFixed(1) ?? '--'}V。'
            : 'Demo reply: main spotlights on. Battery ${telemetry.vehicleVolts?.toStringAsFixed(1) ?? '--'}V.';
      }
      aiQuota = aiQuota.copyWith(
        todayUsed: (aiQuota.todayUsed + 1).clamp(0, aiQuota.todayLimit),
        monthUsed: (aiQuota.monthUsed + 1).clamp(0, aiQuota.monthLimit),
      );
      notifyListeners();
      _toast(lastVoiceReply);
      return;
    }

    try {
      final res = await api.sendVoiceChat(
        deviceId: boundDeviceId,
        text: text,
        context: {
          'battery_v': telemetry.vehicleVolts,
          'battery_pct': telemetry.batteryPct,
          'test_board': testBoard,
          if (synced) ...{
            'ch_mask': chMask,
            'mode': defaultLightMode,
            'flash_mask': flashMask,
            'dim_mask': dimMask,
            'party': party,
          },
          'roll': telemetry.rollDeg,
          'pitch': telemetry.pitchDeg,
          'brightness': brightness,
          'has_camp_module': hasCampModule,
          if (hasCampModule) 'parked': camp.parked,
          'lang': zh ? 'zh' : 'en',
        },
      );
      if (!_current(session) || !canControl) return;
      if (turnAtStart != _hardwareVoiceTurn ||
          !aiEnabled ||
          configAtStart != _configRevision) {
        return;
      }
      final actions = res['actions'];
      aiQuota = aiQuota.copyWith(
        todayUsed: (res['today_used'] as num?)?.toInt(),
        todayLimit: (res['today_limit'] as num?)?.toInt(),
        monthUsed: (res['month_used'] as num?)?.toInt(),
        monthLimit: (res['month_limit'] as num?)?.toInt(),
        memorySummaryZh: (res['memory_zh'] as String?),
        memorySummaryEn: (res['memory_en'] as String?),
      );
      if (actions is List && actions.isNotEmpty) {
        final lights = actions
            .where((a) => a is Map && a['type'] != 'open_camp_tab')
            .toList();
        if (lights.isNotEmpty && _syncV2) {
          final ok =
              lightsAtStart == _lightRevision &&
              await _sendConfirmed(Protocol.opApplyActions, {
                'actions': lights,
              }, 'light_ack');
          if (!_current(session) ||
              turnAtStart != _hardwareVoiceTurn ||
              configAtStart != _configRevision) {
            return;
          }
          if (!ok) {
            voiceErrorText = zh
                ? '未确认执行，已重新查询圆屏状态'
                : 'Unconfirmed. Refreshing device state.';
            _toast(voiceErrorText);
            ble?.send(Protocol.query());
            return;
          }
        }
        for (final item in actions) {
          if (item is Map<String, dynamic> &&
              (!_syncV2 || item['type'] == 'open_camp_tab')) {
            _executeServerAction(item);
          }
        }
      }
      lastVoiceReply = (res['reply'] as String?) ?? '';
      if (lastVoiceReply.isNotEmpty) _toast(lastVoiceReply);
      if (autoSpeak && lastVoiceReply.isNotEmpty) {
        unawaited(_speak(toneId: aiToneId, text: lastVoiceReply));
      }
    } catch (e) {
      if (!_current(session)) return;
      lastVoiceReply = zh
          ? '请检查网络及设备绑定状态'
          : 'Check your network and device binding.';
      _toast(zh ? '云端 AI 请求失败，请检查网络' : 'Cloud AI request failed');
    } finally {
      if (_current(session)) {
        voiceBusy = false;
        notifyListeners();
      }
    }
  }

  void _executeServerAction(Map<String, dynamic> act) {
    switch (act['type']) {
      case 'group_set':
        final groups = (act['groups'] as num?)?.toInt() ?? kGroupsAll;
        final mode = (act['act'] as num?)?.toInt() ?? GroupAct.white;
        applyGroups(groups, mode);
      case 'brightness':
        final duty = (act['duty'] as num?)?.toInt() ?? 80;
        setBrightness(duty, commit: true);
      case 'party':
        final on = (act['on'] as bool?) ?? true;
        if (party != on) toggleParty();
      case 'all_off':
        allOff();
      case 'open_camp_tab':
        if (hasCampModule) onNavigateTab?.call(1);
    }
  }

  Future<void> clearAiMemory() async {
    if (demoMode) {
      aiQuota = aiQuota.copyWith(
        memorySummaryZh: '已清空历史记忆，将重新学习您的用车习惯。',
        memorySummaryEn: 'Memory cleared — ready to learn new preferences.',
      );
      notifyListeners();
      _toast(zh ? '长期记忆已清空' : 'Long-term memory cleared');
      return;
    }
    try {
      final session = _session;
      await api.clearMemory(boundDeviceId);
      if (!_current(session)) return;
      aiQuota = aiQuota.copyWith(memorySummaryZh: '', memorySummaryEn: '');
      notifyListeners();
      _toast(zh ? '云端长期记忆已清空' : 'Cloud memory cleared');
    } catch (_) {
      _toast(zh ? '清空记忆失败，请检查后台连接' : 'Failed to clear memory');
    }
  }

  Future<bool> redeemActivationCode(String code) async {
    final trimmed = code.trim().toUpperCase();
    if (trimmed.length < 6) return false;
    final session = _session;
    if (demoMode) {
      aiQuota = aiQuota.copyWith(
        planNameZh: '尊享年卡 · 已续期',
        planNameEn: 'Annual Plan · Renewed',
        expireDate: '2028-12-08',
        monthLimit: aiQuota.monthLimit + 1000,
      );
      notifyListeners();
      _toast(
        zh
            ? '激活码兑换成功，有效期延至 2028-12-08'
            : 'Code redeemed! Extended to 2028-12-08',
      );
      return true;
    }
    try {
      await api.redeemCode(boundDeviceId, trimmed);
      if (!_current(session)) return true;
      await refreshQuota();
      if (!_current(session)) return true;
      _toast(zh ? '激活码兑换成功' : 'Code redeemed');
      return true;
    } catch (_) {
      if (!_current(session)) return false;
      _toast(zh ? '兑换失败，请检查激活码或后台连接' : 'Redeem failed');
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelSession();
    instrument.reset();
    _brightnessLock?.cancel();
    _dialTransfer.cancel();
    _speechGeneration++;
    _stopDemoSimulation();
    _audioCompleted?.cancel();
    _audioPlayer.dispose();
    _motorJogTimer?.cancel();
    ble?.dispose();
    super.dispose();
  }
}
