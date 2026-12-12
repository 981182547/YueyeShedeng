import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import '../i18n/strings.dart';
import 'protocol.dart';

enum Conn { disconnected, scanning, connecting, connected }

/// BLE 客户端：扫描 -> 连接 -> MTU 协商 -> 读写特征 -> 0xA5 封包重组与顺序写入。
/// 同时支持切换设备时先自动断开旧连接。
class BleManager {
  final void Function(Conn) onState;
  final void Function(String) onLog;
  void Function()? onScanUpdate;
  final void Function(String deviceId, String name)? onRemember;
  final void Function(int op, List<int> payload)? onDeviceMessage;
  final S Function() strings;

  S get _s => strings();

  BleManager({
    required this.onState,
    required this.strings,
    this.onLog = _noop,
    this.onScanUpdate,
    this.onRemember,
    this.onDeviceMessage,
  });

  static void _noop(String _) {}

  bool autoReconnect = true;
  String? _lastDeviceId;
  bool _manualDisconnect = false;
  int _retry = 0;
  Timer? _retryTimer;

  final List<ScanResult> scanResults = [];
  BluetoothDevice? _device;
  BluetoothCharacteristic? _rx;
  int _mtu = 23;
  bool notifyReady = false;
  bool waitingForStatus = false;
  Timer? _queryTimer;
  Timer? _watchdog;
  bool _gotTelemetry = false, _gotLights = false;
  DateTime? _lastLights, _lastTelemetry;
  bool _disposed = false;

  void _watchStatus() {
    if (!isConnected || _disposed) return;
    final now = DateTime.now();
    if (!waitingForStatus &&
        ((_lastLights != null && now.difference(_lastLights!).inSeconds >= 7) ||
            (_lastTelemetry != null &&
                now.difference(_lastTelemetry!).inSeconds >= 12))) {
      _gotLights = _gotTelemetry = false;
      waitingForStatus = true;
      _queries = 0;
      _log(_s.syncPairing);
      _requestStatus();
    }
  }

  int _queries = 0;

  // Encrypted writes can be refused while the OS is showing its pairing
  // prompt. Never retry an action. Only query until we see a device report.
  void _requestStatus() {
    if (!waitingForStatus || !isConnected) return;
    if (++_queries > 4) {
      _log(_s.syncTimeout);
      unawaited(_failedConnection(_connectionGeneration, retry: true));
      return;
    }
    unawaited(send(Protocol.query()));
    _queryTimer = Timer(const Duration(seconds: 4), _requestStatus);
  }

  Conn _state = Conn.disconnected;
  Conn get state => _state;
  bool get isConnected => _state == Conn.connected;
  BluetoothDevice? get connectedDevice => isConnected ? _device : null;

  String? get deviceLabel {
    final d = _device;
    if (d == null) return null;
    return d.platformName.isEmpty ? d.remoteId.str : d.platformName;
  }

  String? get deviceId => _device?.remoteId.str;

  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  StreamSubscription<List<int>>? _notifySub;
  Future<void> _writeChain = Future.value();
  int _connectionGeneration = 0;

  void _setState(Conn s) {
    _state = s;
    onState(s);
  }

  void _log(String m) => onLog(m);

  static bool get _needsRuntimePermissions =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> hasPermissions() async {
    if (!_needsRuntimePermissions) return true;
    final scan = await Permission.bluetoothScan.status;
    final connect = await Permission.bluetoothConnect.status;
    final loc = await Permission.location.status;
    return (scan.isGranted || scan.isLimited) &&
        (connect.isGranted || connect.isLimited) &&
        (loc.isGranted || loc.isLimited);
  }

