import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/knob_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/dial_preview.dart';
import '../widgets/weather_panel.dart';
import '../models/weather.dart';

class DialsScreen extends StatelessWidget {
  final AppState state;
  const DialsScreen({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final st = state;
    final s = st.s;
    final zh = st.zh;
    final dial = kDialThemes[st.selectedDialId];
    final active = st.telemetry.activeDialId;
    final weather = dial.id == weatherDialId;
    final applied = st.isConnected && dial.id == active;
    final pending = st.pendingDialId != null;
    final size = math.min(274.0, MediaQuery.sizeOf(context).width * .67);
    final color = dial.accent;
    void step(int delta) =>
        st.previewDial((dial.id + delta) % kDialThemes.length);
    return ListView(
      key: ValueKey(st.instrumentPanel),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 28),
      children: [
        SegmentedButton<bool>(
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            selectedBackgroundColor: AppColors.surfaceHi,
            selectedForegroundColor: AppColors.cyan,
            foregroundColor: AppColors.textLo,
            minimumSize: const Size(0, 48),
            side: const BorderSide(color: AppColors.border),
          ),
          segments: [
            ButtonSegment(value: false, label: Text(zh ? '表盘样式' : 'Dials')),
            ButtonSegment(
              value: true,
              label: Text(zh ? '调平与设置' : 'Level & settings'),
            ),
          ],
          selected: {st.instrumentPanel},
          onSelectionChanged: (choice) => st.openInstrumentPanel(choice.first),
        ),
        const SizedBox(height: 12),
        if (!st.instrumentPanel) ...[
          _Panel(
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: Text(dial.name(zh), style: _heading)),
                    if (!applied && active >= 0)
                      TextButton(
                        onPressed: () => st.previewDial(active),
                        child: Text(
                          zh ? '查看当前表盘' : 'View active',
                          style: TextStyle(color: color),
                        ),
                      )
                    else
                      Text(
                        applied
                            ? (zh ? '圆屏使用中' : 'Active')
                            : (zh ? '预览' : 'Preview'),
                        style: TextStyle(color: color),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                _DialSwipe(
                  size: size,
                  step: step,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Container(
                        width: size,
                        height: size,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: color.withValues(alpha: .13),
                              blurRadius: 27,
                            ),
                          ],
                        ),
                        child: RepaintBoundary(
                          child: DialPreview(dial: dial, state: st, size: size),
                        ),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          IconButton(
                            tooltip: zh ? '上一个' : 'Previous',
                            icon: const Icon(Icons.chevron_left_rounded),
                            onPressed: () => step(-1),
                          ),
                          IconButton(
                            tooltip: zh ? '下一个' : 'Next',
                            icon: const Icon(Icons.chevron_right_rounded),
                            onPressed: () => step(1),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (weather) WeatherPanel(st),
                SizedBox(
                  height: 52,
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: pending || applied || !st.canControl || (weather && !st.canApplyWeather)
                        ? null
                        : () => st.pushDialToKnob(dial.id),
                    style: FilledButton.styleFrom(
                      backgroundColor: color,
                      foregroundColor: AppColors.bg,
                      disabledBackgroundColor: color.withValues(alpha: .12),
                      disabledForegroundColor: color,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(15),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (pending)
                          const SizedBox.square(
                            dimension: 19,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        else
                          Icon(
                            applied
                                ? Icons.check_circle_rounded
                                : Icons.watch_outlined,
                            size: 20,
                          ),
                        const SizedBox(width: 9),
                        Flexible(
                          child: Text(
                            pending
                                ? s.dialWaiting
                                : applied
                                ? (zh ? '圆屏已显示' : 'Applied')
                                : !st.isConnected
                                ? (zh ? '连接设备后应用' : 'Connect to apply')
                                : !st.canControl
                                ? st.linkLabel
                                : s.dialPushBtn,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (weather && st.weatherCapable) ...[
                  const SizedBox(height:12),
                  Text(zh?'旋转查看未来 3、6、9 小时，点中央回到现在。圆屏连上 Wi-Fi 后可独立更新。':
                    'Turn for the next 3, 6 or 9 hours. Tap to return to now. Connect the dial to Wi-Fi for automatic updates.',
                    style: const TextStyle(color:AppColors.textLo,height:1.45,fontSize:13)),
                ] else if (!weather && st.isConnected && st.telemetry.rotaryShortcuts) ...[
                  const SizedBox(height: 12),
                  Text(
                    zh ? '圆屏上转动选场景，点中央快调，左右滑换表盘。' : 'On the device, turn to preview scenes, tap the center to adjust, or swipe to switch dials.',
                    style: const TextStyle(
                      color: AppColors.textLo,
                      height: 1.45,
                      fontSize: 13,
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                Row(children:[
                  Expanded(child:Text(s.dialGallery, style: _heading)),
                  if(!weather) TextButton.icon(
                    onPressed:()=>st.previewDial(weatherDialId),
                    icon:const Icon(Icons.cloud_outlined,size:19),
                    label:Text(zh?'天气':'Weather')),
                ]),
                const SizedBox(height: 10),
                GridView.count(
                  shrinkWrap: true,
                  primary: false,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisCount: 3,
                  mainAxisExtent: 111,
                  mainAxisSpacing: 9,
                  crossAxisSpacing: 9,
                  children: [
                    for (final d in kDialThemes)
                      Semantics(
                        button: true,
                        selected: d.id == dial.id,
                        label: d.name(zh),
                        child: Material(
                          color: d.id == dial.id
                              ? color.withValues(alpha: .1)
                              : AppColors.bg,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: BorderSide(
                              color: d.id == dial.id ? color : AppColors.border,
                              width: 1.5,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => st.previewDial(d.id),
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  child: Padding(
                                    padding: const EdgeInsets.all(6),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Flexible(
                                          child: FittedBox(
                                            child: DialPreview(
                                              state: st,
                                              dial: d,
                                              size: 74,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 5),
                                        FittedBox(
                                          child: Text(
                                            d.name(zh),
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                              color: d.id == dial.id
                                                  ? color
                                                  : AppColors.textHi,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (active == d.id)
                                  const Positioned(
                                    right: 4,
                                    top: 4,
                                    child: Icon(
                                      Icons.check_circle_rounded,
                                      color: AppColors.online,
                                      size: 17,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ] else ...[
          _LevelPanel(state: st),
          const SizedBox(height: 14),
          _Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(zh ? '屏幕与声音' : 'Display & sound', style: _heading),
                if (!st.instrument.settingsOk)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      zh ? '圆屏未能保存设置，重启后可能恢复原值' : 'Could not save settings. Changes may be lost on restart.',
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
      ],
    );
  }
}

const _heading = TextStyle(
  color: AppColors.textHi,
  fontSize: 17,
  fontWeight: FontWeight.bold,
);

class _Panel extends StatelessWidget {
  final Widget child;
  const _Panel({required this.child});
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
        ? (st.zh ? '请先连接圆屏' : 'Connect the device first')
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
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(st.zh ? '姿态调平' : 'Level calibration', style: _heading),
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
class _DialSwipe extends StatefulWidget {
  final double size;
  final ValueChanged<int> step;
  final Widget child;
  const _DialSwipe({
    required this.size,
    required this.step,
    required this.child,
  });

  @override
  State<_DialSwipe> createState() => _DialSwipeState();
}

class _DialSwipeState extends State<_DialSwipe> {
  double travel = 0;
  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onHorizontalDragStart: (_) => travel = 0,
    onHorizontalDragCancel: () => travel = 0,
    onHorizontalDragUpdate: (d) => travel += d.delta.dx,
    onHorizontalDragEnd: (d) {
      final v = d.primaryVelocity ?? 0;
      final flick = travel.abs() >= 12 && v.abs() >= 250 && travel * v > 0;
      if (travel.abs() >= math.max(30, widget.size * .14) || flick) {
        widget.step(travel < 0 ? 1 : -1);
      }
      travel = 0;
    },
    child: widget.child,
  );
}
