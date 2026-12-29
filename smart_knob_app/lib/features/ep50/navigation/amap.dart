import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../../../ble/protocol.dart';

// Provider-neutral input for the licensed AMap adapter. No background scraping.
class NavigationBridge {
  static const licensed = false;
  static Uint8List frame({
    required int trip,
    required int sequence,
    required int turn,
    required int meters,
    required String road,
  }) {
    final text = utf8.encode(road);
    if (trip <= 0 ||
        trip > 0xffffffff ||
        sequence <= 0 ||
        sequence > 0xffffffff ||
        turn < 0 ||
        turn > 6 ||
        meters < 0 ||
        meters > 1000000 ||
        text.length > 96 ||
        text.any((c) => c < 32)) {
      throw ArgumentError('navigation');
    }
    final b = ByteData(13)
      ..setUint32(0, trip)
      ..setUint32(4, sequence)
      ..setUint8(8, turn)
      ..setUint32(9, meters);
    return Protocol.frame(0x58, [...b.buffer.asUint8List(), ...text]);
  }
}

// Boundary for an approved native adapter. It must deliver a fresh maneuver or
// stop frame, never the entire route or a phone location. No timers replay old turns.
class NavigationRelay {
  NavigationRelay(this.send);
  final Future<void> Function(Uint8List) send;
  static const _channel = EventChannel('com.auroraspotlight.knob/ep50/amap');
  StreamSubscription<dynamic>? _sub;
  int _generation = 0;
  int? _trip;
  int _sequence = 0;
  bool _sending = false;
  Uint8List? _latest;
  DateTime? _received;
  void close() {
    _generation++;
    final sub = _sub;
    _sub = null;
    if (sub != null) unawaited(sub.cancel().catchError((Object _) {}));
    _trip = null;
    _sequence = 0;
    _latest = null;
    _sending = false;
  }

  void enable(bool ready) {
    if (!ready || !NavigationBridge.licensed) {
      if (_sub != null) close();
      return;
    }
    if (_sub != null) return;
    final generation = ++_generation;
    _sub = _channel.receiveBroadcastStream().listen(
      (dynamic e) {
        if (generation != _generation || e is! Map) return;
        try {
          final trip = e['trip'] as int, seq = e['sequence'] as int;
          if (trip == _trip && seq <= _sequence) return;
          _latest = NavigationBridge.frame(
            trip: trip,
            sequence: seq,
            turn: e['turn'] as int,
            meters: e['meters'] as int,
            road: e['road'] as String,
          );
          _received = DateTime.now();
          _trip = trip;
          _sequence = seq;
          if (!_sending) unawaited(_flush(generation));
        } on Object {
          return;
        }
      },
      onError: (Object _) {
        if (generation == _generation) close();
      },
      onDone: () {
        if (generation == _generation) close();
      },
    );
  }

  Future<void> _flush(int generation) async {
    _sending = true;
    try {
      while (generation == _generation && _latest != null) {
        final frame = _latest!;
        _latest = null;
        if (DateTime.now().difference(_received!).inMilliseconds.abs() > 1500) {
          continue;
        }
        await send(frame);
      }
    } on Object {
      if (generation == _generation) close();
    } finally {
      if (generation == _generation) _sending = false;
    }
  }
}
