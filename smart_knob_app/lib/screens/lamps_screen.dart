import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/lamp.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/car_view.dart';

/// 24 路分路独立控制子页（8 组 × 白光 / 日行 / 氛围）。
class LampsScreen extends StatefulWidget {
  final AppState state;
  const LampsScreen({super.key, required this.state});

  @override
  State<LampsScreen> createState() => _LampsScreenState();
}

class _LampsScreenState extends State<LampsScreen> {
  int? _highlightGroup;

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return ListenableBuilder(
      listenable: st,
      builder: (context, _) {
        final s = st.s;
        return Scaffold(
          appBar: AppBar(
            title: Text(s.channelDetail),
            actions: [
              TextButton(
                onPressed: () {
                  HapticFeedback.selectionClick();
                  st.allOn();
                },
                child: Text(
                  s.allOn,
                  style: const TextStyle(
                    color: AppColors.cyan,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton(
                onPressed: () {
                  HapticFeedback.selectionClick();
                  st.allOff();
                },
                child: Text(
                  s.allOff,
                  style: const TextStyle(
                    color: AppColors.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 4),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 28),
            children: [
              // 顶部车辆交互预览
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
                    state: st,
                    highlightGroup: _highlightGroup,
                    labelMode: LampLabel.group,
                    onTapGroup: (id) {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _highlightGroup = _highlightGroup == id ? null : id;
                      });
                    },
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                s.channelHint,
                style: const TextStyle(
                  color: AppColors.textLo,
                  fontSize: 12,
                  height: 1.45,
                ),
              ),
              if (st.anyCustom) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppColors.amber.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.amber.withValues(alpha: 0.45)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.tune, color: AppColors.amber, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          s.customizedHint,
                          style: const TextStyle(
                            color: AppColors.amber,
                            fontSize: 12,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              for (final sec in kSections) ...[
                _SectionHeader(
                  title: sectionName(s, sec),
                  present: st.isSectionPresent(sec),
                  notFittedText: s.notFitted,
                ),
                const SizedBox(height: 8),
                for (final gId in sec.groupIds)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _GroupChannelCard(
                      state: st,
                      group: groupById(gId),
                      highlighted: _highlightGroup == gId,
                      onSelect: () => setState(() {
                        _highlightGroup = _highlightGroup == gId ? null : gId;
                      }),
                    ),
                  ),
                const SizedBox(height: 6),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final bool present;
  final String notFittedText;

  const _SectionHeader({
    required this.title,
    required this.present,
    required this.notFittedText,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 4,
          height: 14,
          decoration: BoxDecoration(
            color: present ? AppColors.accent : AppColors.offline,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          title,
          style: const TextStyle(
            color: AppColors.textHi,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (!present) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: AppColors.surfaceHi,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: AppColors.border),
            ),
            child: Text(
              notFittedText,
              style: const TextStyle(color: AppColors.textLo, fontSize: 10),
            ),
          ),
        ],
      ],
    );
  }
}

class _GroupChannelCard extends StatelessWidget {
  final AppState state;
  final LampGroup group;
  final bool highlighted;
  final VoidCallback onSelect;

  const _GroupChannelCard({
    required this.state,
    required this.group,
    required this.highlighted,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final s = state.s;
    final gId = group.id;
    final present = state.isGroupPresent(gId);
    final lit = state.isGroupLit(gId);
    final act = state.groupAct(gId);
    final dotColor = lit ? state.groupLitColor(gId) : AppColors.offline;

    return Opacity(
      opacity: present ? 1.0 : 0.45,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: highlighted
                ? AppColors.cyan
                : (lit ? dotColor.withValues(alpha: 0.42) : AppColors.border),
            width: highlighted ? 1.5 : 1,
          ),
        ),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          children: [
            InkWell(
              onTap: onSelect,
              borderRadius: BorderRadius.circular(10),
              child: Row(
                children: [
                  Container(
                    width: 26,
                    height: 26,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: lit
                          ? dotColor.withValues(alpha: 0.18)
                          : AppColors.surfaceHi,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: lit
                            ? dotColor.withValues(alpha: 0.6)
                            : AppColors.border,
                      ),
                    ),
                    child: Text(
                      '${gId + 1}',
                      style: TextStyle(
                        color: lit ? dotColor : AppColors.textLo,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              groupName(s, gId),
                              style: const TextStyle(
                                color: AppColors.textHi,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: act == null
                                    ? AppColors.amber.withValues(alpha: 0.16)
                                    : (lit
                                        ? dotColor.withValues(alpha: 0.14)
                                        : AppColors.surfaceHi),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                actName(s, act),
                                style: TextStyle(
                                  color: act == null
                                      ? AppColors.amber
                                      : (lit ? dotColor : AppColors.textLo),
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          groupSubtitle(s, gId),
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
                  Switch(
                    value: lit && !state.party,
                    onChanged: present
                        ? (_) {
                            HapticFeedback.selectionClick();
                            state.toggleGroup(group);
                          }
                        : null,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                for (var i = 0; i < LampFn.all.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: _ChannelTile(
                      state: state,
                      groupId: gId,
                      fn: LampFn.all[i],
                      enabled: present,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ChannelTile extends StatelessWidget {
  final AppState state;
  final int groupId;
  final int fn;
  final bool enabled;

  const _ChannelTile({
    required this.state,
    required this.groupId,
    required this.fn,
    required this.enabled,
  });

  @override
  Widget build(BuildContext context) {
    final s = state.s;
    final ch = chOf(groupId, fn);
    final on = state.isGroupFnOn(groupId, fn);
    final col = fnColor(fn);
    final duty = state.fnDuty(groupId, fn);

    return Material(
      color: on ? col.withValues(alpha: 0.16) : AppColors.surfaceHi,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: enabled
            ? () {
                HapticFeedback.selectionClick();
                state.toggleCh(ch);
              }
            : null,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: on ? col.withValues(alpha: 0.72) : AppColors.border,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: on ? col : AppColors.offline,
                      boxShadow: on
                          ? [
                              BoxShadow(
                                color: col.withValues(alpha: 0.7),
                                blurRadius: 6,
                              ),
                            ]
                          : null,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      fnName(s, fn),
                      style: TextStyle(
                        color: on ? AppColors.textHi : AppColors.textLo,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'CH$ch',
                    style: const TextStyle(
                      color: AppColors.textLo,
                      fontSize: 10,
                      fontFamily: 'monospace',
                    ),
                  ),
                  Text(
                    on ? '$duty%' : s.off,
                    style: TextStyle(
                      color: on ? col : AppColors.textLo,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
