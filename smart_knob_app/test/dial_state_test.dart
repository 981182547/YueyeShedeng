import 'package:smart_knob_app/features/ep50/desktop.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_knob_app/ble/ble_manager.dart';
import 'package:smart_knob_app/ble/protocol.dart';
import 'package:smart_knob_app/i18n/strings.dart';
import 'package:smart_knob_app/models/knob_models.dart';
import 'package:smart_knob_app/models/weather.dart';
import 'package:smart_knob_app/models/lamp.dart';
import 'package:smart_knob_app/screens/device_screen.dart';
import 'package:smart_knob_app/widgets/power_icon.dart';
import 'package:smart_knob_app/screens/lights_screen.dart';
import 'package:smart_knob_app/screens/ai_voice_screen.dart';
import 'package:smart_knob_app/screens/dials_screen.dart';
import 'package:smart_knob_app/state/app_state.dart';
import 'package:smart_knob_app/screens/main_shell.dart';
import 'package:smart_knob_app/widgets/dial_preview.dart';

class TestBleManager extends BleManager {
  TestBleManager() : super(onState: (_) {}, strings: () => S(AppLang.zh)) {
    notifyReady = true;
  }

  bool connected = true;
  bool failWrite = false;
  final writes = <List<int>>[];

  @override
  bool get isConnected => connected;

  @override
  Future<void> send(Uint8List msg, {bool reportErrors = false}) async {
    writes.add(msg.toList());
    if (failWrite) throw StateError('Write failed');
  }

  @override
  Future<void> disconnect({bool silent = false}) async {
    connected = false;
  }
}

