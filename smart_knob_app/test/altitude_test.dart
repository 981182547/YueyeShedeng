import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_knob_app/ble/protocol.dart';
import 'package:smart_knob_app/features/altitude/live_altitude.dart';

void main() {
  test('MSL altitude rejects stale, invalid and inaccurate fixes', () {
    AltitudeFix? parse(num m, {int time = 20000, num accuracy = 5}) =>
        AltitudeFix.parse({'m': m, 'time': time, 'accuracy': accuracy}, 20000);
    expect(parse(0)?.metres, 0);
    expect(parse(-420.9)?.metres, -421);
    expect(parse(501.6, accuracy: 30)?.metres, 502);
    expect(parse(501, accuracy: 31), isNull);
    expect(parse(10, accuracy: 0), isNull);
    expect(parse(double.nan), isNull);
    expect(parse(10001), isNull);
    expect(parse(-501), isNull);
    expect(parse(500, time: 14999), isNull);
    expect(parse(500, time: 21001), isNull);
    expect(AltitudeFix.parse(null, 20000), isNull);
  });

  test('BLE frame contains only format, TTL and signed metres', () {
    expect(Protocol.altitude(523, 15), [165, 96, 0, 4, 1, 15, 2, 11]);
    expect(Protocol.altitude(-420, 13), [165, 96, 0, 4, 1, 13, 254, 92]);
    expect(Protocol.altitude(0, 15), [165, 96, 0, 4, 1, 15, 0, 0]);
    expect(Protocol.altitude(null, 0), [165, 96, 0, 4, 1, 0, 0, 0]);
    expect(() => Protocol.altitude(0, 0), throwsArgumentError);
    expect(() => Protocol.altitude(30, 16), throwsArgumentError);
    expect(() => Protocol.altitude(-501, 10), throwsArgumentError);
  });

  test(
    'a long BLE queue reduces expiry and never resurrects stale altitude',
    () {
      final frame = Protocol.altitude(505, 12);
      expect(Protocol.pendingAltitude(frame, 5000), Protocol.altitude(505, 7));
      expect(Protocol.pendingAltitude(frame, 12000), isNull);
      final clear = Protocol.altitude(null, 0);
      expect(Protocol.pendingAltitude(clear, 18000), clear);
    },
  );

  testWidgets(
    'foreground, opt-in, rate limit, smoothing, expiry and session reset',
    (tester) async {
      final frames = <Uint8List>[];
      final source = StreamController<dynamic>.broadcast(sync: true);
      int now = 20000;
      final live = LiveAltitude(
        (f) async {
          frames.add(f);
        },
        () {},
        now: () => now,
        source: () => source.stream,
      );
      void sample(int m, {int age = 0}) =>
          source.add({'m': m, 'time': now - age, 'accuracy': 7});
      live.attach('round', false);
      expect(source.hasListener, isFalse);
      live.attach('round', true);
      live.didChangeAppLifecycleState(AppLifecycleState.resumed);
      sample(105, age: 2000);
      expect(frames.single, Protocol.altitude(105, 13));
      now += 1000;
      sample(130);
      expect(frames, hasLength(1));
      now += 2000;
      sample(107);
      expect(live.metres, 107);
      live.attach('round', true);
      expect(frames, hasLength(2));
      await tester.pump(const Duration(seconds: 15));
      expect(live.metres, isNull);
      expect(live.issue, 'weak');
      now += 15000;
      sample(0);
      expect(live.metres, 0);
      live.didChangeAppLifecycleState(AppLifecycleState.paused);
      expect(source.hasListener, isFalse);
      expect(frames.last, Protocol.altitude(null, 0));
      live.didChangeAppLifecycleState(AppLifecycleState.resumed);
      sample(-50);
      expect(live.metres, -50);
      live.attach('round', false);
      expect(frames.last, Protocol.altitude(null, 0));
      expect(source.hasListener, isFalse);
      live.attach('square', true);
      live.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(live.metres, isNull);
      await tester.pump(const Duration(seconds: 25));
      expect(live.issue, 'weak');
      sample(342);
      source.addError(PlatformException(code: 'denied'));
      expect(live.issue, 'denied');
      expect(live.metres, isNull);
      live.reset();
      expect(source.hasListener, isFalse);
      await source.close();
    },
  );
}
