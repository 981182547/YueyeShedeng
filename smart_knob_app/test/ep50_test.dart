import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smart_knob_app/features/ep50/controller.dart';
import 'package:smart_knob_app/features/ep50/photos/photo.dart';
import 'package:smart_knob_app/features/ep50/navigation/amap.dart';

const profile = {
  'model': 'ep50',
  'kfw': 'ep50-0.1.0',
  'profile_v': 1,
  'wall_v': 1,
  'auth_version': 1,
  'did': 'aa:bb:cc:dd:00:01',
};

void main() {
  test('only a known profile can enable EP50 commands', () {
    expect(Ep50Controller.matches(profile), true);
    for (final item in [
      {'model': 'fls32'},
      {'kfw': 'fls32-1.0'},
      {'profile_v': 2},
      {'did': 'unknown'},
    ]) {
      expect(Ep50Controller.matches({...profile, ...item}), false);
    }
  });
  test(
    'phone crop is baseline RGB JPEG, no EXIF, CRC standard test vector',
    () {
      final input = img.Image(width: 640, height: 800);
      img.fill(input, color: img.ColorRgb8(250, 123, 5));
      final out = encodeWallpaper((img.encodePng(input), 0.8, 0.3, 1.7));
      expect(out.length, lessThanOrEqualTo(196608));
      final pic = img.decodeJpg(out)!;
      expect([pic.width, pic.height], [854, 480]);
      expect(pic.getPixel(100, 100).r, greaterThan(230));
      expect(crc32(ascii.encode('123456789')), 0xcbf43926);
    },
  );
  test(
    'upload waits for matching offset and never selects on send alone',
    () async {
      late Ep50Controller c;
      final ops = <int>[];
      final received = <int>[];
      c = Ep50Controller((frame) async {
        final op = frame[1];
        ops.add(op);
        if (op == 0x54) {
          expect(ByteData.sublistView(frame).getUint32(8), received.length);
          received.addAll(frame.sublist(12));
          c.ack([op, 0, ...frame.sublist(4, 8), 0, 0, 0, 0]);
        }
        c.ack([
          op,
          0,
          ...frame.sublist(4, 8),
          ...(ByteData(4)..setUint32(0, received.length)).buffer.asUint8List(),
        ]);
      }, () {});
      c.telemetry(profile);
      final bytes = Uint8List.fromList(List.generate(2500, (i) => i & 255));
      await c.upload(bytes, 3);
      expect(received, bytes);
      expect(ops, [0x53, 0x54, 0x54, 0x54, 0x55]);
      expect(c.selected, 3);
      expect(c.slots, 1);
      c.telemetry({...profile, 'wall': 3, 'slots': 1});
      expect(c.selected, 3);
    },
  );
  test('changing device cancels an in-flight write', () async {
    final c = Ep50Controller((_) async {}, () {});
    c.telemetry(profile);
    final pending = c.upload(Uint8List(16), 3);
    c.telemetry({...profile, 'did': 'aa:bb:cc:dd:00:02'});
    await expectLater(pending, throwsStateError);
    expect(c.busy, isFalse);
  });
  test('only fresh valid EP50 samples can provide vehicle heading', () {
    final c = Ep50Controller((_) async {}, () {});
    c.telemetry({...profile, 'heading': 11, 'mag': 4});
    expect(c.freshHeading, 11);
    c.compass({'heading': 359, 'mag': 4});
    expect(c.freshHeading, 359);
    c.compass({'heading': 88, 'mag': 3});
    expect(c.freshHeading, isNull);
    c.compass({'heading': 360, 'mag': 4});
    expect(c.freshHeading, isNull);
    c.reset();
    c.compass({'heading': 111, 'mag': 4});
    expect(c.freshHeading, isNull);
  });
  test('cancel before first chunk cannot commit the wallpaper', () async {
    late Ep50Controller c;
    final ops = <int>[];
    c = Ep50Controller((frame) async {
      ops.add(frame[1]);
      if (frame[1] == 0x53) c.cancel();
      if (frame[1] == 0x55) expect(frame.last, 0);
      c.ack([frame[1], 0, ...frame.sublist(4, 8), 0, 0, 0, 0]);
    }, () {});
    c.telemetry(profile);
    expect(await c.upload(Uint8List(20), 3), isFalse);
    expect(ops, [0x53, 0x55]);
    expect(c.busy, isFalse);
  });
  testWidgets('pause on last chunk remains cancellable until commit', (
    tester,
  ) async {
    late Ep50Controller c;
    final finish = <int>[];
    c = Ep50Controller((frame) async {
      final op = frame[1];
      if (op == 0x54) c.pause();
      if (op == 0x55) finish.add(frame.last);
      c.ack([op, 0, ...frame.sublist(4, 8), 0, 0, 0, op == 0x54 ? 4 : 0]);
    }, () {});
    c.telemetry(profile);
    for (final cancel in [true, false]) {
      final pending = c.upload(Uint8List(4), 3);
      await tester.pump();
      expect(c.progress, 1);
      expect(c.paused, true);
      expect(c.committing, false);
      expect(c.selected, 0);
      if (cancel) {
        c.cancel();
      } else {
        c.pause();
      }
      await tester.pump(const Duration(milliseconds: 150));
      expect(await pending, !cancel);
      expect(c.busy, false);
    }
    expect(finish, [0, 1]);
    expect(c.selected, 3);
    await c.select(3, delete: true);
    expect(c.selected, 0);
    expect(c.slots, 0);
    await c.layout(2);
    expect(c.style, 2);
  });

  testWidgets('stale heading clears even without a subsequent BLE packet', (
    tester,
  ) async {
    var refreshes = 0;
    final c = Ep50Controller((_) async {}, () => refreshes++);
    c.telemetry({...profile, 'mag': 4, 'heading': 90});
    expect(c.freshHeading, 90);
    await tester.pump(const Duration(milliseconds: 1600));
    expect(refreshes, 1);
    expect(c.freshHeading, isNull);
    c.compass({'heading': 359, 'mag': 4});
    c.reset();
    await tester.pump(const Duration(seconds: 2));
    expect(refreshes, 1);
  });

  test('rejected settings and revoked access keep prior state', () async {
    late Ep50Controller c;
    c = Ep50Controller((frame) async {
      if (frame[1] == 0x57) {
        c.ack([0x57, 4, ...frame.sublist(4, 8), 0, 0, 0, 0]);
      }
    }, () {});
    c.telemetry(profile);
    await expectLater(c.layout(2), throwsA(isA<Ep50Rejection>()));
    expect(c.style, 0);
    final pending = c.upload(Uint8List(5), 3);
    c.telemetry({...profile, 'local_authorized': false});
    await expectLater(pending, throwsStateError);
    expect(c.busy, false);
  });

  test('licensed navigation is disabled, bounded and big endian', () {
    expect(NavigationBridge.licensed, false);
    expect(
      NavigationBridge.frame(
        trip: 1,
        sequence: 1,
        turn: 3,
        meters: 350,
        road: '路',
      ).sublist(12, 17),
      [3, 0, 0, 1, 94],
    );
    expect(
      () => NavigationBridge.frame(
        trip: 1,
        sequence: 1,
        turn: 9,
        meters: 77,
        road: '',
      ),
      throwsArgumentError,
    );
  });
}
