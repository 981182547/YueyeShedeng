import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../ble/protocol.dart';

/// The native layer sends only mean-sea-level height and fix quality, never coordinates.
class AltitudeFix {
  const AltitudeFix(this.metres, this.time);
  final int metres;
  final int time;
  static AltitudeFix? parse(Object? value, int now) {
    if (value is! Map) return null;
    final m = value['m'], error = value['accuracy'], time = value['time'];
    if (m is! num ||
        !m.isFinite ||
        m < -500 ||
        m > 10000 ||
        error is! num ||
        !error.isFinite ||
        error <= 0 ||
        error > 30 ||
        time is! int ||
        time > now + 1000 ||
        now - time > 5000) {
      return null;
    }
    return AltitudeFix(m.round(), time);
  }
}

class LiveAltitude with WidgetsBindingObserver {
  LiveAltitude(
    this.write,
    this.changed, {
    Stream<dynamic> Function()? source,
    int Function()? now,
  }) : _source = source ?? (() => _channel.receiveBroadcastStream()),
       _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);
  static const _channel = EventChannel('com.auroraspotlight.knob/altitude');
  final Stream<dynamic> Function() _source;
  final int Function() _now;
  final Future<void> Function(Uint8List) write;
  final VoidCallback changed;
  StreamSubscription<dynamic>? _stream;
  Timer? _timer;
  int _generation = 0;
  int? _lastTime, _lastSent;
  final _window = <int>[];
  String? device;
  bool enabled = false;
  int? metres;
  String? issue;
  void attach(String? id, bool optedIn) {
    if (id == device && enabled == (id != null && optedIn)) return;
    if (id == device && !optedIn && metres != null) unawaited(_send(null, 0));
    reset();
    device = id;
    if (id != null && optedIn) {
      enabled = true;
      WidgetsBinding.instance.addObserver(this);
      final state = WidgetsBinding.instance.lifecycleState;
      if (state == null || state == AppLifecycleState.resumed) _start();
    }
  }

  void reset() {
    if (enabled) WidgetsBinding.instance.removeObserver(this);
    _stop();
    device = null;
    enabled = false;
    issue = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!enabled) return;
    if (state == AppLifecycleState.resumed) {
      _start();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      if (metres != null) unawaited(_send(null, 0));
      _stop();
    }
    changed();
  }

  void _stop() {
    ++_generation;
    final previous = _stream;
    _stream = null;
    if (previous != null) {
      unawaited(previous.cancel().catchError((Object _) {}));
    }
    _clear();
  }

  void _clear() {
    _timer?.cancel();
    _window.clear();
    metres = _lastSent = _lastTime = null;
  }

  Future<void> _send(int? value, int seconds) async {
    final generation = _generation;
    try {
      await write(Protocol.altitude(value, seconds));
    } catch (_) {
      if (generation == _generation && value != null) {
        issue = 'link';
        changed();
      }
    }
  }

  void _start() {
    if (!enabled || _stream != null) return;
    final generation = ++_generation;
    issue = null;
    _timer = Timer(const Duration(seconds: 25), () {
      if (generation != _generation || metres != null) return;
      issue = 'weak';
      changed();
    });
    _stream = _source().listen(
      (data) {
        if (generation != _generation) return;
        final now = _now();
        final sample = AltitudeFix.parse(data, now);
        if (sample == null || (_lastTime != null && sample.time <= _lastTime!)) {
          return;
        }
        if (_lastTime != null && sample.time - _lastTime! > 6000) {
          _window.clear();
        }
        _lastTime = sample.time;
        _window.add(sample.metres);
        if (_window.length > 3) _window.removeAt(0);
        if (_lastSent != null && now - _lastSent! < 3000 && now >= _lastSent!) {
          return;
        }
        _lastSent = now;
        final sorted = [..._window]..sort();
        metres = sorted.length == 3 ? sorted[1] : sample.metres;
        issue = null;
        final seconds = ((15000 - now + sample.time) ~/ 1000)
            .clamp(1, 15)
            .toInt();
        _timer?.cancel();
        _timer = Timer(Duration(seconds: seconds), () {
          if (generation != _generation) return;
          _clear();
          issue = 'weak';
          changed();
        });
        unawaited(_send(metres, seconds));
        changed();
      },
      onError: (Object e) {
        if (generation != _generation) return;
        if (metres != null) unawaited(_send(null, 0));
        _clear();
        issue = e is PlatformException ? e.code : 'unavailable';
        changed();
      },
    );
  }
}
