import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/knob_models.dart';
import '../models/lamp.dart';
import '../state/app_state.dart';
import '../theme.dart';

/// 露营机构控制页（选配模块：车顶帐篷 / 侧面帐篷 / 车尾收缩）。
///
/// 采用「按住点动、松手即停 + 350ms 心跳续命 + 35s 超时保护 + 急停 + 驻车互锁」安全设计，
/// 并复用旋钮内置 QMI8658 六轴姿态仪提供车身水平找平助手。
class CampScreen extends StatelessWidget {
  final AppState state;
  const CampScreen({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final s = state.s;
    final zh = state.zh;
    final camp = state.camp;
    final tel = state.telemetry;
    final tiltMax = math.max(tel.rollDeg?.abs() ?? 0, tel.pitchDeg?.abs() ?? 0);
    final levelOk = tel.hasAttitude && tiltMax <= 8.0;

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
      children: [
        // 安全点动提示条
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: AppColors.cyan.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.cyan.withValues(alpha: 0.4)),
          ),
          child: Row(
            children: [
              const Icon(Icons.verified_user_rounded,
                  size: 17, color: AppColors.cyan),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  s.campSafetyBanner,
                  style: const TextStyle(
                    color: AppColors.cyan,
                    fontSize: 11.5,
                    height: 1.35,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // 驻车互锁状态 + 车尾链路 + 电瓶电压
        Row(
          children: [
            Expanded(
              child: GestureDetector(
                onTap: state.demoMode ? state.toggleDemoParked : null,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: (camp.parked ? AppColors.online : AppColors.accent)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: (camp.parked ? AppColors.online : AppColors.accent)
                          .withValues(alpha: 0.55),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        camp.parked
                            ? Icons.local_parking_rounded
                            : Icons.lock_rounded,
                        size: 17,
                        color: camp.parked ? AppColors.online : AppColors.accent,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          camp.parked ? s.campParked : s.campDrivingLocked,
                          style: TextStyle(
                            color:
                                camp.parked ? AppColors.online : AppColors.accent,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (state.demoMode)
                        Icon(
                          Icons.swap_horiz_rounded,
                          size: 14,
                          color: (camp.parked
                                  ? AppColors.online
                                  : AppColors.accent)
                              .withValues(alpha: 0.8),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: tel.lowMotorBattery
                      ? AppColors.amber
                      : AppColors.border,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.battery_charging_full_rounded,
                    size: 16,
                    color: tel.vehicleVolts == null ? AppColors.textLo : tel.lowMotorBattery
                        ? AppColors.amber
                        : AppColors.online,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    tel.vehicleVolts == null ? '--' : '${tel.vehicleVolts!.toStringAsFixed(1)}V',
                    style: TextStyle(
                      color: tel.lowMotorBattery
                          ? AppColors.amber
                          : AppColors.textHi,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (state.isConnected && tel.lowMotorBattery) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.amber.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.amber.withValues(alpha: 0.5)),
            ),
            child: Row(
              children: [
                const Icon(Icons.warning_amber_rounded,
                    size: 16, color: AppColors.amber),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    s.campLowVoltWarn,
                    style: const TextStyle(color: AppColors.amber, fontSize: 11.5),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),
        // 醒目红色紧急全停按钮
        SizedBox(
          width: double.infinity,
          height: 48,
          child: FilledButton.icon(
            onPressed: () {
              HapticFeedback.heavyImpact();
              state.emergencyStopMotors();
            },
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.accent,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: const Icon(Icons.stop_circle_rounded, size: 22),
            label: Text(
              s.campEmergencyStop,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.0,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        // 3 路露营机构点动控制卡
        for (final ch in kCampChannels) ...[
          _MotorChannelCard(state: state, channel: ch),
          const SizedBox(height: 10),
        ],
        // 六轴车身水平找平助手
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
                      color: !tel.hasAttitude ? AppColors.border : levelOk
                  ? AppColors.border
                  : AppColors.amber.withValues(alpha: 0.55),
            ),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 74,
                height: 74,
                child: CustomPaint(
                  painter: _BubbleLevelPainter(
                    rollDeg: tel.rollDeg,
                    pitchDeg: tel.pitchDeg,
                    ok: levelOk,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            s.campLevelTitle,
                            style: const TextStyle(
                              color: AppColors.textHi,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            state.calibrateImu();
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 3,
                            ),
                            child: Text(
                              zh ? '归零' : 'Zero',
                              style: const TextStyle(
                                color: AppColors.cyan,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${s.rollLabel} ${tel.rollDeg?.toStringAsFixed(1) ?? '--'}°   ·   '
                      '${s.pitchLabel} ${tel.pitchDeg?.toStringAsFixed(1) ?? '--'}°',
                      style: TextStyle(
                        color: !tel.hasAttitude ? AppColors.textLo : levelOk ? AppColors.online : AppColors.amber,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      !tel.hasAttitude ? s.attitudeWaiting : levelOk ? s.campLevelOk : s.campLevelWarn,
                      style: const TextStyle(
                        color: AppColors.textLo,
                        fontSize: 11,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // 营地灯光一键联动
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.wb_twilight_rounded,
                      size: 17, color: AppColors.amber),
                  const SizedBox(width: 7),
                  Text(
                    s.campLightQuick,
                    style: const TextStyle(
                      color: AppColors.textHi,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _QuickLightBtn(
                      icon: Icons.blur_circular,
                      label: s.campLightAmbient,
                      color: AppColors.amber,
                      onTap: () => state.applyGroups(kGroupsAll, GroupAct.ambient),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _QuickLightBtn(
                      icon: Icons.lightbulb_outline,
                      label: s.campLightWork,
                      color: AppColors.cyan,
                      onTap: () {
                        state.setBrightness(50, commit: true);
                        state.applySection(kSectionMain, GroupAct.white);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _QuickLightBtn(
                      icon: Icons.power_settings_new,
                      label: s.campLightDimSpot,
                      color: AppColors.textLo,
                      onTap: state.allOff,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MotorChannelCard extends StatelessWidget {
  final AppState state;
  final CampChannel channel;

  const _MotorChannelCard({required this.state, required this.channel});

  @override
  Widget build(BuildContext context) {
    final s = state.s;
    final zh = state.zh;
    final camp = state.camp;
    final opening = camp.isChannelMoving(channel.id, CampMotorDir.open);
    final closing = camp.isChannelMoving(channel.id, CampMotorDir.close);
    final moving = opening || closing;
    final openLim = camp.isOpenLimit(channel.id);
    final closeLim = camp.isCloseLimit(channel.id);

    String statusText = s.campIdle;
    Color statusColor = AppColors.textLo;
    if (opening) {
      statusText = '${s.campOpening} ${camp.runSeconds}s';
      statusColor = channel.accent;
    } else if (closing) {
      statusText = '${s.campClosing} ${camp.runSeconds}s';
      statusColor = AppColors.amber;
    } else if (openLim) {
      statusText = s.campLimitOpen;
      statusColor = AppColors.online;
    } else if (closeLim) {
      statusText = s.campLimitClose;
      statusColor = AppColors.online;
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: moving ? channel.accent : AppColors.border,
          width: moving ? 1.6 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: channel.accent.withValues(alpha: moving ? 0.25 : 0.14),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(channel.icon, size: 21, color: channel.accent),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      channel.name(zh),
                      style: const TextStyle(
                        color: AppColors.textHi,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      channel.desc(zh),
                      style: const TextStyle(
                        color: AppColors.textLo,
                        fontSize: 11,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  statusText,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          if (moving) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: (camp.runSeconds / CampState.maxSafeSeconds)
                          .clamp(0.05, 1.0),
                      minHeight: 5,
                      backgroundColor: AppColors.surfaceHi,
                      color: opening ? channel.accent : AppColors.amber,
                    ),
                  ),
                ),
                if (camp.currentMa > 0) ...[
                  const SizedBox(width: 8),
                  Text(
                    '${(camp.currentMa / 1000).toStringAsFixed(1)}A',
                    style: const TextStyle(
                      color: AppColors.textLo,
                      fontSize: 10.5,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ],
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _HoldJogButton(
                  label: channel.openLabel(zh),
                  icon: Icons.unfold_more_rounded,
                  color: channel.accent,
                  active: opening,
                  enabled: camp.parked,
                  onPressStart: () {
                    HapticFeedback.mediumImpact();
                    state.startMotorJog(channel.id, CampMotorDir.open);
                  },
                  onPressEnd: () => state.stopMotorJog(channel.id),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _HoldJogButton(
                  label: channel.closeLabel(zh),
                  icon: Icons.unfold_less_rounded,
                  color: AppColors.amber,
                  active: closing,
                  enabled: camp.parked,
                  onPressStart: () {
                    HapticFeedback.mediumImpact();
                    state.startMotorJog(channel.id, CampMotorDir.close);
                  },
                  onPressEnd: () => state.stopMotorJog(channel.id),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 零延迟按住点动按钮：基于 Listener 捕获按下/抬起/取消，避免手势竞争漏停。
class _HoldJogButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final bool active;
  final bool enabled;
  final VoidCallback onPressStart;
  final VoidCallback onPressEnd;

  const _HoldJogButton({
    required this.label,
    required this.icon,
    required this.color,
    required this.active,
    required this.enabled,
    required this.onPressStart,
    required this.onPressEnd,
  });

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1.0 : 0.42,
      child: Listener(
        onPointerDown: enabled ? (_) => onPressStart() : null,
        onPointerUp: enabled ? (_) => onPressEnd() : null,
        onPointerCancel: enabled ? (_) => onPressEnd() : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          height: 48,
          decoration: BoxDecoration(
            color: active ? color.withValues(alpha: 0.28) : AppColors.surfaceHi,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active ? color : AppColors.border,
              width: active ? 1.8 : 1,
            ),
            boxShadow: active
                ? [
                    BoxShadow(
                      color: color.withValues(alpha: 0.35),
                      blurRadius: 12,
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 18,
                color: active ? Colors.white : color,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: active ? Colors.white : AppColors.textHi,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickLightBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _QuickLightBtn({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surfaceHi,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        borderRadius: BorderRadius.circular(11),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            children: [
              Icon(icon, size: 17, color: color),
              const SizedBox(height: 4),
              Text(
                label,
                style: const TextStyle(
                  color: AppColors.textHi,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BubbleLevelPainter extends CustomPainter {
  final double? rollDeg;
  final double? pitchDeg;
  final bool ok;

  _BubbleLevelPainter({
    required this.rollDeg,
    required this.pitchDeg,
    required this.ok,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 2;
    canvas.drawCircle(c, r, Paint()..color = AppColors.bg);
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = AppColors.border;
    canvas.drawCircle(c, r, ringPaint);
    canvas.drawCircle(c, r * 0.45, ringPaint);
    canvas.drawLine(Offset(c.dx - r, c.dy), Offset(c.dx + r, c.dy), ringPaint);
    canvas.drawLine(Offset(c.dx, c.dy - r), Offset(c.dx, c.dy + r), ringPaint);

    // 20° 满量程偏移
    if (rollDeg == null || pitchDeg == null) return;
    final dx = (rollDeg! / 20.0).clamp(-1.0, 1.0) * (r * 0.72);
    final dy = (-pitchDeg! / 20.0).clamp(-1.0, 1.0) * (r * 0.72);
    final bubblePos = Offset(c.dx + dx, c.dy + dy);
    final col = ok ? AppColors.online : AppColors.amber;
    canvas.drawCircle(
      bubblePos,
      8.5,
      Paint()..color = col.withValues(alpha: 0.28),
    );
    canvas.drawCircle(bubblePos, 5.2, Paint()..color = col);
  }

  @override
  bool shouldRepaint(covariant _BubbleLevelPainter old) =>
      old.rollDeg != rollDeg || old.pitchDeg != pitchDeg || old.ok != ok;
}
