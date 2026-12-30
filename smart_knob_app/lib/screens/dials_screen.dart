import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/knob_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/dial_preview.dart';
import '../widgets/display_settings.dart';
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
    final themes = st.weatherCapable
        ? kDialThemes
        : kDialThemes.where((d) => d.id != weatherDialId).toList();
    final dial = themes.firstWhere((d) => d.id == st.selectedDialId,
        orElse: () => themes.first);
    final settings = st.instrument.supported;
    final active = st.telemetry.activeDialId;
    final weather = dial.id == weatherDialId;
    final applied = st.isConnected && dial.id == active;
    final pending = st.pendingDialId != null;
    final size = math.min(274.0, MediaQuery.sizeOf(context).width * .67);
    final color = dial.accent;
    void step(int delta) =>
        st.previewDial(themes[(themes.indexOf(dial) + delta) % themes.length].id);
    return ListView(
      key: ValueKey(st.instrumentPanel),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 28),
      children: [
        if (settings) ...[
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
        ],
        if (!settings || !st.instrumentPanel) ...[
          DisplayPanel(
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: Text(dial.name(zh), style: displayHeading)),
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
                                ? (weather ? (zh ? '天气表盘已启用' : 'Weather face active')
                                    : (zh ? '圆屏已显示' : 'Applied'))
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
                  Expanded(child:Text(s.dialGallery, style: displayHeading)),
                  if (!weather && st.weatherCapable) TextButton.icon(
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
                    for (final d in themes)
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
          DisplaySettings(state: st),
        ],
      ],
    );
  }
}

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