  Future<bool> requestPermissions() async {
    if (!_needsRuntimePermissions) return true;
    final res = await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.location,
    ].request();
    return res.values.every((s) => s.isGranted || s.isLimited);
  }

  Future<BluetoothAdapterState> adapterState() async {
    try {
      final now = FlutterBluePlus.adapterStateNow;
      if (now != BluetoothAdapterState.unknown) return now;
      return await FlutterBluePlus.adapterState
          .firstWhere((s) => s != BluetoothAdapterState.unknown)
          .timeout(const Duration(seconds: 4));
    } catch (_) {
      return BluetoothAdapterState.unknown;
    }
  }

  static String describeAdapter(S s, BluetoothAdapterState st) => switch (st) {
    BluetoothAdapterState.on => s.adapterOn(),
    BluetoothAdapterState.off => s.adapterOff(),
    BluetoothAdapterState.turningOn => s.adapterTurningOn(),
    BluetoothAdapterState.turningOff => s.adapterTurningOff(),
    BluetoothAdapterState.unauthorized => s.adapterUnauthorized(),
    BluetoothAdapterState.unavailable => s.adapterUnavailable(),
    _ => s.adapterUnknown(),
  };

  Future<bool> _ensureReady() async {
    if (await FlutterBluePlus.isSupported == false) {
      _log(_s.bleUnsupported);
      return false;
    }
    if (!await hasPermissions()) {
      if (!await requestPermissions()) {
        _log(_s.blePermissionNeeded);
        return false;
      }
    }
    final st = await adapterState();
    if (st == BluetoothAdapterState.unauthorized) {
      _log(_s.bleUnauthorized);
      return false;
    }
    if (st == BluetoothAdapterState.unavailable) {
      _log(_s.bleUnsupported);
      return false;
    }
    if (st != BluetoothAdapterState.on) {
      _log(_s.bleAdapterOff(describeAdapter(_s, st)));
      return false;
    }
    return true;
  }

  Future<void> startScan({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (!await _ensureReady()) return;

    scanResults.clear();
    onScanUpdate?.call();
    final wasConnected = _state == Conn.connected;
    if (!wasConnected) _setState(Conn.scanning);
    _log(_s.bleScanning);

    await _scanSub?.cancel();
    _scanSub = FlutterBluePlus.scanResults.listen((results) {
      for (final r in results) {
        final i = scanResults.indexWhere(
          (e) => e.device.remoteId == r.device.remoteId,
        );
        if (i >= 0) {
          scanResults[i] = r;
        } else {
          scanResults.add(r);
        }
      }
      if (results.isNotEmpty) onScanUpdate?.call();
    }, onError: (e) => _log(_s.bleScanError(e)));

    try {
      await FlutterBluePlus.startScan(timeout: timeout);
    } catch (e) {
      _log(_s.bleScanFailed(e));
    }

    if (_state == Conn.scanning) {
      _log(
        scanResults.isEmpty
            ? _s.bleNoneFound
            : _s.bleFoundN(scanResults.length),
      );
      _setState(Conn.disconnected);
    }
  }

  Future<void> stopScan() async {
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
    if (_state == Conn.scanning) _setState(Conn.disconnected);
  }

  static bool isSupportedDevice(ScanResult r) {
    if (r.advertisementData.serviceUuids.contains(Guid(Protocol.serviceUuid))) {
      return true;
    }
    final adv = r.advertisementData.advName;
    final plat = r.device.platformName;
    return Protocol.deviceNames.any(
      (n) => adv.startsWith(n) || plat.startsWith(n),
    );
  }

  Future<void> _failedConnection(int generation, {required bool retry}) async {
    if (generation != _connectionGeneration || _disposed) return;
    final old = _device;
    _cleanup();
    final afterCleanup = _connectionGeneration;
    try {
      await old?.disconnect().timeout(const Duration(seconds: 3));
    } catch (_) {}
    if (afterCleanup != _connectionGeneration || _disposed) return;
    _setState(Conn.disconnected);
    if (retry && !_manualDisconnect) _scheduleReconnect();
  }

  Future<void> connectTo(
    BluetoothDevice device, {
    bool automatic = false,
  }) async {
    await stopScan();
    if (automatic && (_state != Conn.disconnected || _manualDisconnect)) return;
    if (_state == Conn.connected || _state == Conn.connecting) {
      await disconnect(silent: true);
    }

    if (_disposed || (automatic && _manualDisconnect)) return;
    _manualDisconnect = false;
    _retryTimer?.cancel();
    _setState(Conn.connecting);
    _device = device;
    final generation = ++_connectionGeneration;
    final name = device.platformName.isEmpty
        ? _s.unknownDevice
        : device.platformName;
    _log(_s.bleConnectingTo(name));

    try {
      await device.connect(timeout: const Duration(seconds: 15));
      if (generation != _connectionGeneration) return;
      try {
        _mtu = await device.requestMtu(247).timeout(const Duration(seconds: 5));
      } catch (_) {
        _mtu = 23;
        _log(_s.bleMtuSkipped);
      }

      final services = await device.discoverServices().timeout(
        const Duration(seconds: 15),
      );

      if (generation != _connectionGeneration) return;
      BluetoothCharacteristic? rx;
      for (final svc in services) {
        for (final c in svc.characteristics) {
          if (c.uuid == Guid(Protocol.rxUuid)) rx = c;
        }
      }
      if (rx == null ||
          (!rx.properties.write && !rx.properties.writeWithoutResponse)) {
        await _failedConnection(generation, retry: automatic);
        _log(_s.bleNoWritable);
        return;
      }
      _rx = rx;

      await _subscribeNotify(services, generation);
      if (generation != _connectionGeneration) return;
      if (!notifyReady) {
        await _failedConnection(generation, retry: automatic);
        return;
      }

      await _connSub?.cancel();
      if (generation != _connectionGeneration) return;
      _connSub = device.connectionState.listen((s) {
        if (generation == _connectionGeneration &&
            s == BluetoothConnectionState.disconnected &&
            _state == Conn.connected) {
          _log(_s.bleLost);
          _cleanup();
          _setState(Conn.disconnected);
          if (!_manualDisconnect) _scheduleReconnect();
        }
      });

      _lastDeviceId = device.remoteId.str;
      _manualDisconnect = false;
      _watchdog = Timer.periodic(
        const Duration(seconds: 2),
        (_) => _watchStatus(),
      );
      onRemember?.call(_lastDeviceId!, name);

      waitingForStatus = true;
      _queries = 0;
      _setState(Conn.connected);
      _log(_s.syncPairing);
      _requestStatus();
    } on TimeoutException {
      if (generation != _connectionGeneration) return;
      await _failedConnection(generation, retry: automatic);
      _log(_s.bleTimeout);
    } catch (e) {
      if (generation != _connectionGeneration) return;
      await _failedConnection(generation, retry: automatic);
      _log(_s.bleConnectFailed(e));
    }
  }

  Future<void> _subscribeNotify(
    List<BluetoothService> services,
    int generation,
  ) async {
    notifyReady = false;
    BluetoothCharacteristic? tx;
    for (final svc in services) {
      for (final c in svc.characteristics) {
        if (c.uuid == Guid(Protocol.txUuid)) tx = c;
      }
    }
    if (tx == null) {
      _log(_s.bleNoNotify);
      return;
    }
    try {
      await _notifySub?.cancel();
      if (generation != _connectionGeneration) return;
      _notifySub = tx.onValueReceived.listen((data) {
        if (generation == _connectionGeneration) _onDeviceData(data);
      });
      await tx.setNotifyValue(true);
      if (generation == _connectionGeneration) notifyReady = true;
    } catch (e) {
      _log(_s.bleNotifyFailed(e));
    }
  }

  final List<int> _rxBuf = [];

  void _onDeviceData(List<int> chunk) {
    _rxBuf.addAll(chunk);
    while (true) {
      final start = _rxBuf.indexOf(Protocol.magic);
      if (start < 0) {
        _rxBuf.clear();
        return;
      }
      if (start > 0) _rxBuf.removeRange(0, start);
      if (_rxBuf.length < 4) return;
      final op = _rxBuf[1];
      final len = (_rxBuf[2] << 8) | _rxBuf[3];
      if (len > 4096) {
        _rxBuf.removeAt(0);
        continue;
      }
      if (_rxBuf.length < 4 + len) return;
      final payload = _rxBuf.sublist(4, 4 + len);
      _rxBuf.removeRange(0, 4 + len);
      if (op == Protocol.opTelemetry &&
          TelemetryPacket.parse(payload) != null) {
        if (_state != Conn.connected) continue;
        _gotTelemetry = true;
        _lastTelemetry = DateTime.now();
      } else if (op == Protocol.opStatus &&
          payload.length >= 9 &&
          payload[3] <= 100) {
        if (_state != Conn.connected) continue;
        _gotLights = true;
        _lastLights = DateTime.now();
        if (payload[4] != Protocol.fwVersionKnob) _gotTelemetry = true;
      }
      final motor =
          op == Protocol.opMotorStatus &&
          MotorStatusPacket.parse(payload) != null;
      if (waitingForStatus && ((_gotTelemetry && _gotLights) || motor)) {
        _retry = 0;
        _queryTimer?.cancel();
        waitingForStatus = false;
        _log(_s.bleConnected);
      }
      onDeviceMessage?.call(op, payload);
    }
  }

  void _scheduleReconnect() {
    if (_disposed ||
        _manualDisconnect ||
        !autoReconnect ||
        _lastDeviceId == null) {
      return;
    }
    _retryTimer?.cancel();
    const backoff = [2, 4, 8, 15, 30];
    final delay =
        backoff[_retry < backoff.length ? _retry : backoff.length - 1];
    _retry++;
    _log(_s.bleRetryIn(delay));
    _retryTimer = Timer(Duration(seconds: delay), () {
      if (_state == Conn.disconnected) reconnectLast();
    });
  }

  Future<void> reconnectLast() async {
    final id = _lastDeviceId;
    if (_disposed || id == null || _state != Conn.disconnected) return;
    final generation = _connectionGeneration;
    try {
      final ready = await _ensureReady();
      if (_disposed ||
          generation != _connectionGeneration ||
          _manualDisconnect ||
          _state != Conn.disconnected) {
        return;
      }
      if (!ready) {
        if (await hasPermissions()) _scheduleReconnect();
        return;
      }
      await connectTo(BluetoothDevice.fromId(id), automatic: true);
    } catch (e) {
      _log(_s.bleRetryFailed(e));
      _scheduleReconnect();
    }
  }

  Future<void> tryAutoConnect(String? savedId) async {
    if (savedId == null || savedId.isEmpty) return;
    _lastDeviceId = savedId;
    _log(_s.bleAutoConnecting);
    await reconnectLast();
  }

  Future<void> send(Uint8List msg, {bool reportErrors = false}) {
    if (_state != Conn.connected || _rx == null) {
      return reportErrors
          ? Future.error(StateError('BLE is disconnected'))
          : Future.value();
    }
    final generation = _connectionGeneration;
    final write = _writeChain.then((_) => _write(msg, generation));
    _writeChain = write.catchError((e) {
      _log(_s.bleSendFailed(e));
    });
    return reportErrors ? write : _writeChain;
  }

  Future<void> _write(Uint8List msg, int generation) async {
    final c = _rx;
    if (c == null || !isConnected || generation != _connectionGeneration) {
      throw StateError('BLE connection changed before write');
    }
    final noResp = !c.properties.write && c.properties.writeWithoutResponse;
    final chunk = (_mtu - 3).clamp(20, 512);
    var i = 0;
    while (i < msg.length) {
      if (!isConnected || generation != _connectionGeneration) {
        throw StateError('BLE connection changed during write');
      }
      final end = (i + chunk < msg.length) ? i + chunk : msg.length;
      await c.write(msg.sublist(i, end), withoutResponse: noResp);
      i = end;
    }
  }

  Future<void> disconnect({bool silent = false}) async {
    _manualDisconnect = true;
    _connectionGeneration++;
    _retryTimer?.cancel();
    _retryTimer = null;
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
    try {
      await _device?.disconnect();
    } catch (_) {}
    _cleanup();
    _setState(Conn.disconnected);
    if (!silent) _log(_s.bleLost);
  }

  void _cleanup() {
    _connectionGeneration++;
    _watchdog?.cancel();
    _lastLights = _lastTelemetry = null;
    _gotTelemetry = _gotLights = false;
    _queryTimer?.cancel();
    waitingForStatus = false;
    _scanSub?.cancel();
    _scanSub = null;
    _connSub?.cancel();
    _connSub = null;
    _notifySub?.cancel();
    _notifySub = null;
    _rxBuf.clear();
    _rx = null;
    _device = null;
    _mtu = 23;
    notifyReady = false;
  }

  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _cleanup();
  }
}
