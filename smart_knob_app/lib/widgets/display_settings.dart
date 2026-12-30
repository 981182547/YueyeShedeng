import 'package:flutter/material.dart';

import '../state/app_state.dart';
import '../theme.dart';
import 'dial_preview.dart' show angle;

class DisplaySettings extends StatelessWidget {
  final AppState state;
  const DisplaySettings({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final st = state;
    final s = st.s;
    final zh = st.zh;
    return Column(
      children: [
        if (!st.isEp50 || st.telemetry.hasAttitude) ...[
          _LevelPanel(state: st),
          const SizedBox(height: 14),
        ],
        DisplayPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(zh ? '屏幕与声音' : 'Display & sound', style: displayHeading),
              if (!st.instrument.settingsOk)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    zh ? '设备未能保存设置，重启后可能恢复原值' : 'Could not save settings. Changes may be lost on restart.',
                    style: const TextStyle(color: AppColors.amber),
                  ),
                ),
              _Adjustment(
                state: st,
                channel: 1,
                title: s.screenBright,
                icon: Icons.brightness_6_outlined,
              ),
              _Adjustment(
                state: st,
                channel: 2,
                title: zh ? '扬声器音量' : 'Speaker volume',
                icon: Icons.volume_up_outlined,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

const displayHeading = TextStyle(
  color: AppColors.textHi,
  fontSize: 17,
  fontWeight: FontWeight.bold,
);

class DisplayPanel extends StatelessWidget {
  final Widget child;
  const DisplayPanel({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: AppColors.border),
    ),
    child: child,
  );
}

class _LevelPanel extends StatelessWidget {
  final AppState state;
  const _LevelPanel({required this.state});
  @override
  Widget build(BuildContext context) {
    final st = state;
    final s = st.s;
    final t = st.telemetry;
    final inst = st.instrument;
    final ready = st.canControl && inst.supported && t.hasAttitude;
    final message = !st.isConnected
        ? (st.zh ? '请先连接设备' : 'Connect the device first')
        : !st.canControl
        ? st.controlHint
        : !inst.supported
        ? (st.zh
              ? '等待设备支持，OJoy 需升级至 0.5.0 或以上'
              : 'Waiting for support. OJoy requires 0.5.0 or newer.')
        : !t.hasAttitude
        ? s.attitudeWaiting
        : s.levelMessage(inst.result);
    Widget metric(String name, double? v) => Expanded(
      child: Column(
        children: [
          Text(
            name,
            style: const TextStyle(fontSize: 13, color: AppColors.textLo),
          ),
          FittedBox(
            child: Text(
              angle(v),
              style: const TextStyle(
                fontSize: 29,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
    return DisplayPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(st.zh ? '姿态调平' : 'Level calibration', style: displayHeading),
              if (inst.calibrated != null)
                Text(
                  inst.calibrated!
                      ? (st.zh ? '基准已保存' : 'Reference saved')
                      : (st.zh ? '未设置基准' : 'No reference'),
                  style: TextStyle(
                    fontSize: 13,
                    color: inst.calibrated!
                        ? AppColors.online
                        : AppColors.textLo,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              metric(s.rollLabel, t.rollDeg),
              const Icon(
                Icons.screen_rotation_alt_rounded,
                color: AppColors.cyan,
              ),
              metric(s.pitchLabel, t.pitchDeg),
            ],
          ),
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              message,
              style: TextStyle(
                fontSize: 14,
                height: 1.45,
                color: inst.result == 'saved' && ready
                    ? AppColors.online
                    : inst.result.isEmpty || inst.busy
                    ? AppColors.textLo
                    : AppColors.amber,
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.cyan,
                side: const BorderSide(color: AppColors.border),
              ),
              onPressed: ready && !inst.busy ? st.calibrateImu : null,
              icon: inst.busy
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.center_focus_strong),
              label: Text(
                inst.busy ? (st.zh ? '正在调平' : 'Calibrating') : s.calibrateImu,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Adjustment extends StatefulWidget {
  final AppState state;
  final int channel;
  final String title;
  final IconData icon;
  const _Adjustment({
    required this.state,
    required this.channel,
    required this.title,
    required this.icon,
  });
  @override
  State<_Adjustment> createState() => _AdjustmentState();
}

class _AdjustmentState extends State<_Adjustment> {
  double? drag;
  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final inst = st.instrument;
    final c = widget.channel;
    final min = c == 1 ? 5.0 : 0.0;
    final current = inst.value(c);
    final enabled = st.canControl && current != null;
    final v = current == null
        ? min
        : (enabled ? drag : null) ?? current.toDouble();
    return Column(
      children: [
        const SizedBox(height: 14),
        Row(
          children: [
            Icon(widget.icon, color: AppColors.cyan, size: 20),
            const SizedBox(width: 9),
            Expanded(child: Text(widget.title)),
            if (inst.pending(c))
              const Icon(Icons.sync, size: 16, color: AppColors.textLo),
            Text(
              current != null ? '${v.round()}%' : '--',
              style: const TextStyle(
                color: AppColors.cyan,
                fontWeight: FontWeight.w700,
                fontSize: 17,
              ),
            ),
          ],
        ),
        Slider(
          min: min,
          max: 100,
          activeColor: AppColors.cyan,
          value: v,
          semanticFormatterCallback: (value) => '${value.round()}%',
          onChanged: enabled ? (x) => setState(() => drag = x) : null,
          onChangeEnd: enabled
              ? (x) {
                  setState(() => drag = null);
                  if (st.canControl) {
                    inst.adjust(c, x.round());
                  }
                }
              : null,
        ),
      ],
    );
  }
}

/// Keep the gesture across live telemetry rebuilds. Preview only, never apply.
