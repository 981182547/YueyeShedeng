import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/knob_models.dart';

/// 1:1 实时绘制 1.6" 480×480 AMOLED 旋钮圆屏的 6 套主题表盘（含金属滚花外圈与爆闪漫画特效）。
class DialPreview extends StatelessWidget {
  final DialStyle style;
  final double size;
  final int activeGroup; // 1~8
  final int litMask; // 8-bit 组亮灭状态
  final double? rollDeg;
  final double? pitchDeg;
  final double? batteryVolts;
  final int brightness;
  final bool strobeFx;
  final bool showBezel;
  final bool zh;

  const DialPreview({
    super.key,
    required this.style,
    required this.size,
    this.activeGroup = 1,
    this.litMask = 0x0F,
    this.rollDeg,
    this.pitchDeg,
    this.batteryVolts,
    this.brightness = 85,
    this.strobeFx = false,
    this.showBezel = true,
    this.zh = true,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _DialPainter(
          style: style,
          activeGroup: activeGroup.clamp(1, 8),
          litMask: litMask,
          rollDeg: rollDeg,
          pitchDeg: pitchDeg,
          batteryVolts: batteryVolts,
          brightness: brightness,
          strobeFx: strobeFx,
          showBezel: showBezel,
          zh: zh,
        ),
      ),
    );
  }
}

class _DialPainter extends CustomPainter {
  final DialStyle style;
  final int activeGroup;
  final int litMask;
  final double? rollDeg;
  final double? pitchDeg;
  final double? batteryVolts;
  final int brightness;
  final bool strobeFx;
  final bool showBezel;
  final bool zh;

