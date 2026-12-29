import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../widgets/power_icon.dart';

import '../models/knob_models.dart';
import '../models/weather.dart';
import '../state/app_state.dart';

Widget _topBattery(AppState state) => Positioned(
  top: 42,
  left: 220,
  width: 40,
  height: 21,
  child: ColoredBox(
    color: const Color(0xff080c10),
    child: Center(child: DialBattery(state.telemetry, width: 32, zh: state.zh)),
  ),
);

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
    if (d == weatherDialId) return _WeatherFace(state, size, dial.accent);
    final rotary = t.rotaryShortcuts;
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
    final value = d == 0 ? angle(t.rollDeg) : brightness;
    final detail = d == 0
        ? '$attitude  ·  $lamp'
        : d >= 4
        ? '白光亮度 $brightness'
        : lamp;

    Widget label(double y, String text, {bool primary = false, Color? ink}) =>
        Positioned(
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
                color:
                    ink ??
                    (primary
                        ? const Color(0xffedf4fa)
                        : const Color(0xff9badc3)),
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
                  _topBattery(state),
                  label(rotary ? 124 : 115, '$phone  ·  $voice'),
                  if (d < 4)
                    label(rotary ? 176 : 173, value, primary: true)
                  else ...[
                    // The RC11 templates contain a fixed battery caption.
                    const Positioned(
                      left: 160,
                      top: 213,
                      width: 160,
                      height: 45,
                      child: ColoredBox(color: Color(0xff080c10)),
                    ),
                    for (var i = 0; i < 8; i++) ...[
                      Positioned(
                        top: 153,
                        left: 75.0 + 42 * i,
                        width: 36,
                        height: 34,
                        child: Center(
                          child: Text(
                            '${i + 1}',
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                              fontSize: 20,
                              color: state.synced && state.isGroupLit(i)
                                  ? const Color(0xffedf4fa)
                                  : const Color(0xff91a6ba),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 190,
                        left: 82.0 + i * 42,
                        width: 22,
                        height: 4,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(2),
                            color: state.synced && state.isGroupLit(i)
                                ? dial.accent
                                : const Color(0xff283a4c),
                          ),
                        ),
                      ),
                    ],
                    label(235, lamp, ink: dial.accent),
                  ],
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
                    for (
                      var i = 0;
                      i < (state.weatherCapable ? kDialThemes.length : 6);
                      i++
                    )
                      Positioned(
                        left: (state.weatherCapable ? 177 : 186) + 19.0 * i,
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

class _WeatherFace extends StatelessWidget {
  final AppState state;
  final double size;
  final Color accent;
  const _WeatherFace(this.state, this.size, this.accent);

  @override
  Widget build(BuildContext context) {
    final forecast = state.forecast;
    final h = forecast?.hours.first;
    final zh = state.zh;
    const ink = Color(0xffedf4fa), muted = Color(0xff91a6ba);
    const symbols = [
      Icons.wb_sunny_rounded,
      Icons.nightlight_round,
      Icons.wb_cloudy_rounded,
      Icons.cloud_rounded,
      Icons.water_drop_rounded,
      Icons.ac_unit_rounded,
      Icons.thunderstorm_rounded,
      Icons.foggy,
      Icons.grain_rounded,
      Icons.cloud_outlined,
    ];
    final kind = (h?['kind'] as int?) ?? 9;
    final stale = state.weatherError != null || forecast?.stale == true;
    Widget line(double y, String text, Color color) => Positioned(
      top: y,
      left: 62,
      right: 62,
      height: 36,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          text,
          maxLines: 1,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w500,
            color: color,
          ),
        ),
      ),
    );
    Widget action(double x, String text, bool primary) => Positioned(
      left: x,
      top: 303,
      width: 114,
      height: 80,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: primary ? accent : const Color(0xff142130),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Center(
          child: Text(
            text,
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w600,
              color: primary ? Colors.black : ink,
            ),
          ),
        ),
      ),
    );
    return SizedBox.square(
      dimension: size,
      child: ClipOval(
        child: FittedBox(
          child: Container(
            width: 466,
            height: 466,
            color: const Color(0xff080e16),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: -7,
                  top: -7,
                  width: 480,
                  height: 480,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: Padding(
                          padding: const EdgeInsets.all(17),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: const Color(0xff224357),
                                width: 3,
                              ),
                            ),
                          ),
                        ),
                      ),
                      _topBattery(state),
                      line(
                        64,
                        forecast?.place(zh) ?? (zh ? '天气预报' : 'Weather'),
                        accent,
                      ),
                      if (forecast != null)
                        line(
                          93,
                          "${stale ? (zh ? '上次预报' : 'Last forecast') : (zh ? '现在' : 'Now')}  ·  ${forecast.condition(0, zh)}",
                          muted,
                        ),
                      Positioned(
                        top: 125,
                        left: 106,
                        child: kind == 2 || kind == 9
                            ? const SizedBox.square(
                                dimension: 78,
                                child: Stack(
                                  children: [
                                    Positioned(
                                      right: 1,
                                      top: 7,
                                      child: Icon(
                                        Icons.circle,
                                        size: 37,
                                        color: Color(0xffffd474),
                                      ),
                                    ),
                                    Positioned(
                                      top: 2,
                                      child: Icon(
                                        Icons.cloud_rounded,
                                        size: 78,
                                        color: ink,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : Icon(
                                symbols[kind],
                                size: 78,
                                color: kind == 0
                                    ? const Color(0xffffcf6a)
                                    : kind >= 4 && kind < 9
                                    ? accent
                                    : ink,
                              ),
                      ),
                      Positioned(
                        top: 121,
                        left: 185,
                        width: 200,
                        height: 86,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            h == null ? '--' : '${h['temp']}°',
                            textScaler: TextScaler.noScaling,
                            style: const TextStyle(
                              height: 1.1,
                              fontSize: 76,
                              fontWeight: FontWeight.w600,
                              color: ink,
                            ),
                          ),
                        ),
                      ),
                      line(
                        205,
                        h == null
                            ? (state.weatherBusy
                                  ? (zh ? '正在获取天气' : 'Updating…')
                                  : (zh ? '请选择城市' : 'Choose a city'))
                            : "${zh ? '湿度' : 'Humidity'} ${h['humidity']}%    ·    ${zh ? '风速' : 'Wind'} ${h['wind']} km/h",
                        ink,
                      ),
                      line(
                        234,
                        forecast == null
                            ? 'MET Norway'
                            : "24 h    ${forecast.data['low']}° ~ ${forecast.data['high']}°   ·   MET Norway",
                        muted,
                      ),
                      if (state.altitude.metres != null)
                        line(264, "${zh ? '当前海拔' : 'Current altitude'}   ${state.altitude.metres} m", accent),
                      action(59, zh ? '灯光' : 'Lights', false),
                      action(182, zh ? '语音' : 'Voice', true),
                      action(307, zh ? '设置' : 'Settings', false),
                      line(
                        390,
                        zh
                            ? '转动看预报 · 点按回现在'
                            : 'Turn for forecast · Tap for now',
                        muted,
                      ),
                      for (var i = 0; i < 7; ++i)
                        Positioned(
                          left: 177 + i * 19.0,
                          top: 428,
                          width: i == 6 ? 15 : 8,
                          height: 5,
                          child: ColoredBox(
                            color: i == 6 ? accent : const Color(0xff283a4c),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
