import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ble/protocol.dart';
import '../models/lamp.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/car_view.dart';
import '../widgets/device_picker.dart';
import 'lamps_screen.dart';

/// Tab 1：控灯主页（车图 + 8 组快捷 + 娱乐模式 + 亮度条 + 爆闪节奏 + 主/辅预设栏）。
class LightsScreen extends StatelessWidget {
  final AppState state;
  const LightsScreen({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final s = state.s;
    if (!state.isConnected || !state.synced || !state.canControl) {
      return _ConnectDial(state: state);
    }
    if (state.needsFrontPairing) {
      final zh = state.zh;
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.settings_input_antenna_rounded,
                  size: 46, color: AppColors.cyan),
              const SizedBox(height: 18),
              Text(zh ? '前舱灯板未连接' : 'Front board offline',
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              Text(
                zh ? '已配对的灯板上电后会自动连接。首次配对时，长按灯板 BOOT 键 3 秒，指示灯快闪后松手，在 30 秒内点击下方按钮。'
                   : 'Paired boards reconnect automatically. For first use, hold BOOT for 3 seconds. Release when the LED flashes fast, then pair within 30 seconds.',
                style: const TextStyle(color: AppColors.textLo, height: 1.6),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 22),
              FilledButton.icon(
                onPressed: state.pairFrontBoard,
                icon: const Icon(Icons.bluetooth_searching_rounded),
                label: Text(s.pairFront),
              ),
            ],
          ),
        ),
      );
    }
    final tel = state.telemetry;
    final mainAct = state.sectionAct(kSectionMain);
    final auxAct = state.sectionAct(kSectionAux);
    final adjustable =
        state.canControl &&
        (state.brightnessAdjustable ||
            (state.synced && state.instrument.supported && !state.party));

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
            children: [
              // 固件版本不匹配告警
              if (state.versionMismatch) ...[
                _AlertBanner(
                  icon: Icons.warning_amber_rounded,
                  color: AppColors.accent,
                  title: s.fwMismatch,
                  detail: s.fwMismatchDetail(
                    state.deviceVersion!,
                    Protocol.fwVersionMin,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              // 前舱电瓶低电压保护提醒
              if (state.isConnected && tel.lowVehicleBattery) ...[
                _AlertBanner(
                  icon: Icons.battery_alert_rounded,
                  color: AppColors.amber,
                  title: state.zh ? '电瓶偏低' : 'Low battery',
                  detail: s.lowVoltWarn,
                ),
                const SizedBox(height: 8),
              ],
              // 状态概览条
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: state.allDark
                            ? AppColors.offline
                            : state.litColor,
                        boxShadow: state.allDark
                            ? null
                            : [
                                BoxShadow(
                                  color: state.litColor.withValues(alpha: 0.75),
                                  blurRadius: 7,
                                ),
                              ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        state.party
                            ? s.party
                            : '${s.sectionMain} ${actName(s, mainAct)}  ·  ${s.sectionAux} ${actName(s, auxAct)}',
                        style: const TextStyle(
                          color: AppColors.textHi,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      s.groupCount(state.onGroupCount, state.presentGroupCount),
                      style: const TextStyle(
                        color: AppColors.textLo,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              // 交互式车图
              Container(
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppColors.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: AspectRatio(
                  aspectRatio: 16 / 9.2,
                  child: CarView(
                    state: state,
                    labelMode: LampLabel.group,
                    onTapGroup: (id) {
                      HapticFeedback.selectionClick();
                      state.toggleGroup(groupById(id));
                    },
                  ),
                ),
              ),
              const SizedBox(height: 10),

              if (state.instrument.supported) ...[
                Row(
                  children: [
                    for (final mode in const [
                      kActWhite,
                      kActAmbient,
                      kActDrl,
                      kActFlash,
                    ])
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: _PresetButton(
                            info: mode,
                            label: actName(s, mode.act),
                            active:
                                state.defaultLightMode == mode.act &&
                                !state.party,
                            enabled: state.synced,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              state.setLightMode(mode.act);
                            },
                          ),
                        ),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  child: Text(
                    state.testBoard
                        ? (state.zh
                              ? '仅同步设备设置，未接实灯'
                              : 'Dial settings only. No lamp output.')
                        : state.zh
                        ? '应用到已亮灯组和下次开灯'
                        : 'Applies to lit groups and the next switch-on',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.textLo,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
              // 52dp 全宽可拖拽亮度条
              _BrightnessBar(
                label: s.brightness,
                value: state.brightness,
                enabled: adjustable,
                onChanged: (v) => state.setBrightness(v),
                onCommit: state.commitBrightness,
              ),
              if (adjustable)
                Padding(
                  padding: const EdgeInsets.only(top: 7),
                  child: Row(
                    children: [
                      for (final v in const [15, 35, 60, 100])
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: TextButton(
                              onPressed: () {
                                if (v == state.brightness) return;
                                HapticFeedback.selectionClick();
                                state.setBrightness(v, commit: true);
                              },
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 44),
                                padding: EdgeInsets.zero,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                foregroundColor: state.brightness == v
                                    ? AppColors.bg
                                    : AppColors.textHi,
                                backgroundColor: state.brightness == v
                                    ? AppColors.cyan
                                    : AppColors.surfaceHi,
                              ),
                              child: Text(
                                '$v%',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 10),
              // 8 组灯 2×4 快捷开关
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: kGroups.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  mainAxisExtent: 62,
                ),
                itemBuilder: (context, i) =>
                    _GroupChip(state: state, group: kGroups[i]),
              ),
              const SizedBox(height: 10),
              // 娱乐模式一键开关
              Material(
                color: state.party
                    ? AppColors.accent.withValues(alpha: 0.18)
                    : AppColors.surface,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () {
                    HapticFeedback.mediumImpact();
                    state.toggleParty();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: state.party
                            ? AppColors.accent
                            : AppColors.border,
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: (state.party
                                ? AppColors.accent
                                : AppColors.surfaceHi),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            Icons.auto_awesome,
                            size: 18,
                            color: state.party
                                ? Colors.white
                                : AppColors.textLo,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.party,
                                style: const TextStyle(
                                  color: AppColors.textHi,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                state.party ? s.partyOnHint : s.partyHint,
                                style: TextStyle(
                                  color: state.party
                                      ? AppColors.textHi.withValues(alpha: 0.8)
                                      : AppColors.textLo,
                                  fontSize: 11,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: state.party
                                ? AppColors.accent
                                : AppColors.surfaceHi,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            state.party ? s.on : s.off,
                            style: TextStyle(
                              color: state.party
                                  ? Colors.white
                                  : AppColors.textLo,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (state.vehicleOptions) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.strobeSpeed,
                        style: const TextStyle(
                          color: AppColors.textHi,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          for (var i = 0; i < s.strobeLabels.length; i++) ...[
                            if (i > 0) const SizedBox(width: 6),
                            Expanded(
                              child: _SegmentChip(
                                label: s.strobeLabels[i],
                                selected: state.strobeSpeed == i,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  state.setStrobeSpeed(i);
                                },
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              // 24 路分路独立控制入口
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => LampsScreen(state: state),
                    ),
                  );
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.textHi,
                  side: const BorderSide(color: AppColors.border),
                  backgroundColor: AppColors.surface,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: const Icon(
                  Icons.tune_rounded,
                  size: 18,
                  color: AppColors.cyan,
                ),
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      s.channelDetail,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(
                      Icons.chevron_right,
                      size: 18,
                      color: AppColors.textLo,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        // 底部固定主灯 / 辅助灯 2 行模式预设栏
        Container(
          decoration: const BoxDecoration(
            color: AppColors.surface,
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _PresetRow(state: state, section: kSectionMain),
              const SizedBox(height: 6),
              _PresetRow(state: state, section: kSectionAux),
            ],
          ),
        ),
      ],
    );
  }
}

class _AlertBanner extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String detail;

  const _AlertBanner({
    required this.icon,
    required this.color,
    required this.title,
    required this.detail,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: RichText(
              text: TextSpan(
                style: TextStyle(color: color, fontSize: 12, height: 1.35),
                children: [
                  TextSpan(
                    text: '$title  ',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  TextSpan(text: detail),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupChip extends StatelessWidget {
  final AppState state;
  final LampGroup group;

  const _GroupChip({required this.state, required this.group});

  @override
  Widget build(BuildContext context) {
    final s = state.s;
    final id = group.id;
    final present = state.isGroupPresent(id);
    final lit = state.isGroupLit(id);
    final flashing = state.isGroupFlashing(id);
    final col = flashing ? AppColors.accent : state.groupLitColor(id);
    final act = state.groupAct(id);

    return Opacity(
      opacity: present ? 1.0 : 0.42,
      child: Material(
        color: lit ? col.withValues(alpha: 0.14) : AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: present
              ? () {
                  HapticFeedback.selectionClick();
                  state.toggleGroup(group);
                }
              : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: lit ? col.withValues(alpha: 0.65) : AppColors.border,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  lit
                      ? Icons.lightbulb_rounded
                      : Icons.lightbulb_outline_rounded,
                  size: 22,
                  color: lit ? col : AppColors.textLo,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          groupName(s, id),
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textHi,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          present ? actName(s, act) : s.notFitted,
                          style: TextStyle(
                            fontSize: 12,
                            color: lit ? col : AppColors.textLo,
                          ),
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

class _BrightnessBar extends StatelessWidget {
  final String label;
  final int value;
  final bool enabled;
  final ValueChanged<int> onChanged;
  final VoidCallback onCommit;

  const _BrightnessBar({
    required this.label,
    required this.value,
    required this.enabled,
    required this.onChanged,
    required this.onCommit,
  });

  void _update(double dx, double width) {
    if (width <= 0) return;
    final pct = ((dx / width) * 100).round().clamp(0, 100);
    onChanged(pct);
  }

  @override
  Widget build(BuildContext context) {
    final frac = (value / 100).clamp(0.0, 1.0);
    return Opacity(
      opacity: enabled ? 1.0 : 0.48,
      child: LayoutBuilder(
        builder: (context, box) {
          return GestureDetector(
            onTapUp: enabled
                ? (d) {
                    _update(d.localPosition.dx, box.maxWidth);
                    onCommit();
                  }
                : null,
            onHorizontalDragUpdate: enabled
                ? (d) => _update(d.localPosition.dx, box.maxWidth)
                : null,
            onHorizontalDragCancel: enabled ? onCommit : null,
            onHorizontalDragEnd: enabled ? (_) => onCommit() : null,
            child: Container(
              height: 52,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: enabled
                      ? AppColors.lightWhite.withValues(alpha: 0.35)
                      : AppColors.border,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                children: [
                  FractionallySizedBox(
                    widthFactor: frac,
                    heightFactor: 1,
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            AppColors.cyan.withValues(alpha: 0.32),
                            AppColors.lightWhite.withValues(alpha: 0.28),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      children: [
                        Icon(
                          Icons.wb_sunny_rounded,
                          size: 19,
                          color: enabled
                              ? AppColors.lightWhite
                              : AppColors.textLo,
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            label,
                            style: const TextStyle(
                              color: AppColors.textHi,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Text(
                          '$value%',
                          style: TextStyle(
                            color: enabled
                                ? AppColors.textHi
                                : AppColors.textLo,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SegmentChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SegmentChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? AppColors.accent.withValues(alpha: 0.22)
          : AppColors.surfaceHi,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? AppColors.accent : AppColors.border,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? AppColors.textHi : AppColors.textLo,
              fontSize: 13,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}

class _PresetRow extends StatelessWidget {
  final AppState state;
  final Section section;

  const _PresetRow({required this.state, required this.section});

  @override
  Widget build(BuildContext context) {
    final s = state.s;
    final present = state.isSectionPresent(section);
    final activeAct = state.party ? null : state.sectionAct(section);
    final slots = actSlots(section);

    return Opacity(
      opacity: present ? 1.0 : 0.42,
      child: Row(
        children: [
          SizedBox(
            width: 44,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  sectionName(s, section),
                  style: const TextStyle(
                    color: AppColors.textHi,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (!present)
                  Text(
                    s.notFitted,
                    style: const TextStyle(
                      color: AppColors.textLo,
                      fontSize: 9,
                    ),
                  ),
              ],
            ),
          ),
          for (var i = 0; i < slots.length; i++) ...[
            if (i > 0) const SizedBox(width: 5),
            Expanded(
              child: slots[i] == null
                  ? const SizedBox(height: 54)
                  : _PresetButton(
                      info: slots[i]!,
                      label: actName(s, slots[i]!.act),
                      active: activeAct == slots[i]!.act,
                      enabled: present,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        state.applySection(section, slots[i]!.act);
                      },
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PresetButton extends StatelessWidget {
  final ActInfo info;
  final String label;
  final bool active;
  final bool enabled;
  final VoidCallback onTap;

  const _PresetButton({
    required this.info,
    required this.label,
    required this.active,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isOff = info.act == GroupAct.off;
    final bg = active
        ? (isOff ? AppColors.surfaceHi : info.color.withValues(alpha: 0.22))
        : AppColors.bg;
    final bd = active
        ? (isOff ? AppColors.textLo : info.color)
        : AppColors.border;
    final fg = active
        ? (isOff ? AppColors.textHi : info.color)
        : AppColors.textLo;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 54,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: bd, width: active ? 1.3 : 1),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(info.icon, size: 20, color: fg),
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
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

class _ConnectDial extends StatelessWidget {
  final AppState state;
  const _ConnectDial({required this.state});

  @override
  Widget build(BuildContext context) {
    final zh = state.zh;
    final idle = state.conn == ConnState.disconnected;
    final known = state.savedDeviceId?.isNotEmpty == true;
    final retry = idle && known && state.ble != null;
    final title = idle
        ? (zh ? '连接设备' : 'Connect your device')
        : state.canControl
        ? state.s.syncing
        : state.linkLabel;
    final detail = idle
        ? (known
              ? state.boundDeviceName
              : zh
              ? '打开设备并靠近手机，连接后即可控灯。'
              : 'Turn on the device and keep it near your phone.')
        : state.isConnected && !state.canControl
        ? state.controlHint
        : (zh ? '等待设备返回灯光状态' : 'Waiting for light settings from the device');
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.cyan.withValues(alpha: .08),
                border: Border.all(
                  color: AppColors.cyan.withValues(alpha: .35),
                ),
              ),
              child: Icon(
                idle
                    ? Icons.bluetooth_rounded
                    : Icons.bluetooth_searching_rounded,
                size: 48,
                color: AppColors.cyan,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                color: AppColors.textHi,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.textLo,
                fontSize: 15,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 28),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size(236, 52),
                backgroundColor: AppColors.accent,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                if (!idle) {
                  state.onNavigateTab?.call(state.hasCampModule ? 4 : 3);
                } else if (retry) {
                  state.ble?.tryAutoConnect(state.savedDeviceId);
                } else {
                  showDevicePicker(context, state);
                }
              },
              child: Text(
                !idle
                    ? (zh ? '查看设备' : 'View device')
                    : retry
                    ? (zh ? '重新连接' : 'Reconnect')
                    : (zh ? '搜索附近设备' : 'Find nearby devices'),
              ),
            ),
            if (retry)
              TextButton(
                onPressed: () => showDevicePicker(context, state),
                child: Text(zh ? '切换设备' : 'Switch device'),
              ),
          ],
        ),
      ),
    );
  }
}
