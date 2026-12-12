import 'dart:async';
import 'dart:convert';
import 'dart:math';

import '../ble/protocol.dart';

/// Applied settings arrive from the display and audio drivers. Ignore older
/// samples during a drag or while waiting for the final value to be applied.
class Instrument {
  final Future<void> Function(List<int>) write;
  final void Function() changed;
  final void Function(String) feedback;
  final Map<int, int> _applied = {};
  final Map<int, int> _pending = {};
  final Map<int, Timer> _timeouts = {};
  final Map<int, int> _writes = {};
  int _serial = 0;
  Timer? _levelTimeout;
  int? _request;
  bool? calibrated;
  bool settingsOk = true;
  int? _localOperation;
  bool supported = false;
  bool sampling = false;
  bool get busy => sampling || _request != null;
  String result = '';
  int? value(int channel) => _pending[channel] ?? _applied[channel];
  bool pending(int channel) => _pending.containsKey(channel);
  Instrument({
    required this.write,
    required this.changed,
    required this.feedback,
  });

  void reset({bool demo = false}) {
    for (final timer in _timeouts.values) {
      timer.cancel();
    }
    _timeouts.clear();
    _pending.clear();
    _writes.clear();
    _applied.clear();
    _levelTimeout?.cancel();
    _request = null;
    calibrated = null;
    settingsOk = true;
    _localOperation = null;
    supported = demo;
    sampling = false;
    result = '';
    if (demo) _applied.addAll({1: 80, 2: 45});
  }

  void adjust(int channel, int amount, {required bool demo}) {
    if (!supported || !_applied.containsKey(channel)) return;
    final v = amount.clamp(channel == 1 ? 5 : 0, 100);
    if (demo) {
      _applied[channel] = v;
      changed();
      return;
    }
    _timeouts.remove(channel)?.cancel();
    _pending[channel] = v;
    final id = _writes[channel] = ++_serial;
    void revert() {
      if (_writes[channel] != id) return;
      _finish(channel);
      feedback('adjustment');
      changed();
    }

    _timeouts[channel] = Timer(const Duration(seconds: 3), revert);
    changed();
    unawaited(write(Protocol.adjust(channel, v)).catchError((_) => revert()));
  }

  void _finish(int channel) {
    _writes.remove(channel);
    _pending.remove(channel);
    _timeouts.remove(channel)?.cancel();
  }

  void level() {
    if (!supported || busy) return;
    final id = _request = 1 + Random.secure().nextInt(0x7ffffffe);
    result = 'sampling';
    _levelTimeout = Timer(const Duration(seconds: 5), () {
      if (_request == id) _complete('timeout');
    });
    changed();
    unawaited(
      write(Protocol.calibrateImu(id)).catchError((_) {
        if (_request == id) _complete('failed');
      }),
    );
  }

  void rejectBusy(int request) {
    if (_request == request) _complete('busy');
  }

  void _complete(String outcome) {
    _levelTimeout?.cancel();
    _request = null;
    sampling = false;
    result = outcome;
    feedback(outcome);
    changed();
  }

  ({double? roll, double? pitch})? receive(List<int> payload) {
    final Object? raw;
    try {
      raw = jsonDecode(utf8.decode(payload));
    } on FormatException {
      return null;
    }
    if (raw is! Map<String, dynamic> || raw['imu'] is! bool) return null;
    final roll = raw['roll'], pitch = raw['pitch'];
    final valid = raw['imu'] == true;
    if (valid &&
        (roll is! num ||
            pitch is! num ||
            !roll.isFinite ||
            !pitch.isFinite ||
            roll.abs() > 180 ||
            pitch.abs() > 90)) {
      return null;
    }
    supported = true;
    if (raw['cal'] is bool) calibrated = raw['cal'] as bool;
    if (raw['prefs'] is bool) settingsOk = raw['prefs'] as bool;
    for (final entry in const {1: 'scr', 2: 'vol'}.entries) {
      final c = entry.key;
      final v = raw[entry.value];
      if (v is! int || v < (c == 1 ? 5 : 0) || v > 100) continue;
      _applied[c] = v;
      if (_pending[c] == v) _finish(c);
    }
    final status = raw['level'];
    final id = raw['req'];
    if (id is int &&
        id > 0 &&
        status is String &&
        const {
          'sampling',
          'saved',
          'moving',
          'missing',
          'write_failed',
        }.contains(status)) {
      if (_request == id) {
        if (status != 'sampling') _complete(status);
      } else if (_request == null && id == 0xffffffff) {
        final seq = raw['seq'];
        final fresh = seq is int && seq != _localOperation;
        if (fresh || sampling || (seq == null && status == 'sampling')) {
          if (seq is int) _localOperation = seq;
          result = status;
          if (status == 'sampling') {
            if (!sampling || fresh) {
              _levelTimeout?.cancel();
              _levelTimeout = Timer(const Duration(seconds: 5), () {
                if (sampling && _request == null) _complete('timeout');
              });
            }
            sampling = true;
          } else {
            _levelTimeout?.cancel();
            sampling = false;
          }
        }
      }
    }
    return (
      roll: valid ? (roll as num).toDouble() : null,
      pitch: valid ? (pitch as num).toDouble() : null,
    );
  }
}