// Test-only stand-in for a bound phone. Never starts cloud or Bluetooth I/O.
class PickerTestState extends AppState {
  PickerTestState(super.prefs);
  @override
  bool get canEditVoice => canControl;
  @override
  Future<Set<String>> availableTones() async =>
      kVoiceTones.map((t) => t.id).toSet();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    const MethodChannel('xyz.luan/audioplayers.global'),
    (_) async => null,
  );
  messenger.setMockMethodCallHandler(
    const MethodChannel('xyz.luan/audioplayers.global/events'),
    (_) async => null,
  );
  messenger.setMockMethodCallHandler(
    const MethodChannel('xyz.luan/audioplayers'),
    (call) async {
      if (call.method == 'create') {
        final id = (call.arguments as Map)['playerId'];
        messenger.setMockMethodCallHandler(
          MethodChannel('xyz.luan/audioplayers/events/$id'),
          (_) async => null,
        );
      }
      return null;
    },
  );

  late AppState state;
  late TestBleManager ble;
  late List<String> toasts;

  void voice(String event, Object? text, {int? turn, String? stage}) =>
      state.onDeviceMessage(
        Protocol.opVoiceEvent,
        utf8.encode(
          jsonEncode({
            'event': event,
            'text': text,
            'turn': ?turn,
            'stage': ?stage,
          }),
        ),
      );

  void telemetry(Map<String, Object?> fields) => state.onDeviceMessage(
    Protocol.opTelemetry,
    utf8.encode(jsonEncode(fields)),
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    state = AppState(await SharedPreferences.getInstance());
    ble = TestBleManager();
    state.ble = ble;
    toasts = [];
    state.onToast = toasts.add;
    state.setConn(ConnState.connected);
    await Future<void>.delayed(Duration.zero);
  });
  tearDown(() async {
    state.dispose();
    await Future<void>.delayed(Duration.zero);
  });

  void sample([Map<String, Object?> fields = const {}]) {
    state.onDeviceMessage(
      Protocol.opInstrument,
      utf8.encode(
        jsonEncode({
          'imu': true,
          'roll': 8.2,
          'pitch': -4.2,
          'scr': 100,
          'vol': 100,
          'req': 0,
          'level': 'ready',
          ...fields,
        }),
      ),
    );
  }

  int requestId() =>
      ByteData.sublistView(Uint8List.fromList(ble.writes.last)).getUint32(4);

  const square = {
    'did': '12:34:56:78:9a:bc', 'auth_version': 1, 'sync': 2, 'local_authorized': true,
    'model': 'ep50', 'profile_v': 1, 'wall_v': 1, 'hw': 'D1.5',
    'kfw': 'ep50-0.1.3', 'ota_v': 1,
  };
  testWidgets('Only OTA-ready D1.5 EP50 gets the update card', (tester) async {
    tester.view.physicalSize = const Size(370, 2300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    state.onDeviceMessage(Protocol.opStatus, [0,0,0,100,Protocol.fwVersionMin,0,0,0,0]);
    for (final delta in [
      {'kfw':'ep50-0.1.2'}, {'hw':'other'}, {'ota_v':0}, {'local_authorized':false},
    ]) {
      telemetry({...square, ...delta});
      expect(state.otaSupported, isFalse);
    }
    telemetry(square);
    expect(state.otaSupported, isTrue);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DeviceScreen(state: state))));
    expect(find.text('固件 OTA 在线升级'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final rollback in [false, true]) {
    test('EP50 validates the rebooted image, rollback=$rollback', () async {
      state.onDeviceMessage(Protocol.opStatus, [0,0,0,100,Protocol.fwVersionMin,0,0,0,0]);
      telemetry(square);
      state.wifiStatus = const WifiStatus(state: WifiConnState.connected);
      state.ota = const OtaState(phase: OtaPhase.available, latestVersion: 'fls32-1.0.0-rc17');
      await state.startOtaUpgrade();
      expect(ble.writes.where((w) => w[1] == 0x35), isEmpty);
      const target = 'ep50-0.1.4';
      state.ota = const OtaState(phase: OtaPhase.available, latestVersion: target);
      await state.startOtaUpgrade();
      expect(ble.writes.where((w) => w[1] == 0x35).single, Protocol.otaStart(target));
      state.onDeviceMessage(0x36,[1,20,0]);
      expect(state.ota.progress,20);
      state.onDeviceMessage(0x36,[3,100,0]);
      state.setConn(ConnState.disconnected);
      state.setConn(ConnState.connected);
      telemetry({...square, 'kfw': target, 'ota_v':0});
      expect(state.ota.phase, OtaPhase.restarting);
      telemetry(rollback ? square : {...square, 'kfw': target});
      expect(state.ota.phase, rollback ? OtaPhase.error : OtaPhase.done);
    });
  }

  test('FLS32 OTA requires Wi-Fi, acknowledgment and confirmed reboot on the same dial', () async {
    const rc16 = 'fls32-1.0.0-rc16', rc17 = 'fls32-1.0.0-rc17';
    const packet = {
      'did': '12:34:56:78:9a:bc', 'auth_version': 1, 'sync': 2,
      'local_authorized': true, 'kfw': rc16, 'ota_v': 1, 'alt_live': true,
    };
    state.onDeviceMessage(Protocol.opStatus, [0,0,0,100,Protocol.fwVersionMin,0,0,0,0]);
    telemetry({...packet, 'kfw':'fls32-1.0.0-rc15'});
    expect(state.otaSupported, isFalse);
    telemetry(packet);
    expect(state.otaSupported, isTrue);
    expect(state.altitudeOnDial, isTrue);
    state.ota = const OtaState(phase:OtaPhase.available, latestVersion:rc17);
    await state.startOtaUpgrade();
    expect(state.ota.phase, OtaPhase.available);
    state.wifiStatus = const WifiStatus(state:WifiConnState.connected);
    await state.startOtaUpgrade();
    expect(ble.writes.where((w) => w[1] == 0x35).single, Protocol.otaStart(rc17));
    expect(state.ota.phase, OtaPhase.preparing);
    state.onDeviceMessage(0x36,[1,15,0]);
    expect(state.ota.progress,15);
    state.onDeviceMessage(0x36,[1,2,0]);
    expect(state.ota.progress,15);
    state.onDeviceMessage(0x36,[2,100,0]);
    state.onDeviceMessage(0x36,[3,100,0]);
    telemetry(packet);
    expect(state.ota.phase, OtaPhase.restarting);
    state.setConn(ConnState.disconnected);
    state.setConn(ConnState.connected);
    telemetry({...packet, 'kfw':rc17, 'ota_v':0});
    expect(state.ota.phase, OtaPhase.restarting);
    telemetry({...packet, 'kfw':rc17});
    expect(state.ota.phase, OtaPhase.done);
    state.setConn(ConnState.disconnected);
    expect(state.ota.phase,OtaPhase.idle);
    expect(state.altitudeOnDial,isNull);
  });

  test('FLS32 OTA exits on refusal and never reports a different dial as upgraded', () async {
    const packet = {
      'did': '12:34:56:78:9a:bc', 'auth_version': 1, 'sync': 2, 'local_authorized': true,
      'kfw':'fls32-1.0.0-rc16', 'ota_v':1,
    };
    state.onDeviceMessage(Protocol.opStatus, [0,0,0,100,Protocol.fwVersionMin,0,0,0,0]);
    telemetry(packet);
    state.wifiStatus = const WifiStatus(state:WifiConnState.connected);
    const found = OtaState(phase: OtaPhase.available, latestVersion:'fls32-1.0.0-rc17');
    state.ota = found;
    await state.startOtaUpgrade();
    state.onDeviceMessage(0x36,[4,0,1]);
    expect(state.ota.phase,OtaPhase.error);
    expect(state.ota.message,contains('Wi-Fi'));
    state.ota = found;
    await state.startOtaUpgrade();
    state.onDeviceMessage(0x36,[3,100,0]);
    state.setConn(ConnState.disconnected);
    state.setConn(ConnState.connected);
    telemetry({...packet, 'did':'12:34:56:78:9a:bd','kfw':found.latestVersion});
    expect(state.ota.phase,OtaPhase.idle);
  });

  test('EP50 reports its own UI, suppresses rotary commands and clears on disconnect', () async {
    telemetry({'auth_version':1,'model':'ep50','profile_v':1,'wall_v':1,
      'did':'12:34:56:78:9a:bc','sync':2,'kfw':'ep50-0.1.0','wall':2,'local_authorized':false});
    expect(state.isEp50,isTrue);
    expect(state.ep50.selected,2);
    expect(state.hasRoundDisplay,isFalse);
    state.pushDialToKnob(1);
    expect(ble.writes.where((v)=>v[1]==0x34),isEmpty);
    state.setConn(ConnState.disconnected);
    expect(state.isEp50,isFalse);
    expect(state.ep50.selected,0);
    expect(state.hasRoundDisplay,isTrue);
  });

  testWidgets('Switching displays replaces controls and clears stale capabilities', (tester) async {
    tester.view.physicalSize = const Size(370, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const common = {
      'auth_version': 1, 'sync': 2, 'local_authorized': true,
      'weather': true, 'instrument': 1, 'caps': 1,
    };
    const square = {
      ...common, 'did': '12:34:56:78:9a:bc', 'model': 'ep50',
      'profile_v': 1, 'wall_v': 1, 'kfw': 'ep50-0.1.2', 'mag': 0, 'flk': false,
    };
    const round = {
      ...common, 'did': '12:34:56:78:9a:bd', 'kfw': 'fls32-1.0.0-rc17',
      'ota_v': 1, 'dial': 0, 'flk': true,
    };
    void connect(Map<String, Object?> device) {
      state.setConn(ConnState.disconnected);
      state.setConn(ConnState.connected);
      state.synced = true;
      telemetry(device);
    }
    Future<void> open(int tab) async {
      state.onNavigateTab!(tab);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
    }

    connect(square);
    await tester.pumpWidget(MaterialApp(home: MainShell(state: state)));
    expect(find.text('前舱灯板未连接'), findsOneWidget);
    expect(find.byIcon(Icons.power_settings_new_rounded), findsNothing);
    await tester.tap(find.text('配对前舱灯板'));
    await tester.pump();
    expect(ble.writes.last[1], Protocol.opPairFront);
    await open(1);
    expect(find.text('壁纸'), findsOneWidget);
    expect(find.text('夜间模式'), findsOneWidget);
    expect(find.text('地磁校准'), findsNothing);
    expect(find.text('屏幕与声音'), findsOneWidget);
    expect(find.text('表盘样式'), findsNothing);
    telemetry({...square, 'mag': 1});
    await tester.pump();
    expect(find.text('地磁校准'), findsOneWidget);
    await open(3);
    expect(find.text('方屏 Wi-Fi'), findsOneWidget);
    expect(find.text('配对车尾电机盒'), findsNothing);
    expect(find.text('前舱电瓶'), findsNothing);
    expect(find.textContaining('固件 OTA'), findsNothing);
    expect(find.textContaining('圆屏'), findsNothing);

    connect(round);
    await open(3);
    expect(find.text('圆屏 Wi-Fi'), findsOneWidget);
    expect(find.text('固件 OTA 在线升级'), findsOneWidget);
    expect(find.text('配对前舱灯板'), findsNothing);
    expect(find.text('配对车尾电机盒'), findsNothing);
    expect(find.textContaining('方屏'), findsNothing);
    await open(1);
    expect(find.text('表盘样式'), findsOneWidget);
    expect(find.text('壁纸'), findsNothing);
    expect(find.text('地磁校准'), findsNothing);
    await open(0);
    expect(find.text('前舱灯板未连接'), findsNothing);
    expect(find.byIcon(Icons.power_settings_new_rounded), findsOneWidget);

    connect({...square, 'weather': false, 'instrument': 0});
    await open(1);
    expect(find.text('壁纸'), findsOneWidget);
    expect(find.text('更换城市'), findsNothing);
    expect(find.text('屏幕与声音'), findsNothing);
    expect(find.text('地磁校准'), findsNothing);
    await open(3);
    expect(find.textContaining('固件 OTA'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  test('Unlinked displays do not send light or rear commands', () async {
    state.synced = true;
    telemetry({'kfw': 'fls32-1.0.0-rc17', 'flk': false, 'caps': 1});
    state.togglePower();
    state.setBrightness(35, commit: true);
    state.toggleParty();
    await state.pairRearBoard();
    expect(ble.writes, isEmpty);
    expect(state.hasCampModule, isFalse);
    telemetry({'flk': true});
    state.setBrightness(35, commit: true);
    expect(ble.writes, isNotEmpty);
    state.setConn(ConnState.disconnected);
    state.setConn(ConnState.connected);
    telemetry({'rlk': true, 'park': true});
    expect(state.hasCampModule, isTrue);
    state.setConn(ConnState.disconnected);
    expect(state.hasCampModule, isFalse);
  });

  test('Incomplete EP50 identity does not expose round controls', () {
    telemetry({'kfw': 'ep50-0.1.2', 'model': 'ep50', 'profile_v': 1, 'dial': 3});
    expect(state.showDials, isFalse);
    expect(state.isEp50, isFalse);
    expect(state.otaSupported, isFalse);
    state.pushDialToKnob(2);
    expect(ble.writes, isEmpty);
  });

  testWidgets('EP50 compact desktop fits and presents photo, weather and calibration', (tester) async {
    tester.view.physicalSize=const Size(320,640);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    state.ep50.telemetry({'mag':1,'auth_version':1,'profile_v':1,'model':'ep50','wall_v':1,'kfw':'ep50-0.1.0','did':'12:34:56:78:9a:bc'});
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Ep50Desktop(state))));
    expect(find.textContaining('854'),findsOneWidget);
    await tester.drag(find.byType(ListView).first,const Offset(0,-430));
    await tester.pump();
    expect(tester.takeException(),isNull);
    expect(find.text('地磁校准'),findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('pairing on 0.5.2 allows setup without granting controls', () {
    telemetry({
      'auth_version': 1,
      'sync': 2,
      'pairing_open': true,
      'local_authorized': false,
    });
    expect(state.canProvision, isTrue);
    expect(state.canControl, isFalse);
    state.togglePower();
    expect(ble.writes, isEmpty);
    telemetry({
      'auth_version': 1,
      'sync': 2,
      'local_authorized': true,
      'chg': true,
      'bat': 43,
    });
    expect(state.canControl, isTrue);
    expect(state.telemetry.charging, isTrue);
  });

  test(
    'finishing and cancelling voice do not leave a stale playback stage',
    () {
      voice('listening', '', turn: 3);
      state.pushDialToKnob(2);
      expect(ble.writes, isEmpty);
      voice('reply', '已打开', turn: 3);
      voice('processing', '正在播放', turn: 3);
      voice('finished', '', turn: 3);
      expect(state.voiceProcessingText, isEmpty);
      expect(state.lastVoiceReply, '已打开');
      voice('listening', '', turn: 4);
      voice('finished', '', turn: 3);
      expect(state.voiceActive, isTrue);
      voice('cancelled', '', turn: 5);
      expect(state.voiceActive, isFalse);
      state.pushDialToKnob(2);
      expect(ble.writes.last[1], Protocol.opSetDial);
    },
  );

  test(
    'follow-up keeps the question until STT without queuing status toasts',
    () {
      voice('listening', '', turn: 3);
      voice('reply', '要打开几号灯？', turn: 3);
      voice('finished', '', turn: 3);
      final count = toasts.length;
      voice('relistening', '', turn: 4);
      expect(state.voiceActive, isTrue);
      expect(state.lastVoiceReply, '要打开几号灯？');
      voice('processing', '正在识别', turn: 4);
      expect(state.statusLog, '正在识别');
      voice('stt', '2号', turn: 4);
      expect(state.lastVoiceReply, isEmpty);
      expect(state.lastVoiceTranscript, '2号');
      expect(toasts, hasLength(count));
      voice('cancelled', '', turn: 5);
      expect(state.voiceActive, isFalse);
      expect(state.voiceProcessingText, isEmpty);
    },
  );

  test('forget network waits for matching device receipt', () async {
    telemetry({'auth_version': 1, 'sync': 2, 'local_authorized': true});
    state.onDeviceMessage(
      Protocol.opWifiState,
      utf8.encode('{"st":2,"s":"home"}'),
    );
    final pending = state.forgetDeviceWifi('home');
    final req =
        jsonDecode(utf8.decode(ble.writes.last.sublist(4)))['req'] as int;
    void reply(int id) => state.onDeviceMessage(
      Protocol.opVoiceEvent,
      utf8.encode(jsonEncode({'event': 'wifi_forgot', 'req': id, 'ok': true})),
    );
    reply(req + 1);
    expect(state.wifiStatus.ssid, 'home');
    reply(req);
    await pending;
    expect(state.wifiStatus.ssid, isEmpty);
    expect(state.savedHotspots, isEmpty);
  });

  test('encrypted status and owner verification precede local controls', () {
    ble.waitingForStatus = true;
    expect(state.linkLabel, state.s.syncing);
    state.togglePower();
    expect(state.allDark, isTrue);
    ble.waitingForStatus = false;
    telemetry({
      'auth_version': 1,
      'local_authorized': false,
      'pairing_open': false,
      'test': true,
      'instrument': 1,
    });
    expect(state.linkLabel, state.s.verifying);
    state.pushDialToKnob(1);
    state.calibrateImu();
    state.toggleGroup(kGroups.first);
    expect(ble.writes, isEmpty);
    expect(state.pendingDialId, isNull);
    expect(state.instrument.busy, isFalse);
    expect(state.allDark, isTrue);
    voice('local_ready', null);
    expect(state.linkLabel, state.s.controlsReady);
    state.toggleGroup(kGroups.first);
    expect(ble.writes.single, [0xa5, 0x16, 0, 2, 1, 1]);
    voice('pairing_required', null);
    expect(state.canControl, isFalse);
    telemetry({
      'auth_version': 1,
      'local_authorized': false,
      'pairing_open': true,
    });
    expect(state.canControl, isTrue);
  });

  test(
    'level requires matching request, stationary capture and saved reference',
    () {
      sample();
      final inst = state.instrument;
      state.calibrateImu();
      expect(ble.writes.single.take(4), [0xa5, 0x37, 0, 4]);
      final id = requestId();
      expect(id, greaterThan(0));
      sample({'req': id + 1, 'level': 'saved'});
      expect(inst.busy, isTrue);
      expect(state.telemetry.rollDeg, 8.2);
      state.calibrateImu();
      expect(ble.writes, hasLength(1));
      sample({'req': id, 'level': 'moving'});
      expect(inst.busy, isFalse);
      expect(inst.result, 'moving');
      expect(state.telemetry.rollDeg, 8.2);
      state.calibrateImu();
      sample({'req': requestId(), 'level': 'sampling'});
      expect(inst.busy, isTrue);
      sample({'req': requestId(), 'level': 'saved', 'roll': 0, 'pitch': 0});
      expect(inst.busy, isFalse);
      expect(inst.result, 'saved');
      expect(toasts.last, state.s.levelMessage('saved'));
      expect(state.telemetry.rollDeg, 0);
      sample({'imu': false});
      expect(state.telemetry.hasAttitude, isFalse);
    },
  );

  test('screen calibration, full volume, mute and independent slider confirmations', () {
    sample({'req': 0xffffffff, 'level': 'sampling'});
    final inst = state.instrument;
    expect(inst.busy, isTrue);
    sample({'req': 0xffffffff, 'level': 'saved'});
    expect(inst.result, 'saved');
    expect(inst.value(2), 100);
    expect(inst.value(1), 100);
    inst.adjust(1, 0);
    inst.adjust(2, 0);
    expect(ble.writes, [
      [0xa5, 0x23, 0, 2, 1, 5],
      [0xa5, 0x23, 0, 2, 2, 0],
    ]);
    sample({'scr': 5});
    expect(inst.pending(1), isFalse);
    expect(inst.pending(2), isTrue);
    expect(inst.value(2), 0);
    sample({'scr': 48, 'vol': 0});
    expect(inst.pending(2), isFalse);
    expect(inst.value(1), 48);
    sample({'roll': 900, 'vol': 88});
    expect(inst.value(2), 0);
    sample();
    expect(inst.value(2), 100);
    state.calibrateImu();
    state.setConn(ConnState.disconnected);
    expect(inst.busy, isFalse);
    expect(inst.supported, isFalse);
    expect(toasts.last, state.s.levelMessage('disconnected'));
    expect(inst.value(2), isNull);
    sample();
    expect(inst.value(2), isNull);
  });

  testWidgets(
    'failed settings roll back and late level result cannot confirm',
    (tester) async {
      sample();
      state.instrument.adjust(2, 40);
      state.calibrateImu();
      final id = requestId();
      await tester.pump(const Duration(seconds: 6));
      expect(state.instrument.result, 'timeout');
      expect(state.instrument.value(2), 100);
      sample({'req': id, 'level': 'saved'});
      expect(state.instrument.result, 'timeout');
    },
  );

  test(
    'OJoy follows local dial, lamp mode, battery and voice availability',
    () {
      telemetry({
        'test': true,
        'dial': 3,
        'mode': 3,
        'instrument': 1,
        'bat': 70,
        'voice_online': true,
      });
      expect(state.selectedDialId, 3);
      expect(state.hardwareVoiceOnline, isTrue);
      expect(state.hasCampModule, isFalse);
      expect(state.vehicleOptions, isFalse);
      state.toggleGroup(kGroups.first);
      expect(ble.writes.last, [0xa5, 0x16, 0, 2, 1, 3]);
      state.setLightMode(GroupAct.drl);
      expect(ble.writes.last, [0xa5, 0x16, 0, 2, 1, 2]);
      expect(state.groupAct(0), GroupAct.drl);
      state.applySection(kSectionMain, GroupAct.dim);
      expect(state.groupAct(1), GroupAct.dim);
      state.toggleCh(0);
      expect(state.isGroupDim(0), isFalse);
      state.setChMask(0);
      state.setLightMode(GroupAct.ambient);
      expect(state.allDark, isTrue);
      expect(ble.writes.last, [0xa5, 0x16, 0, 2, 0, 3]);
      telemetry({'test': true, 'dial': 4, 'bat': null, 'voice_online': false});
      expect(state.selectedDialId, 4);
      expect(state.hardwareVoiceOnline, isFalse);
      expect(state.telemetry.batteryPct, isNull);
    },
  );

  testWidgets('OJoy settings open calibration instead of vehicle controls', (
    tester,
  ) async {
    telemetry({'test': true, 'kfw': 'ojoy-touch-0.5.0', 'instrument': 1});
    sample();
    int? dest;
    state.onNavigateTab = (i) => dest = i;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DeviceScreen(state: state)),
      ),
    );
    expect(find.text(state.s.pairFront), findsNothing);
    expect(find.text(state.s.pairRear), findsNothing);
    await tester.tap(find.text('ojoy-touch-0.5.0'));
    expect(dest, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
    'only matching rendered telemetry confirms; preview remains independent',
    () async {
      telemetry({'dial': 0});
      state.previewDial(2);
      state.pushDialToKnob(2);
      await Future<void>.delayed(Duration.zero);
      expect(ble.writes.single, [0xa5, 0x34, 0, 1, 2]);
      expect(state.pendingDialId, 2);
      expect(state.telemetry.activeDialId, 0);
      expect(toasts.last, state.s.dialWaiting);
      state.pushDialToKnob(3);
      expect(ble.writes, hasLength(1));
      state.previewDial(5);
      telemetry({'dial': 0});
      expect(state.pendingDialId, 2);
      expect(state.selectedDialId, 5);
      telemetry({'dial': 2});
      expect(state.pendingDialId, isNull);
      expect(state.telemetry.activeDialId, 2);
      expect(state.selectedDialId, 5);
      expect(toasts.last, contains('旋钮已显示表盘'));
      final count = toasts.length;
      telemetry({'dial': 2});
      expect(toasts, hasLength(count));
    },
  );

  test('disconnect cancels pending and ignores late telemetry', () {
    state.pushDialToKnob(3);
    state.setConn(ConnState.disconnected);
    expect(state.pendingDialId, isNull);
    expect(toasts.last, state.s.dialDisconnected);
    telemetry({'dial': 3, 'bat': 84});
    expect(state.telemetry.activeDialId, -1);
    expect(state.telemetry.batteryPct, isNull);
    expect(state.selectedDialId, 3);
  });

  test('disconnected or notify-unready transport cannot start a send', () {
    ble.connected = false;
    state.pushDialToKnob(1);
    ble.connected = true;
    ble.notifyReady = false;
    state.pushDialToKnob(1);
    expect(state.pendingDialId, isNull);
    expect(ble.writes, isEmpty);
    expect(state.telemetry.activeDialId, -1);
    expect(toasts.last, state.s.dialConnectFirst);
  });

  test(
    'write failure clears pending without activating the requested dial',
    () async {
      ble.failWrite = true;
      state.pushDialToKnob(4);
      await Future<void>.delayed(Duration.zero);
      expect(state.pendingDialId, isNull);
      expect(state.telemetry.activeDialId, -1);
      expect(toasts.last, state.s.dialSendFailed);
    },
  );

  test('Old telemetry keeps a stable level across the boundary', () {
    telemetry({'bat': 40, 'pwr': 'usb'});
    expect(state.telemetry.batteryBars, 2);
    telemetry({'bat': 41, 'pwr': 'bat'});
    expect(state.telemetry.batteryBars, 2);
    telemetry({'bat': 43, 'pwr': 'rise'});
    expect(state.telemetry.batteryBars, 3);
    telemetry({'bat': null});
    expect(state.telemetry.batteryBars, isNull);
  });

  test(
    'real telemetry starts unknown and front disconnect drops old voltage',
    () {
      expect(state.telemetry.batteryPct, isNull);
      expect(state.telemetry.rollDeg, isNull);
      expect(state.telemetry.pitchDeg, isNull);
      expect(state.telemetry.frontBoardLinked, isFalse);
      expect(state.telemetry.vehicleVolts, isNull);
      telemetry({'vmv': 12600, 'flk': false});
      expect(state.telemetry.vehicleVolts, isNull);
      telemetry({'flk': true, 'vmv': 11500, 'bat': 0, 'roll': 0, 'pitch': 0});
      expect(state.telemetry.vehicleVolts, 11.5);
      expect(state.telemetry.lowVehicleBattery, isTrue);
      expect(state.telemetry.batteryPct, 0);
      expect(state.telemetry.hasAttitude, isTrue);
      telemetry({'dial': 1});
      expect(state.telemetry.vehicleVolts, 11.5);
      telemetry({'flk': false});
      expect(state.telemetry.vehicleBatteryMv, isNull);
      expect(state.telemetry.lowVehicleBattery, isFalse);
      telemetry({'flk': true});
      expect(state.telemetry.vehicleVolts, isNull);
      state.setConn(ConnState.disconnected);
      expect(state.telemetry.batteryPct, isNull);
      expect(state.telemetry.hasAttitude, isFalse);
    },
  );

  test(
    'Upgrade ignores legacy virtual device and keeps real pairing',
    () async {
      SharedPreferences.setMockInitialValues({
        'demo_mode': true,
        'device_id': 'real-ble-id',
        'lang': 'en',
      });
      final restored = await AppState.create();
      addTearDown(restored.dispose);
      expect(restored.prefs.containsKey('demo_mode'), isFalse);
      expect(restored.savedDeviceId, 'real-ble-id');
      expect(restored.isConnected, isFalse);
      expect(restored.canControl, isFalse);
      expect(restored.telemetry.knobFw, isEmpty);
      expect(restored.ota.latestVersion, isEmpty);
      expect(restored.telemetry.batteryPct, isNull);
      expect(restored.telemetry.hasAttitude, isFalse);
      expect(restored.telemetry.activeDialId, -1);
      expect(restored.wifiScanResults, isEmpty);
      expect(restored.instrument.supported, isFalse);
      expect(restored.zh, isFalse);
    },
  );

  test('Parking must be reported and is lost across sessions', () {
    expect(state.canJog, isFalse);
    state.startMotorJog(0, CampMotorDir.open);
    expect(ble.writes, isEmpty);
    telemetry({'rlk': true, 'park': true});
    expect(state.canJog, isTrue);
    telemetry({'rlk': false});
    expect(state.canJog, isFalse);
    telemetry({'rlk': true, 'park': true});
    state.setConn(ConnState.disconnected);
    state.setConn(ConnState.connected);
    expect(state.canJog, isFalse);
    expect(state.camp.parked, isFalse);
    expect(ble.writes, isEmpty);
  });

  testWidgets('live altitude requires an authorized compatible display, not city binding', (tester) async {
    const channel = MethodChannel('com.auroraspotlight.knob/altitude');
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const round = {
      'auth_version': 1, 'sync': 2, 'local_authorized': true, 'weather': true,
      'kfw': 'fls32-1.0.0-rc15', 'did': '12:34:56:78:9a:bc', 'dial': 6,
    };
    telemetry(round);
    expect(state.canShareAltitude, isFalse);
    telemetry({...round, 'alt_v': 1, 'local_authorized': false});
    expect(state.canShareAltitude, isFalse);
    telemetry({...round, 'alt_v': 1});
    expect(state.canShareAltitude, isTrue);
    expect(state.altitudeEnabled, isFalse);
    expect(state.canApplyWeather, isFalse);
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DialsScreen(state: state))));
    expect(find.text('当前海拔'), findsOneWidget);
    state.setAltitude(true);
    expect(state.altitude.enabled, isTrue);
    expect(state.canApplyWeather, isTrue);
    expect(state.forecast, isNull);
    telemetry({...round, 'alt_v': 1, 'dial': 0});
    expect(state.altitude.enabled, isFalse);
    state.previewDial(6);
    expect(state.altitude.enabled, isTrue);
    telemetry({...round, 'alt_v': 1, 'local_authorized': false});
    expect(state.altitude.enabled, isFalse);
    telemetry({...round, 'alt_v': 1, 'model': 'ep50', 'profile_v': 1,
      'wall_v': 1, 'did': '12:34:56:78:9a:bd', 'kfw': 'ep50-0.1.2'});
    expect(state.isEp50, isTrue);
    expect(state.canShareAltitude, isTrue);
    expect(state.altitudeEnabled, isFalse);
    state.setAltitude(true);
    expect(state.altitude.enabled, isTrue);
    state.setConn(ConnState.disconnected);
    expect(state.altitude.enabled, isFalse);
    expect(state.canShareAltitude, isFalse);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('Weather uses a live preview and keeps older dials protected', (
    tester,
  ) async {
    state.previewDial(6);
    state.pushDialToKnob(6);
    expect(ble.writes, isEmpty);
    telemetry({'weather': true, 'dial': 6, 'bars': 3, 'bat': 50});
    expect(state.weatherCapable, isTrue);
    expect(state.telemetry.activeDialId, 6);
    final data = <String, dynamic>{
      'state': 'ok',
      'city': {'name': 'Chengdu', 'zh': '成都', 'id': 1815286},
      'low': 12,
      'high': 24,
      'hours': List.generate(
        4,
        (i) => {'temp': 18 + i, 'humidity': 76, 'wind': 7, 'kind': 2},
      ),
    };
    state.forecast = Forecast(data);
    final packet = Protocol.weather(data);
    expect(packet[1], 0x3f);
    expect((packet[2] << 8) + packet[3], packet.length - 4);
    expect(jsonDecode(utf8.decode(packet.sublist(4))), data);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DialPreview(state: state, dial: kDialThemes[6], size: 260),
        ),
      ),
    );
    expect(find.text('成都'), findsOneWidget);
    expect(find.text('18°'), findsOneWidget);
    expect(find.text('50%'), findsNothing);
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DialsScreen(state: state)),
      ),
    );
    await tester.pump();
    expect(find.text('更换城市'), findsOneWidget);
    expect(find.text('+9 h'), findsOneWidget);
    expect(find.textContaining('点中央快调'), findsNothing);
    expect(tester.takeException(), isNull);
    state.setConn(ConnState.disconnected);
    expect(state.forecast, isNull);
    expect(state.weatherCapable, isFalse);
  });

  test('dial IDs use one byte in 0..6 and reject invalid telemetry', () {
    for (final theme in kDialThemes) {
      expect(Protocol.setDial(theme.id), [0xa5, 0x34, 0, 1, theme.id]);
    }
    expect(() => Protocol.setDial(-1), throwsRangeError);
    expect(() => Protocol.setDial(7), throwsRangeError);
    for (final invalid in [-1, 7, 256, 2.5, '2', null]) {
      telemetry({'dial': invalid});
      expect(state.telemetry.activeDialId, -1);
    }
  });

  test('pairing instructions use the screen setting', () {
    state.onDeviceMessage(
      Protocol.opVoiceEvent,
      utf8.encode(jsonEncode({'event': 'pairing_required'})),
    );
    expect(toasts.single, state.s.allowNewPhoneHint);
    expect(toasts.single, contains('允许新手机'));
    expect(toasts.single, isNot(contains('BOOT')));
  });

  test(
    'voice stages retain the reply until the next turn and reject old events',
    () {
      voice('error', '上一轮失败', turn: 1);
      expect(state.voiceDisplayText, '上一轮失败');
      voice('stt', '打开射灯', turn: 2);
      expect(state.voiceErrorText, isEmpty);
      voice('processing', '正在查询设备', turn: 2, stage: 'device_state');
      voice('processing', '正在思考', turn: 2, stage: 'llm');
      voice('reply', '已打开射灯', turn: 2);
      for (final stage in ['tts', 'audio', 'playback']) {
        voice('processing', '处理中：$stage', turn: 2, stage: stage);
        expect(state.lastVoiceReply, '已打开射灯');
        expect(state.voiceDisplayText, '已打开射灯');
        expect(state.voiceProcessingText, '处理中：$stage');
      }
      final count = toasts.length;
      voice('error', '过期错误', turn: 1);
      voice('reply', '过期回复', turn: 1);
      expect(toasts, hasLength(count));
      expect(state.voiceDisplayText, '已打开射灯');
      voice('processing', '正在识别', turn: 3);
      expect(state.lastVoiceReply, isEmpty);
      expect(state.lastVoiceTranscript, isEmpty);
      expect(state.voiceErrorText, isEmpty);
      expect(state.statusLog, '正在识别');
      expect(state.voiceDisplayText, '正在识别');
      state.setConn(ConnState.disconnected);
      expect(state.voiceDisplayText, isEmpty);
    },
  );

  test('legacy processing clears errors without erasing later replies', () {
    voice('error', '旧错误');
    voice('processing', '正在识别');
    expect(state.voiceErrorText, isEmpty);
    voice('stt', '打开射灯');
    voice('reply', '已打开射灯');
    voice('processing', '正在合成语音');
    expect(state.voiceDisplayText, '已打开射灯');
    voice('processing', '正在识别');
    expect(state.lastVoiceReply, isEmpty);
    expect(state.lastVoiceTranscript, isEmpty);
  });

  test('voice text is type checked, bounded and displayed as plain text', () {
    voice('processing', '正在识别', turn: 1);
    voice('processing', {'unexpected': 'object'}, turn: 2);
    expect(state.voiceDisplayText, '正在识别');
    voice('processing', '\u0000<b>状态</b>\u0007', turn: 2);
    expect(state.voiceDisplayText, '<b>状态</b>');
    voice('processing', List.filled(600, '🙂').join(), turn: 2);
    expect(state.voiceProcessingText.runes.length, 512);
    voice('processing', '   ', turn: 2);
    expect(state.voiceDisplayText, state.s.voiceProcessing);
  });

  testWidgets('voice reply and playback stage remain separately visible', (
    tester,
  ) async {
    voice('stt', '打开射灯', turn: 10);
    voice('reply', '已打开射灯', turn: 10);
    voice('processing', '正在播报', turn: 10);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AiVoiceScreen(state: state)),
      ),
    );
    expect(find.text('已打开射灯'), findsOneWidget);
    expect(find.text('正在播报'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('Use dial segments when available and reset on disconnect', () {
    telemetry({'bat': 41, 'bars': 2, 'chg': true});
    expect(state.telemetry.batteryBars, 2);
    telemetry({'dial': 4});
    expect(state.telemetry.batteryBars, 2);
    state.setConn(ConnState.disconnected);
    expect(state.telemetry.batteryBars, isNull);
  });

  testWidgets('Voice selection is staged and cancel never changes the dial', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    state.dispose();
    state = PickerTestState(await SharedPreferences.getInstance());
    ble = TestBleManager();
    state.ble = ble;
    state.setConn(ConnState.connected);
    expect(kVoiceTones.map((t) => t.id).toSet().length, 12);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AiVoiceScreen(state: state)),
      ),
    );
    await tester.tap(find.text('音色'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('女声'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('龙媛'));
    await tester.pumpAndSettle();
    expect(state.aiToneId, 'zh_male_steady');
    await tester.tap(find.byTooltip('取消'));
    await tester.pumpAndSettle();
    expect(state.aiToneId, 'zh_male_steady');
    await tester.tap(find.text('音色'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('男声'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('龙安朗'));
    await tester.pump();
    await tester.tap(find.text('使用  龙安朗'));
    // Assert the staged choice before the BLE debounce. Without hardware
    // confirmation the application must not treat it as saved.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(state.aiConfigPending, isTrue);
    expect(state.aiToneId, 'zh_male_crisp');
    expect(state.aiRoleId, 'copilot');
    state.setConn(ConnState.disconnected);
    expect(ble.writes, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Offline shows a connection action and no light settings', (
    tester,
  ) async {
    state.setConn(ConnState.disconnected);
    await tester.pumpWidget(MaterialApp(home: MainShell(state: state)));
    expect(find.text('搜索附近设备'), findsOneWidget);
    expect(find.text('100%'), findsNothing);
    expect(find.byType(DialBattery), findsNothing);
    expect(ble.writes, isEmpty);
    state.setConn(ConnState.connected);
    state.synced = true;
    sample();
    await tester.pump();
    expect(find.text('搜索附近设备'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('35%'),
      145,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('35%'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Brightness presets change brightness without switching on', (
    tester,
  ) async {
    state.synced = true;
    sample();
    final off = state.allDark;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LightsScreen(state: state)),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('35%'),
      145,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('35%'));
    await tester.pump();
    expect(state.brightness, 35);
    expect(ble.writes, isNotEmpty);
    state.setConn(ConnState.disconnected);
    expect(state.allDark, off);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Connected Wi-Fi stays compact and quick change is available', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    state.wifiStatus = const WifiStatus(
      state: WifiConnState.connected,
      ssid: 'Offroad',
      ip: '192.168.1.2',
      rssi: -38,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DeviceScreen(state: state)),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('更换网络'),
      130,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text(state.s.scanWifi), findsNothing);
    expect(find.text('手动输入'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FLS32 shows confirmed wake audio only with a matching speaker', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    telemetry({
      'kfw': 'fls32-1.0.0-rc10',
      'voice_online': true,
      'instrument': 1,
      'wake': 'zh_male_steady',
    });
    sample({'vol': 44});
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: state,
            builder: (context, _) => AiVoiceScreen(state: state),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('唤醒和对话已使用同一音色'), findsOneWidget);
    expect(find.text('圆屏音量'), findsOneWidget);
    expect(find.text('44%'), findsOneWidget);
    telemetry({'voice_online': true, 'wake': 'zh_female_warm'});
    await tester.pump();
    expect(find.textContaining('正在准备唤醒音'), findsOneWidget);
    telemetry({'voice_online': true, 'wake': 'error'});
    await tester.pump();
    expect(find.textContaining('唤醒音下载失败'), findsOneWidget);
    sample({'vol': 0});
    await tester.pump();
    expect(find.textContaining('圆屏静音'), findsOneWidget);
    telemetry({'voice_online': false});
    await tester.pump();
    expect(state.wakeStatus, isEmpty);
    expect(ble.writes, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Power sheet ignores USB hints and handles disconnect without commands',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      state.synced = true;
      telemetry({
        'kfw': 'fls32-1.0.0-rc10',
        'bat': 50,
        'bat_mv': 3750,
        'pwr': 'bat',
        'test': true,
        'dial': 0,
      });
      await tester.pumpWidget(MaterialApp(home: MainShell(state: state)));
      await tester.tap(find.byType(DialBattery).first);
      await tester.pumpAndSettle();
      expect(find.text('3.75 V'), findsNothing);
      expect(find.text('50%'), findsNothing);
      expect(find.text('未检测到充电'), findsNothing);
      telemetry({'bat': 50, 'bat_mv': 4010, 'pwr': 'usb', 'test': true});
      await tester.pumpAndSettle();
      expect(find.text('已连接 USB'), findsNothing);
      expect(find.text('4.01 V'), findsNothing);
      expect(find.text('50%'), findsNothing);
      state.setConn(ConnState.disconnected);
      await tester.pumpAndSettle();
      expect(find.text('已断开连接'), findsOneWidget);
      expect(find.text('4.01 V'), findsNothing);
      expect(ble.writes, isEmpty);
      await tester.tap(find.text('查看设备'));
      await tester.pumpAndSettle();
      expect(find.byType(DeviceScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('A slow dial swipe survives telemetry without applying', (
    tester,
  ) async {
    telemetry({'kfw': 'fls32-1.0.0-rc10', 'test': true, 'dial': 0});
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: state,
            builder: (_, _) => DialsScreen(state: state),
          ),
        ),
      ),
    );
    final g = await tester.startGesture(
      tester.getCenter(find.byType(DialPreview).first),
    );
    await g.moveBy(const Offset(-25, 0));
    await g.moveBy(const Offset(-26, 0));
    await tester.pump(const Duration(milliseconds: 500));
    telemetry({'dial': 0, 'bat': 73});
    await tester.pump();
    await g.moveBy(const Offset(-25, 0));
    await tester.pump(const Duration(milliseconds: 500));
    await g.up();
    await tester.pump();
    expect(state.selectedDialId, 1);
    expect(state.telemetry.activeDialId, 0);
    expect(ble.writes, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('RC12 keeps one small battery at the top of every dial', (
    tester,
  ) async {
    telemetry({'kfw': 'fls32-1.0.0-rc12', 'bat': 75, 'dial': 0});
    state.synced = true;
    state.chMask = 0x00400011;
    for (final dial in kDialThemes) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: DialPreview(state: state, dial: dial, size: 300),
            ),
          ),
        ),
      );
      final battery = find.byType(DialBattery);
      expect(battery, findsOneWidget);
      expect(tester.widget<DialBattery>(battery).width, 32);
      final face = tester.getRect(find.byType(DialPreview));
      expect(tester.getCenter(battery).dx, closeTo(face.center.dx, 1));
      expect(tester.getCenter(battery).dy - face.top, lessThan(35));
      if (dial.id == 4 || dial.id == 5) {
        expect(find.text('灯组 3 / 8'), findsOneWidget);
        expect(find.text('8'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('FLS32 power and rotary help fit a compact phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    telemetry({
      'kfw': 'fls32-1.0.0-rc10',
      'bat': 100,
      'chg': null,
      'pwr': 'rise',
      'bat_mv': 4210,
      'dial': 0,
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DialsScreen(state: state)),
      ),
    );
    await tester.pump();
    expect(find.textContaining('点中央快调'), findsOneWidget);
    expect(find.textContaining('疑似充电'), findsNothing);
    expect(find.text('4.21 V'), findsNothing);
    expect(find.byType(DialBattery), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('send button waits for ACK, times out, and allows retry', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatedBuilder(
            animation: state,
            builder: (_, _) => DialsScreen(state: state),
          ),
        ),
      ),
    );
    state.previewDial(2);
    state.pushDialToKnob(2);
    await tester.pump();
    final pendingButton = find.widgetWithText(
      FilledButton,
      state.s.dialWaiting,
    );
    expect(pendingButton, findsOneWidget);
    expect(tester.widget<FilledButton>(pendingButton).onPressed, isNull);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pump(const Duration(seconds: 9));
    expect(state.pendingDialId, isNull);
    expect(state.telemetry.activeDialId, -1);
    expect(toasts.last, state.s.dialTimedOut);
    final sendButton = find.widgetWithText(FilledButton, state.s.dialPushBtn);
    expect(tester.widget<FilledButton>(sendButton).onPressed, isNotNull);
    state.pushDialToKnob(2);
    telemetry({'dial': 2});
    await tester.pump();
    expect(state.pendingDialId, isNull);
    expect(state.telemetry.activeDialId, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
