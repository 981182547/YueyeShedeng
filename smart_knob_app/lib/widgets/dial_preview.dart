import 'dart:math' as math;

import 'package:flutter/material.dart';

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
        ? '亮灯 -- / 8'
        : state.party
        ? '娱乐模式'
        : '亮灯 ${state.onGroupCount} / 8';
    final attitude = t.hasAttitude ? '俯仰 ${angle(t.pitchDeg)}' : '姿态不可用';
    final value = d == 0
        ? angle(t.rollDeg)
        : d >= 4
        ? battery
        : brightness;
    final detail = d == 0
        ? '$attitude  ·  电量 $battery'
        : d >= 4
        ? '$lamp  ·  白光 $brightness'
        : '$lamp  ·  电量 $battery';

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
                label(115, '$phone  ·  $voice'),
                label(173, value, primary: true),
                label(277, t.charging ? '$detail  ·  充电中' : detail),
              ],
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
