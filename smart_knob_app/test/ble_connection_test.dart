import 'dart:async';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_knob_app/ble/ble_manager.dart';
import 'package:smart_knob_app/i18n/strings.dart';

class _Device extends BluetoothDevice {
  _Device() : super.fromId('ojoy');

  final discovery = Completer<List<BluetoothService>>();
  int attempts = 0;
  bool online = false;

  @override
  String get platformName => 'Aurora-Knob-OJoy';
  @override
  bool get isConnected => online;
  @override
  Stream<BluetoothConnectionState> get connectionState => const Stream.empty();
  @override
  DisconnectReason? get disconnectReason => null;
  @override
  Future<void> connect({
    Duration timeout = const Duration(seconds: 35),
    int? mtu = 512,
    bool autoConnect = false,
  }) async {
    attempts++;
    online = true;
  }

  @override
  Future<int> requestMtu(
    int desiredMtu, {
    double predelay = 0.35,
    int timeout = 15,
  }) async => 185;
  @override
  Future<List<BluetoothService>> discoverServices({
    bool subscribeToServicesChanged = true,
    int timeout = 15,
  }) => discovery.future;
  @override
  Future<void> disconnect({
    int timeout = 35,
    bool queue = true,
    int androidDelay = 2000,
  }) async {
    online = false;
  }
}

class _Manager extends BleManager {
  _Manager() : super(onState: (_) {}, strings: () => const S(AppLang.zh));
  int retries = 0;
  @override
  Future<void> reconnectLast() async {
    retries++;
  }
}

void main() {
  testWidgets(
    'duplicate tap during discovery keeps one link and retries early loss',
    (tester) async {
      final device = _Device();
      final ble = _Manager();
      final attempt = ble.connectTo(device);
      await tester.pump();
      await ble.connectTo(device);
      expect(device.attempts, 1);
      expect(device.online, isTrue);
      device.online = false;
      device.discovery.completeError(StateError('Device is disconnected'));
      await attempt;
      expect(ble.state, Conn.disconnected);
      await tester.pump(const Duration(seconds: 2));
      expect(ble.retries, 1);
      ble.dispose();
    },
  );

  testWidgets('cancel during discovery ignores a late failure', (tester) async {
    final device = _Device();
    final ble = _Manager();
    final attempt = ble.connectTo(device);
    await tester.pump();
    await ble.disconnect();
    device.discovery.completeError(StateError('Device is disconnected'));
    await attempt;
    await tester.pump(const Duration(seconds: 5));
    expect(ble.state, Conn.disconnected);
    expect(ble.retries, 0);
    ble.dispose();
  });
}
