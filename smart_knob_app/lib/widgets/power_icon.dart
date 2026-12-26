import 'package:flutter/material.dart';

import '../models/knob_models.dart';
import '../state/app_state.dart';
import '../theme.dart';

/// Same battery silhouette and bolt as the FLS32 status bar.
class DialBattery extends StatelessWidget {
  final KnobTelemetry data;
  final double width;
  final bool zh;
  const DialBattery(this.data, {super.key, this.width = 24, this.zh = true});
  @override
  Widget build(BuildContext context) => Semantics(
    label: [
      zh ? '旋钮电量' : 'Dial battery',
      data.powerLabel(zh),
    ].where((part) => part.isNotEmpty).join(' '),
    child: CustomPaint(
      size: Size(width, width * .6),
      painter: _BatteryPaint(data.batteryPct, data.chargeHint),
    ),
  );
}

class _BatteryPaint extends CustomPainter {
  final int? percent;
  final bool charging;
  _BatteryPaint(this.percent, this.charging);
  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.scale(size.width / 36);
    final ink = Paint()
      ..color = charging ? const Color(0xff4ce58a) : Colors.white;
    final body = RRect.fromRectAndRadius(
      const Rect.fromLTWH(1, 2, 29, 18),
      const Radius.circular(4),
    );
    c.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(32, 8, 3, 6),
        const Radius.circular(1),
      ),
      ink,
    );
    if (charging) {
      c.drawRRect(body, ink);
      c.drawPath(
        Path()
          ..moveTo(18, 3)
          ..lineTo(9, 12)
          ..lineTo(14, 12)
          ..lineTo(12, 19)
          ..lineTo(22, 9.5)
          ..lineTo(16.5, 9.5)
          ..close(),
        Paint()..color = const Color(0xff08241d),
      );
    } else {
      c.drawRRect(
        body,
        ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      if ((percent ?? 0) > 0) {
        c.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(
              4,
              5,
              (23 * percent! / 100).clamp(2.0, 23.0).toDouble(),
              12,
            ),
            const Radius.circular(1.5),
          ),
          ink..style = PaintingStyle.fill,
        );
      }
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_BatteryPaint old) =>
      old.percent != percent || old.charging != charging;
}

Future<void> showDialPower(
  BuildContext context,
  AppState state, {
  bool fromDevice = false,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  if (state.camp.isMoving) state.stopMotorJog();
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
        child: ListenableBuilder(
          listenable: state,
          builder: (_, _) {
            final zh = state.zh;
            final connected = state.isConnected;
            final t = connected ? state.telemetry : const KnobTelemetry();
            final pct = t.batteryPct;
            final estimated = t.knobFw.startsWith('fls32');
            final status = !connected
                ? (zh ? '已断开连接' : 'Disconnected')
                : pct == null
                ? (zh ? '等待电量数据' : 'Waiting for battery data')
                : t.charging
                ? (zh ? '充电中' : 'Charging')
                : t.powerSource == 'usb'
                ? (zh ? '已连接 USB' : 'USB connected')
                : t.powerSource == 'rise' && t.chargeHint
                ? (zh ? '可能正在充电' : 'Likely charging')
                : t.powerSource == 'bat'
                ? (zh ? '未检测到充电' : 'No charging detected')
                : (zh ? '旋钮已连接' : 'Dial connected');
            final hint = !connected
                ? (zh
                      ? '重新连接圆屏后即可查看电量。'
                      : 'Reconnect the dial to view its battery.')
                : pct == null
                ? (zh
                      ? '暂时没有有效读数，请检查电池连接。'
                      : 'No reading yet. Check the battery connection.')
                : !estimated
                ? ''
                : t.chargeHint
                ? (zh
                      ? '绿色闪电为估算，充电请看板上指示灯。'
                      : 'The green bolt indicates probable charging. Check the charging LED to confirm.')
                : (zh
                      ? '插拔 USB 后，电量会逐步校正。'
                      : 'The estimated level settles after plugging or unplugging USB.');
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        state.s.knobBattery,
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textHi,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      tooltip: zh ? '关闭' : 'Close',
                      icon: const Icon(
                        Icons.close_rounded,
                        color: AppColors.textLo,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    DialBattery(t, width: 50, zh: zh),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            pct == null ? '--' : '$pct%',
                            style: const TextStyle(
                              fontSize: 38,
                              height: 1.2,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textHi,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  status,
                  style: TextStyle(
                    color: t.chargeHint
                        ? const Color(0xff4ce58a)
                        : AppColors.textHi,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (hint.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    hint,
                    style: const TextStyle(
                      color: AppColors.textLo,
                      fontSize: 14,
                      height: 1.55,
                    ),
                  ),
                ],
                if (!fromDevice) ...[
                  const SizedBox(height: 22),
                  FilledButton.tonal(
                    onPressed: () {
                      Navigator.pop(ctx);
                      state.onNavigateTab?.call(state.hasCampModule ? 4 : 3);
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.surfaceHi,
                      foregroundColor: AppColors.textHi,
                      minimumSize: const Size(0, 50),
                    ),
                    child: Text(zh ? '查看设备' : 'View device'),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    ),
  );
}
