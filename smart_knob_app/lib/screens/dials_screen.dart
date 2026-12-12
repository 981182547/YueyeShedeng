import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/knob_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/dial_preview.dart';

/// Tab 2：1.6" 480×480 AMOLED 圆屏表盘市场、实时旋转预览、屏幕背光与六轴 IMU 校准。
class DialsScreen extends StatefulWidget {
  final AppState state;
  const DialsScreen({super.key, required this.state});

  @override
  State<DialsScreen> createState() => _DialsScreenState();
}

class _DialsScreenState extends State<DialsScreen> {
  int _previewGroup = 1;
  bool _strobeFx = false;

  int _buildLitMask(AppState st) {
    var mask = 0;
    for (var i = 0; i < 8; i++) {
      if (st.isGroupLit(i)) mask |= 1 << i;
    }
    return mask;
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final s = st.s;
    final tel = st.telemetry;
    final sen = st.sensor;
    final selected = kDialThemes.firstWhere(
      (d) => d.id == st.selectedDialId,
      orElse: () => kDialThemes.first,
    );
    final isSynced = st.isConnected && selected.id == tel.activeDialId;
    final isPending = st.pendingDialId != null;
    final litMask = _buildLitMask(st);

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
      children: [
        // 顶部 1:1 炫酷旋钮圆屏预览舞台
        Container(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: AppColors.border),
            gradient: RadialGradient(
              center: const Alignment(0, -0.35),
              radius: 0.9,
              colors: [
                selected.accent.withValues(alpha: 0.16),
                AppColors.surface,
              ],
            ),
          ),
          child: Column(
            children: [
              DialPreview(
                style: selected.style,
                size: 220,
                activeGroup: _previewGroup,
                litMask: litMask,
                rollDeg: tel.rollDeg,
                pitchDeg: tel.pitchDeg,
                batteryVolts: tel.vehicleVolts,
                brightness: st.brightness,
                strobeFx: _strobeFx,
                showBezel: true,
                zh: st.zh,
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    selected.name(st.zh),
                    style: const TextStyle(
                      color: AppColors.textHi,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: selected.accent.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      selected.tag(st.zh),
                      style: TextStyle(
                        color: selected.accent,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (isSynced) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                      decoration: BoxDecoration(
                        color: AppColors.online.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        s.active,
                        style: const TextStyle(
                          color: AppColors.online,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${s.dialSelectedGroup}: #$_previewGroup ${s.groupName(_previewGroup - 1)}',
                    style: const TextStyle(
                      color: AppColors.textHi,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '1 – 8',
                    style: const TextStyle(color: AppColors.textLo, fontSize: 11),
                  ),
                ],
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: selected.accent,
                  thumbColor: Colors.white,
                  inactiveTrackColor: AppColors.surfaceHi,
                  overlayColor: selected.accent.withValues(alpha: 0.2),
                ),
                child: Slider(
                  value: _previewGroup.toDouble(),
                  min: 1,
                  max: 8,
                  divisions: 7,
                  onChanged: (v) {
                    final next = v.round();
                    if (next != _previewGroup) {
                      HapticFeedback.selectionClick();
                      setState(() => _previewGroup = next);
                    }
                  },
                ),
              ),
              Text(
                s.dialPreviewHint,
                style: const TextStyle(color: AppColors.textLo, fontSize: 11),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  FilterChip(
                    selected: _strobeFx,
                    onSelected: (v) {
                      HapticFeedback.selectionClick();
                      setState(() => _strobeFx = v);
                    },
                    avatar: Icon(
                      Icons.flash_on,
                      size: 16,
                      color: _strobeFx ? Colors.white : AppColors.amber,
                    ),
                    label: Text(
                      s.dialTestStrobe,
                      style: TextStyle(
                        color: _strobeFx ? Colors.white : AppColors.textHi,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    backgroundColor: AppColors.surfaceHi,
                    selectedColor: AppColors.accent,
                    side: BorderSide(
                      color: _strobeFx ? AppColors.accent : AppColors.border,
                    ),
                    showCheckmark: false,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: isPending || !st.isConnected ? null : () {
                        HapticFeedback.mediumImpact();
                        st.pushDialToKnob(selected.id);
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.accent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: isPending
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.sync_rounded, size: 18),
                      label: Text(
                        isPending ? s.dialWaiting : s.dialPushBtn,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        // 6 套表盘主题库
        Text(
          s.dialGallery,
          style: const TextStyle(
            color: AppColors.textHi,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: kDialThemes.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            mainAxisExtent: 168,
          ),
          itemBuilder: (context, idx) {
            final d = kDialThemes[idx];
            final isSel = d.id == st.selectedDialId;
            final isAct = st.isConnected && d.id == tel.activeDialId;
            return Material(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () {
                  HapticFeedback.selectionClick();
                  st.previewDial(d.id);
                },
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: isSel ? d.accent : AppColors.border,
                      width: isSel ? 1.8 : 1,
                    ),
                  ),
                  child: Stack(
                    children: [
                      if (d.isCloud)
                        Positioned(
                          right: 0,
                          top: 0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.cyan.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              s.cloudBadge,
                              style: const TextStyle(
                                color: AppColors.cyan,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      if (isAct)
                        const Positioned(
                          left: 0,
                          top: 0,
                          child: Icon(
                            Icons.check_circle,
                            size: 17,
                            color: AppColors.online,
                          ),
                        ),
                      Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            DialPreview(
                              style: d.style,
                              size: 92,
                              activeGroup: _previewGroup,
                              litMask: litMask,
                              rollDeg: tel.rollDeg,
                              pitchDeg: tel.pitchDeg,
                              batteryVolts: tel.vehicleVolts,
                              brightness: st.brightness,
                              showBezel: false,
                              zh: st.zh,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              d.name(st.zh),
                              style: const TextStyle(
                                color: AppColors.textHi,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              d.tag(st.zh),
                              style: TextStyle(
                                color: isSel ? d.accent : AppColors.textLo,
                                fontSize: 10.5,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 16),
        // 屏幕背光与六轴姿态仪校准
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
                  const Icon(Icons.explore_rounded, size: 18, color: AppColors.cyan),
                  const SizedBox(width: 8),
                  Text(
                    s.screenAndImu,
                    style: const TextStyle(
                      color: AppColors.textHi,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _AttitudeTile(
                      label: s.rollLabel,
                      deg: tel.rollDeg,
                      color: AppColors.cyan,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _AttitudeTile(
                      label: s.pitchLabel,
                      deg: tel.pitchDeg,
                      color: AppColors.amber,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      s.autoScreenDim,
                      style: const TextStyle(
                        color: AppColors.textHi,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Switch(
                    value: sen.autoScreenDim,
                    onChanged: (v) =>
                        st.updateSensor(sen.copyWith(autoScreenDim: v)),
                  ),
                ],
              ),
              Opacity(
                opacity: sen.autoScreenDim ? 0.45 : 1.0,
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          s.screenBright,
                          style: const TextStyle(
                            color: AppColors.textLo,
                            fontSize: 12,
                          ),
                        ),
                        Text(
                          '${sen.screenBrightness}%',
                          style: const TextStyle(
                            color: AppColors.textHi,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    Slider(
                      value: sen.screenBrightness.toDouble(),
                      min: 10,
                      max: 100,
                      divisions: 18,
                      onChanged: sen.autoScreenDim
                          ? null
                          : (v) => st.updateSensor(
                                sen.copyWith(screenBrightness: v.round()),
                              ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () {
                    HapticFeedback.mediumImpact();
                    st.calibrateImu();
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.textHi,
                    side: const BorderSide(color: AppColors.border),
                    backgroundColor: AppColors.surfaceHi,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.straighten_rounded, size: 18, color: AppColors.cyan),
                  label: Text(
                    s.calibrateImu,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AttitudeTile extends StatelessWidget {
  final String label;
  final double? deg;
  final Color color;

  const _AttitudeTile({
    required this.label,
    required this.deg,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final value = deg;
    final norm = ((value ?? 0) / 45.0).clamp(-1.0, 1.0);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceHi,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label,
                style: const TextStyle(
                  color: AppColors.textLo,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
              Text(
                value == null ? '--' : '${value >= 0 ? '+' : ''}${value.toStringAsFixed(1)}°',
                style: TextStyle(
                  color: value == null ? AppColors.textLo : value.abs() >= 20 ? AppColors.accent : color,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 6,
            child: LayoutBuilder(
              builder: (context, box) {
                final w = box.maxWidth;
                final cx = w / 2 + norm * (w / 2 - 4);
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.bg,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Container(width: 1.5, height: 6, color: AppColors.border),
                    if (value != null) Positioned(
                      left: (cx - 4).clamp(0.0, w - 8),
                      child: Container(
                        width: 8,
                        height: 6,
                        decoration: BoxDecoration(
                          color: value.abs() >= 20 ? AppColors.accent : color,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