  _DialPainter({
    required this.style,
    required this.activeGroup,
    required this.litMask,
    required this.rollDeg,
    required this.pitchDeg,
    required this.batteryVolts,
    required this.brightness,
    required this.strobeFx,
    required this.showBezel,
    required this.zh,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final outerR = size.width / 2;
    final screenR = showBezel ? outerR * 0.84 : outerR * 0.96;

    if (showBezel) {
      _drawKnurledBezel(canvas, c, outerR, screenR);
    }

    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: screenR)));

    // 纯黑 AMOLED 底
    canvas.drawCircle(c, screenR, Paint()..color = const Color(0xFF06080C));

    switch (style) {
      case DialStyle.gauge:
        _paintGauge(canvas, c, screenR);
      case DialStyle.track:
        _paintTrack(canvas, c, screenR);
      case DialStyle.classic:
        _paintClassic(canvas, c, screenR);
      case DialStyle.spider:
        _paintSpider(canvas, c, screenR);
      case DialStyle.minimal:
        _paintMinimal(canvas, c, screenR);
      case DialStyle.camp:
        _paintCamp(canvas, c, screenR);
    }

    if (strobeFx) {
      _paintStrobeOverlay(canvas, c, screenR);
    }

    // 玻璃微反光高光
    final glass = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.4, -0.55),
        radius: 1.0,
        colors: [
          Colors.white.withValues(alpha: 0.10),
          Colors.transparent,
        ],
      ).createShader(Rect.fromCircle(center: c, radius: screenR));
    canvas.drawCircle(c, screenR, glass);

    canvas.restore();

    // 内圈玻璃边缘描边
    canvas.drawCircle(
      c,
      screenR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = showBezel ? outerR * 0.018 : 1.5
        ..color = Colors.white.withValues(alpha: 0.14),
    );
  }

  void _drawKnurledBezel(Canvas canvas, Offset c, double outerR, double screenR) {
    // 6 个硬派机甲防撞凸齿（呼应视频质感）
    final lugPaint = Paint()..color = const Color(0xFF1F242E);
    for (var i = 0; i < 6; i++) {
      final a = i * math.pi / 3;
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(a);
      final rrect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(0, -outerR * 0.91),
          width: outerR * 0.34,
          height: outerR * 0.16,
        ),
        Radius.circular(outerR * 0.05),
      );
      canvas.drawRRect(rrect, lugPaint);
      canvas.restore();
    }

    // CNC 金属环体
    final ringPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF394150), Color(0xFF171B22), Color(0xFF2D3442)],
      ).createShader(Rect.fromCircle(center: c, radius: outerR * 0.95));
    canvas.drawCircle(c, outerR * 0.95, ringPaint);

    // 细密滚花刻度
    final tickPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.45)
      ..strokeWidth = 1.2;
    for (var i = 0; i < 48; i++) {
      final a = i * 2 * math.pi / 48;
      canvas.drawLine(
        Offset(c.dx + math.cos(a) * outerR * 0.88, c.dy + math.sin(a) * outerR * 0.88),
        Offset(c.dx + math.cos(a) * outerR * 0.95, c.dy + math.sin(a) * outerR * 0.95),
        tickPaint,
      );
    }

    // 越野红点缀细环
    canvas.drawCircle(
      c,
      screenR + outerR * 0.025,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = outerR * 0.016
        ..color = const Color(0xFFFF3B30).withValues(alpha: 0.82),
    );
  }

  /// 0: 越野六轴姿态仪表
  void _paintGauge(Canvas canvas, Offset c, double r) {
    // 顶部青蓝与右侧琥珀双弧
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r * 0.88),
      math.pi * 0.72,
      math.pi * 0.68,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = r * 0.065
        ..color = const Color(0xFF38BDF8),
    );
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r * 0.88),
      -math.pi * 0.40,
      math.pi * 0.68,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = r * 0.065
        ..color = const Color(0xFFFFB020),
    );

    // 中心倾角圆环与动态水平线
    canvas.drawCircle(
      c,
      r * 0.42,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = Colors.white.withValues(alpha: 0.22),
    );
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate((rollDeg ?? 0) * math.pi / 180);
    // 倾斜地平线
    if (rollDeg != null) {
      canvas.drawLine(
        Offset(-r * 0.36, r * 0.08),
        Offset(r * 0.36, r * 0.08),
        Paint()
          ..color = rollDeg!.abs() > 20
              ? const Color(0xFFFF3B30)
              : const Color(0xFF38BDF8)
          ..strokeWidth = 2,
      );
    }
    // 简化红色越野车轮廓
    final carPaint = Paint()..color = const Color(0xFFFF3B30);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(0, -r * 0.02), width: r * 0.42, height: r * 0.14),
        Radius.circular(r * 0.03),
      ),
      carPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(-r * 0.03, -r * 0.11), width: r * 0.24, height: r * 0.09),
        Radius.circular(r * 0.02),
      ),
      carPaint,
    );
    // 车轮
    final wheel = Paint()..color = const Color(0xFFCBD5E1);
    canvas.drawCircle(Offset(-r * 0.12, r * 0.06), r * 0.045, wheel);
    canvas.drawCircle(Offset(r * 0.12, r * 0.06), r * 0.045, wheel);
    canvas.restore();

    _text(canvas, batteryVolts == null ? '--' : '${batteryVolts!.toStringAsFixed(1)}V', Offset(c.dx, c.dy - r * 0.68),
        r * 0.12, const Color(0xFF34D399), bold: true);
    _text(canvas, 'R ${rollDeg?.toStringAsFixed(0) ?? '--'}°', Offset(c.dx - r * 0.57, c.dy),
        r * 0.11, Colors.white, bold: true);
    _text(canvas, 'P ${pitchDeg?.toStringAsFixed(0) ?? '--'}°', Offset(c.dx + r * 0.57, c.dy),
        r * 0.11, Colors.white, bold: true);
    _text(canvas, 'CH 0$activeGroup · $brightness%', Offset(c.dx, c.dy + r * 0.64),
        r * 0.11, Colors.white70, bold: true);
  }

  /// 1: 赛道极速转速表（呼应视频 0:00-0:06）
  void _paintTrack(Canvas canvas, Offset c, double r) {
    final bgGlow = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFFFF3B30).withValues(alpha: 0.22),
          const Color(0xFF0A0C10),
        ],
      ).createShader(Rect.fromCircle(center: c, radius: r));
    canvas.drawCircle(c, r, bgGlow);

    // 外圈 8 组状态点
    _drawGroupDots(canvas, c, r * 0.78, const Color(0xFFFF3B30));

    // 底部红灰速度弧
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r * 0.90),
      math.pi * 0.75,
      math.pi * 1.5,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.045
        ..color = Colors.white.withValues(alpha: 0.12),
    );
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r * 0.90),
      math.pi * 0.75,
      math.pi * 1.5 * (brightness / 100),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.045
        ..color = const Color(0xFFFF3B30),
    );

    _text(canvas, '$activeGroup', Offset(c.dx, c.dy - r * 0.06), r * 0.64,
        Colors.white, bold: true, italic: true);
    // 红色下划灯条
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(c.dx, c.dy + r * 0.34), width: r * 0.62, height: r * 0.055),
        Radius.circular(r * 0.03),
      ),
      Paint()..color = const Color(0xFFFF3B30),
    );
    _text(canvas, zh ? '赛道 · 1/6' : 'TRACK', Offset(c.dx, c.dy + r * 0.56),
        r * 0.11, Colors.white70, bold: true);
  }

  /// 2: 经典黑橙大数字（呼应视频 0:07-0:08）
  void _paintClassic(Canvas canvas, Offset c, double r) {
    // 底部橙色扇形底栏
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r * 0.98),
      math.pi * 0.16,
      math.pi * 0.68,
      true,
      Paint()..color = const Color(0xFFFF8800),
    );
    canvas.drawCircle(c, r * 0.58, Paint()..color = const Color(0xFF101318));
    canvas.drawCircle(
      c,
      r * 0.58,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = const Color(0xFFFF8800).withValues(alpha: 0.7),
    );
    _drawGroupDots(canvas, c, r * 0.78, const Color(0xFFFFB020));
    _text(canvas, '0$activeGroup', Offset(c.dx, c.dy - r * 0.02), r * 0.44,
        Colors.white, bold: true);
    _text(canvas, zh ? '经典 · 开' : 'CLASSIC', Offset(c.dx, c.dy + r * 0.76),
        r * 0.12, Colors.black87, bold: true);
  }

  /// 3: 美漫红蓝蛛网（呼应视频 0:09-0:12）
  void _paintSpider(Canvas canvas, Offset c, double r) {
    // 8 瓣红蓝背景扇形
    for (var i = 0; i < 8; i++) {
      final isSel = (i + 1) == activeGroup;
      final isLit = ((litMask >> i) & 1) == 1;
      final col = isSel
          ? Colors.white
          : (i.isEven ? const Color(0xFF0EA5E9) : const Color(0xFF0284C7))
              .withValues(alpha: isLit ? 0.92 : 0.45);
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r),
        -math.pi / 2 + i * math.pi / 4 - math.pi / 8,
        math.pi / 4,
        true,
        Paint()..color = col,
      );
    }
    // 底部两格红色点缀
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      math.pi * 0.375,
      math.pi * 0.25,
      true,
      Paint()..color = const Color(0xFFEF4444),
    );

    // 黑色蛛网放射线与同心环
    final webPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.2, r * 0.022)
      ..color = const Color(0xFF0B0E14);
    for (var i = 0; i < 8; i++) {
      final a = -math.pi / 2 + i * math.pi / 4 - math.pi / 8;
      canvas.drawLine(c, Offset(c.dx + math.cos(a) * r, c.dy + math.sin(a) * r), webPaint);
    }
    for (final frac in [0.58, 0.78, 0.96]) {
      canvas.drawCircle(c, r * frac, webPaint);
    }

    // 中心深色圆盘 + 大号数字
    canvas.drawCircle(c, r * 0.48, Paint()..color = const Color(0xFF0D131D));
    canvas.drawCircle(c, r * 0.48, webPaint);
    _text(canvas, '0$activeGroup', Offset(c.dx, c.dy - r * 0.06), r * 0.38,
        Colors.white, bold: true);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(c.dx, c.dy + r * 0.26), width: r * 0.42, height: r * 0.16),
        Radius.circular(r * 0.04),
      ),
      Paint()..color = const Color(0xFFEF4444),
    );
    _text(canvas, ((litMask >> (activeGroup - 1)) & 1) == 1 ? (zh ? '亮' : 'ON') : (zh ? '灭' : 'OFF'),
        Offset(c.dx, c.dy + r * 0.26), r * 0.10, Colors.white, bold: true);
  }

  /// 4: 纯色极简 OLED
  void _paintMinimal(Canvas canvas, Offset c, double r) {
    canvas.drawCircle(
      c,
      r * 0.86,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.03
        ..color = Colors.white.withValues(alpha: 0.12),
    );
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r * 0.86),
      -math.pi / 2,
      2 * math.pi * (activeGroup / 8),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = r * 0.045
        ..color = const Color(0xFF34D399),
    );
    _text(canvas, '0$activeGroup', Offset(c.dx, c.dy - r * 0.05), r * 0.52,
        Colors.white, bold: true);
    _text(canvas, '$brightness%', Offset(c.dx, c.dy + r * 0.38), r * 0.14,
        const Color(0xFF34D399), bold: true);
  }

  /// 5: 营地极光星轨
  void _paintCamp(Canvas canvas, Offset c, double r) {
    final aurora = Paint()
      ..shader = const SweepGradient(
        colors: [
          Color(0xFF1E1B4B),
          Color(0xFF7C3AED),
          Color(0xFF0EA5E9),
          Color(0xFF10B981),
          Color(0xFF1E1B4B),
        ],
      ).createShader(Rect.fromCircle(center: c, radius: r));
    canvas.drawCircle(
      c,
      r * 0.84,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.14
        ..shader = aurora.shader,
    );
    _text(canvas, '20:45', Offset(c.dx, c.dy - r * 0.12), r * 0.29,
        Colors.white, bold: true);
    _text(canvas, '18°C · ${batteryVolts == null ? '--' : '${batteryVolts!.toStringAsFixed(1)}V'}', Offset(c.dx, c.dy + r * 0.18),
        r * 0.11, const Color(0xFFC4B5FD), bold: true);
    _text(canvas, 'G$activeGroup', Offset(c.dx, c.dy + r * 0.44),
        r * 0.12, Colors.white70, bold: true);
  }

  /// 爆闪漫画爆炸特效（呼应视频 0:12）
  void _paintStrobeOverlay(Canvas canvas, Offset c, double r) {
    final path = Path();
    const spikes = 16;
    for (var i = 0; i < spikes * 2; i++) {
      final rad = i.isEven ? r * 0.72 : r * 0.46;
      final a = i * math.pi / spikes;
      final pt = Offset(c.dx + math.cos(a) * rad, c.dy + math.sin(a) * rad);
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    path.close();
    canvas.drawPath(path, Paint()..color = const Color(0xFFFF3B30));
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.8, r * 0.03)
        ..color = Colors.white,
    );
    _text(canvas, zh ? '爆闪!' : 'FLASH!', c, r * 0.25, Colors.white,
        bold: true, italic: true);
  }

  void _drawGroupDots(Canvas canvas, Offset c, double ringR, Color activeCol) {
    for (var i = 0; i < 8; i++) {
      final angle = -math.pi * 0.88 + i * (math.pi * 0.76 / 7);
      final pt = Offset(c.dx + math.cos(angle) * ringR, c.dy + math.sin(angle) * ringR);
      final isSel = (i + 1) == activeGroup;
      final isLit = ((litMask >> i) & 1) == 1;
      canvas.drawCircle(
        pt,
        isSel ? ringR * 0.075 : ringR * 0.048,
        Paint()
          ..color = isSel
              ? activeCol
              : (isLit ? const Color(0xFFFFE082) : Colors.white24),
      );
      if (isSel) {
        canvas.drawCircle(
          pt,
          ringR * 0.10,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4
            ..color = Colors.white,
        );
      }
    }
  }

  void _text(
    Canvas canvas,
    String text,
    Offset center,
    double fontSize,
    Color color, {
    bool bold = false,
    bool italic = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize.clamp(6.0, 120.0),
          fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
          fontStyle: italic ? FontStyle.italic : FontStyle.normal,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _DialPainter old) =>
      old.style != style ||
      old.activeGroup != activeGroup ||
      old.litMask != litMask ||
      old.rollDeg != rollDeg ||
      old.pitchDeg != pitchDeg ||
      old.batteryVolts != batteryVolts ||
      old.brightness != brightness ||
      old.strobeFx != strobeFx ||
      old.zh != zh;
}
