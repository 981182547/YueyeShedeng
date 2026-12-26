import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../widgets/power_icon.dart';

import '../models/knob_models.dart';
import '../state/app_state.dart';

String angle(double? value) => value == null
    ? '--'
    : '${value.isNegative ? '' : '+'}${value.toStringAsFixed(1)}°';

/// The templates are exported from the device's LVGL renderer. Keep live
/// values in the same 480 px coordinate system, including the small previews.
class DialPreview extends StatelessWidget {
  final AppState state;
  final DialTheme dial;
  final double size;
  const DialPreview({
    super.key,
    required this.state,
    required this.dial,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    final t = state.telemetry;
    final d = dial.id;
    final rotary = t.rotaryShortcuts;
    final battery = t.batteryPct == null ? '--' : '${t.batteryPct}%';
    final brightness = state.synced ? '${state.brightness}%' : '--';
    final voice = !state.aiEnabled
        ? '语音已关闭'
        : state.hardwareVoiceOnline
        ? '语音在线'
        : state.wifiStatus.state == WifiConnState.connected
        ? '云端连接中'
        : '等待配网';
    final phone = !state.isConnected
        ? '手机未连'
        : state.canControl
        ? '手机已连'
        : '待验证';
    final lamp = !state.synced
        ? '灯组 -- / 8'
        : state.party
        ? '娱乐模式'
        : '灯组 ${state.onGroupCount} / 8';
    final attitude = t.hasAttitude ? '俯仰 ${angle(t.pitchDeg)}' : '姿态不可用';
    final value = d == 0
        ? angle(t.rollDeg)
        : d >= 4
        ? battery
        : brightness;
    final detail = d == 0
        ? '$attitude  ·  $lamp'
        : d >= 4
        ? '$lamp  ·  白光 $brightness'
        : lamp;

    Widget label(double y, String text, {bool primary = false}) => Positioned(
      top: y - (primary ? 44 : 15),
      left: 43,
      right: 43,
      height: primary ? 88 : 30,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          text,
          maxLines: 1,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            color: primary ? const Color(0xffedf4fa) : const Color(0xff9badc3),
            height: 1.1,
            fontSize: primary ? 68 : 20,
            fontWeight: FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
    return SizedBox.square(
      dimension: size,
      child: ClipOval(
        child: Transform.scale(
          scale: rotary ? 480 / 466 : 1,
          child: FittedBox(
            child: SizedBox.square(
              dimension: 480,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Image.asset(
                      'assets/dials/dial_$d.png',
                      excludeFromSemantics: true,
                      filterQuality: FilterQuality.medium,
                    ),
                  ),
                  if (d == 0 || d == 1)
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _Gauge(
                          dial,
                          t.rollDeg,
                          state.synced ? state.brightness : 0,
                        ),
                      ),
                    ),
                  Positioned(
                    top: 36,
                    left: 90,
                    right: 90,
                    height: 32,
                    child: Center(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          color: const Color(0xff142130),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              DialBattery(t, width: 35, zh: state.zh),
                              if (d < 4) ...[
                                const SizedBox(width: 5),
                                Text(
                                  battery,
                                  textScaler: TextScaler.noScaling,
                                  style: const TextStyle(
                                    color: Color(0xffedf4fa),
                                    fontSize: 20,
                                    height: 1.5,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  label(rotary ? 124 : 115, '$phone  ·  $voice'),
                  label(rotary ? 176 : 173, value, primary: true),
                  label(277, detail),
                  if (rotary) ...[
                    // Cover the old page markers baked into the OJoy assets.
                    const Positioned(
                      left: 174,
                      top: 410,
                      width: 132,
                      height: 15,
                      child: ColoredBox(color: Color(0xff080c10)),
                    ),
                    label(409, '转动选场景 · 点中间快调'),
                    for (var i = 0; i < kDialThemes.length; i++)
                      Positioned(
                        left: 186 + 19.0 * i,
                        top: 428,
                        width: i == d ? 15 : 8,
                        height: 5,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(3),
                            color: i == d
                                ? dial.accent
                                : const Color(0xff283a4c),
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Gauge extends CustomPainter {
  final DialTheme dial;
  final double? roll;
  final int brightness;
  _Gauge(this.dial, this.roll, this.brightness);
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = dial.accent
      ..strokeWidth = 4;
    if (dial.id == 0) {
      if (roll == null) return;
      final a = roll!.clamp(-65, 65) * math.pi / 180;
      final offset = Offset(94 * math.cos(a), 23 * math.sin(a));
      const center = Offset(240, 232);
      canvas.drawLine(center - offset, center + offset, paint);
      canvas.drawCircle(center, 5, paint..color = const Color(0xffedf4fa));
    } else {
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 14
        ..strokeCap = StrokeCap.round;
      for (var i = 0; i < 23; i++) {
        paint.color = i * 100 < brightness * 23
            ? dial.accent
            : const Color(0xff28303c);
        canvas.drawArc(
          const Rect.fromLTWH(22, 22, 436, 436),
          (145 + i * 11) * math.pi / 180,
          math.pi / 30,
          false,
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Gauge old) =>
      dial.id != old.dial.id ||
      roll != old.roll ||
      brightness != old.brightness;
}
