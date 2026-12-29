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
  int _handshakeFailures = 0;
  bool _remembered = false;
  int _scanEpoch = 0;
  bool _scanning = false;
  bool _resumeAfterScan = false;
  Future<void> _closing = Future.value();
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
      unawaited(_failedConnection(_connectionGeneration, _s.syncTimeout));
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
    if (d.platformName.isNotEmpty) return d.platformName;
    return d.advName.isNotEmpty ? d.advName : null;
  }

  String? get deviceId => _device?.remoteId.str;

  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  StreamSubscription<List<int>>? _notifySub;
  Future<void> _writeChain = Future.value();
  int _connectionGeneration = 0;
  int _altitudeRevision = 0;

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
    if (_disposed || _scanning) return;
    final scan = ++_scanEpoch;
    _scanning = true;
    _resumeAfterScan = _retryTimer?.isActive == true;
    _retryTimer?.cancel();
    try {
      if (!await _ensureReady() || scan != _scanEpoch) return;
      scanResults.clear();
      onScanUpdate?.call();
      if (_state == Conn.disconnected) _setState(Conn.scanning);
      if (_state == Conn.scanning) _log(_s.bleScanning);
      _scanSub = FlutterBluePlus.onScanResults.listen(
        (results) {
          if (scan != _scanEpoch) return;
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
        },
        onError: (Object e) {
          if (scan == _scanEpoch) _log(_s.bleScanError(e));
        },
      );
      await FlutterBluePlus.startScan(timeout: timeout);
      if (scan != _scanEpoch) return;
      await FlutterBluePlus.isScanning.firstWhere((active) => !active);
      if (scan == _scanEpoch && _state == Conn.scanning) {
        _log(
          scanResults.isEmpty
              ? _s.bleNoneFound
              : _s.bleFoundN(scanResults.length),
        );
      }
    } catch (e) {
      if (scan == _scanEpoch) _log(_s.bleScanFailed(e));
    } finally {
      if (scan == _scanEpoch) _finishScan();
    }
  }

  void _finishScan() {
    ++_scanEpoch;
    _scanning = false;
    _scanSub?.cancel();
    _scanSub = null;
    if (!_disposed && _state == Conn.scanning) _setState(Conn.disconnected);
    if (_resumeAfterScan && _state == Conn.disconnected) _scheduleReconnect();
    _resumeAfterScan = false;
  }

  Future<void> stopScan() async {
    if (!_scanning) return;
    _finishScan();
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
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

  // A late disconnect from the previous attempt must finish before a new
  // connection can use the same native peripheral.
  Future<void> _close(BluetoothDevice? device) {
    if (device == null) return _closing;
    return _closing = _closing.then((_) async {
      try {
        await device.disconnect(queue: false, timeout: 5);
      } catch (_) {}
    });
  }

  Future<void> _failedConnection(
    int generation,
    String reason, {
    bool retry = true,
  }) async {
    if (generation != _connectionGeneration || _disposed) return;
    final old = _device;
    _cleanup();
    final closingGeneration = _connectionGeneration;
    await _close(old);
    if (closingGeneration != _connectionGeneration || _disposed) return;
    _setState(Conn.disconnected);
    if (retry && ++_handshakeFailures <= 2) {
      _scheduleReconnect(reason);
    } else {
      _log(reason);
    }
  }

  Future<void> connectTo(
    BluetoothDevice device, {
    bool automatic = false,
  }) async {
    if (_disposed ||
        (automatic &&
            (_scanning || _state != Conn.disconnected || _manualDisconnect))) {
      return;
    }
    if (_device?.remoteId == device.remoteId &&
        (_state == Conn.connecting || isConnected)) {
      await stopScan();
      return;
    }

    // Claim this attempt before the first await, including when a scan or
    // saved-device reconnect is still waiting on the OS.
    _manualDisconnect = false;
    _retryTimer?.cancel();
    _resumeAfterScan = false;
    if (!automatic) {
      _retry = _handshakeFailures = 0;
    }
    final old = _device;
    _cleanup();
    final generation = _connectionGeneration;
    _device = device;
    _lastDeviceId = device.remoteId.str;
    _setState(Conn.connecting);
    _log(_s.bleConnectingTo(deviceLabel ?? _s.unknownDevice));
    final closing = _close(old);
    await stopScan();
    await closing;
    if (generation != _connectionGeneration) return;

    bool linkLost = false;
    bool current() {
      if (generation != _connectionGeneration) return false;
      if (linkLost || !device.isConnected) throw StateError('BLE link lost');
      return true;
    }

    var stage = _s.bleLinkStage;
    try {
      await device.connect(timeout: const Duration(seconds: 15), mtu: null);
      if (!current()) return;
      _connSub = device.connectionState.listen((s) {
        if (generation != _connectionGeneration ||
            s != BluetoothConnectionState.disconnected) {
          return;
        }
        linkLost = true;
        if (_state == Conn.connected) {
          final pending = !_remembered;
          _cleanup();
          _setState(Conn.disconnected);
          if (pending && ++_handshakeFailures > 2) {
            _log(_s.syncTimeout);
          } else {
            _scheduleReconnect(_s.bleLost);
          }
        }
      });
      stage = _s.bleServiceStage;
      if (_needsRuntimePermissions) {
        try {
          _mtu = await device.requestMtu(247, timeout: 5);
        } catch (_) {
          if (!current()) return;
          _mtu = device.mtuNow;
        }
      }
      if (!current()) return;
      final services = await device.discoverServices(timeout: 15);
      if (!current()) return;
      if (!_needsRuntimePermissions) _mtu = device.mtuNow;
      BluetoothCharacteristic? rx;
      BluetoothCharacteristic? tx;
      for (final svc in services) {
        if (svc.uuid != Guid(Protocol.serviceUuid)) continue;
        for (final c in svc.characteristics) {
          if (c.uuid == Guid(Protocol.rxUuid)) rx = c;
          if (c.uuid == Guid(Protocol.txUuid)) tx = c;
        }
      }
      if (rx == null ||
          (!rx.properties.write && !rx.properties.writeWithoutResponse)) {
        await _failedConnection(generation, _s.bleNoWritable, retry: false);
        return;
      }
      if (tx == null || (!tx.properties.notify && !tx.properties.indicate)) {
        await _failedConnection(generation, _s.bleNoNotify, retry: false);
        return;
      }
      _rx = rx;
      stage = _s.bleNotifyStage;
      _notifySub = tx.onValueReceived.listen((data) {
        if (generation == _connectionGeneration && isConnected) {
          _onDeviceData(data);
        }
      });
      await tx.setNotifyValue(true);
      if (!current()) return;
      notifyReady = true;
      _watchdog = Timer.periodic(
        const Duration(seconds: 2),
        (_) => _watchStatus(),
      );
      waitingForStatus = true;
      _queries = 0;
      _setState(Conn.connected);
      _log(_s.syncPairing);
      _requestStatus();
    } catch (e) {
      if (generation != _connectionGeneration) return;
      debugPrint('BLE $stage: $e');
      final code = device.disconnectReason?.code;
      await _failedConnection(
        generation,
        e is TimeoutException ? _s.bleTimeout : _s.bleStageFailed(stage, code),
      );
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
        _retry = _handshakeFailures = 0;
        if (!_remembered) {
          _remembered = true;
          onRemember?.call(
            _lastDeviceId!,
            deviceLabel ?? (motor ? 'Aurora-Camp' : 'Aurora-Knob'),
          );
        }
        _queryTimer?.cancel();
        waitingForStatus = false;
        _log(_s.bleConnected);
      }
      onDeviceMessage?.call(op, payload);
    }
  }

  void _scheduleReconnect([String? reason]) {
    if (reason != null) _log(reason);
    if (_disposed ||
        _manualDisconnect ||
        !autoReconnect ||
        _lastDeviceId == null) {
      return;
    }
    if (_scanning) {
      _resumeAfterScan = true;
      return;
    }
    _retryTimer?.cancel();
    const backoff = [2, 4, 8, 15, 30];
    final delay =
        backoff[_retry < backoff.length ? _retry : backoff.length - 1];
    _retry++;
    final retry = _s.bleRetryIn(delay);
    _log(reason == null ? retry : '$reason · $retry');
    _retryTimer = Timer(Duration(seconds: delay), () {
      if (_state == Conn.disconnected) reconnectLast();
    });
  }

  Future<void> reconnectLast() async {
    final id = _lastDeviceId;
    if (_disposed ||
        id == null ||
        _state != Conn.disconnected ||
        _manualDisconnect ||
        _scanning) {
      return;
    }
    final generation = _connectionGeneration;
    final scan = _scanEpoch;
    try {
      final ready = await _ensureReady();
      if (_disposed ||
          generation != _connectionGeneration ||
          scan != _scanEpoch ||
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
      if (generation != _connectionGeneration || scan != _scanEpoch) return;
      _log(_s.bleRetryFailed(e));
      _scheduleReconnect();
    }
  }

  Future<void> tryAutoConnect(String? savedId) async {
    if (savedId == null ||
        savedId.isEmpty ||
        _state != Conn.disconnected ||
        _scanning ||
        _disposed) {
      return;
    }
    _manualDisconnect = false;
    _retryTimer?.cancel();
    _retry = _handshakeFailures = 0;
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
    // Long wallpaper writes must not replay a queue of old positions.
    final isAltitude = msg.length > 1 && msg[1] == Protocol.opAltitude;
    final revision = isAltitude ? ++_altitudeRevision : 0;
    final watch = isAltitude ? (Stopwatch()..start()) : null;
    final write = _writeChain.then<void>((_) async {
      if (watch == null) return _write(msg, generation);
      if (revision != _altitudeRevision) return;
      final fresh = Protocol.pendingAltitude(msg, watch.elapsedMilliseconds);
      if (fresh != null) await _write(fresh, generation);
    });
    _writeChain = write.catchError((e) {
      if (generation == _connectionGeneration) _log(_s.bleSendFailed(e));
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
    _retryTimer?.cancel();
    _retryTimer = null;
    _resumeAfterScan = false;
    final closing = _close(_device);
    _cleanup();
    final generation = _connectionGeneration;
    _setState(Conn.disconnected);
    await stopScan();
    await closing;
    if (generation != _connectionGeneration) return;
    if (!silent) _log(_s.bleLost);
  }

  void _cleanup() {
    _connectionGeneration++;
    _watchdog?.cancel();
    _lastLights = _lastTelemetry = null;
    _gotTelemetry = _gotLights = false;
    _queryTimer?.cancel();
    waitingForStatus = false;
    _writeChain = Future.value();
    _remembered = false;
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
    _resumeAfterScan = false;
    unawaited(stopScan());
    _retryTimer?.cancel();
    _cleanup();
  }
}
