import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../../ble/protocol.dart';
import 'navigation/amap.dart';

typedef Writer = Future<void> Function(Uint8List);
List<int> _word(int value) =>
    (ByteData(4)..setUint32(0, value)).buffer.asUint8List();
int crc32(List<int> bytes) {
  var value = 0xffffffff;
  for (final byte in bytes) {
    value ^= byte;
    for (var i = 0; i < 8; i++) {
      value = (value >>> 1) ^ ((value & 1) != 0 ? 0xedb88320 : 0);
    }
  }
  return value ^ 0xffffffff;
}

class Ep50Rejection implements Exception {
  const Ep50Rejection(this.status);
  final int status;
}

class Ep50Controller {
  Ep50Controller(this._send, this._changed);
  final Writer _send;
  late final _navigation = NavigationRelay(_send);
  final void Function() _changed;
  String? device;
  bool get active => device != null;
  int selected = 0,
      slots = 0,
      style = 0,
      heading = -1,
      mag = 0,
      calibration = 0;
  DateTime? _compassTime;
  Timer? _expiry;
  int? get freshHeading {
    final age = _compassTime;
    if (mag != 4 ||
        heading < 0 ||
        age == null ||
        DateTime.now().difference(age).inMilliseconds.abs() > 1500) {
      return null;
    }
    return heading;
  }

  void compass(Map data) {
    final status = data['mag'],
        angle = data['heading'],
        p = data['mag_progress'];
    if (!active || status is! int || status < 0 || status > 5) return;
    mag = status;
    heading = mag == 4 && angle is int && angle >= 0 && angle < 360
        ? angle
        : -1;
    if (mag == 4 && heading < 0) mag = 3;
    calibration = p is int && p >= 0 && p <= 100 ? p : 0;
    _compassTime = DateTime.now();
    _expiry?.cancel();
    if (mag == 4) {
      _expiry = Timer(const Duration(milliseconds: 1501), () {
        _compassTime = null;
        _changed();
      });
    }
  }

  int _session = 0, _op = 0, _id = 0, _next = 0;
  int get session => _session;
  DateTime? _clockSync;
  Completer<int>? _pending;
  double? progress;
  bool committing = false, paused = false, _cancelled = false, busy = false;
  bool get uploading => progress != null;
  void reset() {
    ++_session;
    _navigation.close();
    device = null;
    _expiry?.cancel();
    _compassTime = null;
    _clockSync = null;
    final ack = _pending;
    _pending = null;
    if (ack != null && !ack.isCompleted) ack.complete(-1);
    busy = committing = paused = _cancelled = false;
    progress = null;
    selected = slots = style = mag = calibration = 0;
    heading = -1;
  }

  static bool matches(Map packet) =>
      packet['profile_v'] == 1 &&
      packet['model'] == 'ep50' &&
      packet['wall_v'] == 1 &&
      packet['auth_version'] == 1 &&
      packet['kfw'] is String &&
      (packet['kfw'] as String).startsWith('ep50-') &&
      packet['did'] is String &&
      RegExp(r'^(?:[0-9a-f]{2}:){5}[0-9a-f]{2}$').hasMatch(packet['did']);
  void telemetry(Map raw) {
    if (!matches(raw)) {
      if (active) reset();
      return;
    }
    if (device != raw['did'] || (busy && raw['local_authorized'] == false)) {
      reset();
    }
    device = raw['did'] as String;
    int value(String key, int min, int max, int fallback) {
      final v = raw[key];
      return v is int && v >= min && v <= max ? v : fallback;
    }

    selected = value('wall', 0, 5, 0);
    slots = value('slots', 0, 7, 0);
    style = value('style', 0, 3, 0);
    compass(raw);
    _navigation.enable(
      raw['local_authorized'] == true && raw['navigation'] == true,
    );
    if (raw['local_authorized'] != true) {
      _clockSync = null;
      return;
    }
    final now = DateTime.now();
    if (_clockSync == null ||
        now.difference(_clockSync!).inMinutes.abs() >= 10) {
      _clockSync = now;
      final generation = _session;
      unawaited(
        _send(Protocol.frame(0x50, [now.hour, now.minute, now.second]))
            .catchError((Object e) {
              if (generation == _session) _clockSync = null;
            }),
      );
    }
  }

