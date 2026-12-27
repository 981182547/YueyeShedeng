import 'package:flutter/material.dart';

import '../models/knob_models.dart';
import '../state/app_state.dart';
import '../theme.dart';

class DialBattery extends StatelessWidget {
  final KnobTelemetry data;
  final double width;
  final bool zh;
  const DialBattery(this.data, {super.key, this.width = 24, this.zh = true});
  @override
  Widget build(BuildContext context) => Semantics(
    label: [zh ? '旋钮电量' : 'Dial battery', data.batteryLevel(zh)].join(' '),
    child: CustomPaint(
      size: Size(width, width * 22 / 48),
      painter: _BatteryPaint(data.batteryBars),
    ),
  );
}

class _BatteryPaint extends CustomPainter {
  final int? bars;
  _BatteryPaint(this.bars);
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 48);
    final paint = Paint()..color = Colors.white;
    void rect(double x, double y, double w, double h, double r) =>
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, w, h),
            Radius.circular(r),
          ),
          paint,
        );
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    rect(1, 1, 42, 20, 4);
    paint.style = PaintingStyle.fill;
    rect(45, 7, 3, 8, 1);
    if (bars == null) {
      rect(16, 10, 12, 2, 1);
    } else {
      for (var i = 0; i < 5; i++) {
        paint.color = i < bars! ? Colors.white : const Color(0x403F668C);
        rect(3.0 + i * 8, 4, 6, 14, 1);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BatteryPaint old) => old.bars != bars;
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
            final status = !connected
                ? (zh ? '已断开连接' : 'Disconnected')
                : t.batteryBars == null
                ? (zh ? '等待电量数据' : 'Waiting for battery data')
                : '';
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
                Center(child: DialBattery(t, width: 144, zh: zh)),
                if (status.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(status, textAlign: TextAlign.center),
                ],
                const SizedBox(height: 12),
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