  void ack(List<int> data) {
    final wait = _pending;
    if (wait == null ||
        wait.isCompleted ||
        data.length != 10 ||
        data[0] != _op) {
      return;
    }
    final b = ByteData.sublistView(Uint8List.fromList(data));
    if (b.getUint32(2) != _id) return;
    if (data[1] == 0 && _op == 0x54 && b.getUint32(6) != _next) return;
    wait.complete(data[1]);
  }

  Future<void> _request(
    int epoch,
    int op,
    List<int> bytes, {
    int next = 0,
  }) async {
    if (!active || epoch != _session) throw StateError('disconnected');
    _op = op;
    _next = next;
    final waiter = _pending = Completer<int>();
    try {
      await _send(Protocol.frame(op, [..._word(_id), ...bytes]));
      final result = await waiter.future.timeout(
        Duration(seconds: op == 0x55 ? 12 : 5),
      );
      if (result < 0 || epoch != _session) throw StateError('disconnected');
      if (result != 0) throw Ep50Rejection(result);
    } finally {
      if (_pending == waiter) _pending = null;
    }
  }

  Future<void> _run(Future<void> Function(int) body) async {
    if (!active || busy) throw StateError('busy');
    final epoch = _session;
    _id = Random.secure().nextInt(0x7ffffffe) + 1;
    busy = true;
    _cancelled = false;
    _changed();
    try {
      await body(epoch);
    } finally {
      if (_session == epoch) {
        busy = committing = paused = false;
        progress = null;
        _changed();
      }
    }
  }

  Future<void> select(int id, {bool delete = false}) => _run((e) async {
    if (id < 0 || id > 5 || (delete && id < 3)) throw ArgumentError('slot');
    await _request(e, 0x52, [id, delete ? 1 : 0]);
    if (e != _session) return;
    if (delete) {
      slots &= ~(1 << (id - 3));
      if (selected == id) selected = 0;
    } else {
      selected = id;
    }
  });
  Future<void> layout(int value) => _run((e) async {
    await _request(e, 0x57, [value]);
    if (e == _session) style = value;
  });
  Future<void> calibrate(int action, [int reference = 0]) =>
      _run((e) => _request(e, 0x5a, [action, reference >> 8, reference & 255]));
  void pause() {
    if (!uploading || committing || _cancelled) return;
    paused = !paused;
    _changed();
  }

  void cancel() {
    if (!uploading || committing) return;
    _cancelled = true;
    paused = false;
    _changed();
  }

  Future<bool> upload(Uint8List jpeg, int slot) async {
    bool committed = false;
    await _run((epoch) async {
      if (slot < 3 || slot > 5 || jpeg.isEmpty || jpeg.length > 196608) {
        throw ArgumentError('jpeg');
      }
      progress = 0;
      _changed();
      await _request(epoch, 0x53, [
        slot,
        ..._word(jpeg.length),
        ..._word(crc32(jpeg)),
      ]);
      var pos = 0;
      while (true) {
        // The device discards an idle transfer after 120 seconds.
        if (paused) {
          final until = DateTime.now().add(const Duration(seconds: 110));
          while (paused && epoch == _session) {
            await Future<void>.delayed(const Duration(milliseconds: 120));
            if (epoch == _session &&
                !_cancelled &&
                !DateTime.now().isBefore(until)) {
              await _request(epoch, 0x55, [0]);
              throw const Ep50Rejection(2);
            }
          }
        }
        if (epoch != _session) throw StateError('disconnected');
        if (_cancelled) {
          await _request(epoch, 0x55, [0]);
          return;
        }
        if (pos == jpeg.length) break;
        final end = min(jpeg.length, pos + 1024);
        final bytes = [..._word(pos), ...jpeg.sublist(pos, end)];
        try {
          await _request(epoch, 0x54, bytes, next: end);
        } on TimeoutException {
          await _request(epoch, 0x54, bytes, next: end);
        }
        pos = end;
        progress = pos / jpeg.length;
        _changed();
      }
      committing = true;
      _changed();
      await _request(epoch, 0x55, [1]);
      if (epoch != _session) throw StateError('disconnected');
      selected = slot;
      slots |= 1 << (slot - 3);
      committed = true;
    });
    return committed;
  }
}
