import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/knob_models.dart';
import '../models/lamp.dart';
import '../state/app_state.dart';
import '../theme.dart';

/// Tab 3：端云双模 AI 语音配置、实时多轮记忆对话测试、角色人设、音色试听与套餐额度管理。
class AiVoiceScreen extends StatefulWidget {
  final AppState state;
  const AiVoiceScreen({super.key, required this.state});

  @override
  State<AiVoiceScreen> createState() => _AiVoiceScreenState();
}

class _AiVoiceScreenState extends State<AiVoiceScreen> {
  final _chatCtrl = TextEditingController();

  AppState get state => widget.state;

  @override
  void dispose() {
    _chatCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendChat() async {
    final text = _chatCtrl.text.trim();
    if (text.isEmpty) return;
    _chatCtrl.clear();
    FocusScope.of(context).unfocus();
    await state.sendVoiceText(text);
  }

  @override
  Widget build(BuildContext context) {
    final s = state.s;
    final zh = state.zh;
    final q = state.aiQuota;
    final onlineAi =
        state.aiEnabled && (state.demoMode || state.hardwareVoiceOnline);

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
      children: [
        // 端云双模总开关卡片
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: state.aiEnabled
                  ? AppColors.cyan.withValues(alpha: 0.45)
                  : AppColors.border,
            ),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                AppColors.cyan.withValues(alpha: state.aiEnabled ? 0.14 : 0.04),
                AppColors.surface,
              ],
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppColors.cyan.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.graphic_eq_rounded,
                      color: AppColors.cyan,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.aiOnlineTitle,
                          style: const TextStyle(
                            color: AppColors.textHi,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          s.aiOnlineSub,
                          style: const TextStyle(
                            color: AppColors.textLo,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: state.aiEnabled,
                    onChanged: (v) => state.updateAiSettings(enabled: v),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _Badge(
                    icon: Icons.record_voice_over_rounded,
                    text: s.wakeupWords,
                    color: AppColors.cyan,
                  ),
                  _Badge(
                    icon: onlineAi
                        ? Icons.cloud_done_rounded
                        : Icons.memory_rounded,
                    text: !state.aiEnabled
                        ? (zh ? '语音已关闭' : 'Voice disabled')
                        : onlineAi
                        ? (zh ? '圆屏语音在线' : 'Device voice online')
                        : (zh ? '圆屏语音未连接' : 'Device voice offline'),
                    color: onlineAi ? AppColors.online : AppColors.amber,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (state.aiConfigPending || state.aiConfigDiverged)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              state.aiConfigPending
                  ? (zh ? '正在同步圆屏和云端' : 'Syncing device and cloud')
                  : (zh ? '语音设置尚未同步' : 'Voice settings out of sync'),
            ),
            trailing: state.aiConfigPending
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : TextButton(
                    onPressed: () => state.updateAiSettings(),
                    child: Text(zh ? '重新同步' : 'Retry sync'),
                  ),
          ),
        // 快捷指令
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
                  const Icon(
                    Icons.mic_rounded,
                    size: 17,
                    color: AppColors.accent,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    s.quickVoiceTest,
                    style: const TextStyle(
                      color: AppColors.textHi,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _VoiceChip(
                    label: zh ? '进营地只留氛围灯' : 'Camp ambient only',
                    onTap: () => state.runShortcut(
                      zh ? '“进营地了只留氛围灯”' : '“Camp mode, ambient only”',
                      () => state.applyGroups(kGroupsAll, GroupAct.ambient),
                      zh
                          ? '好的，已切换全部 8 组为暖黄氛围灯。'
                          : 'Done. Switched all 8 groups to amber ambient.',
                    ),
                  ),
                  _VoiceChip(
                    label: zh ? '白光亮度 50%' : 'White brightness 50%',
                    onTap: () => state.runShortcut(
                      zh ? '白光亮度调到50%' : 'Set white brightness 50%',
                      () => state.setBrightness(50, commit: true),
                      zh ? '白光亮度已调至 50%。' : 'White brightness set to 50%.',
                    ),
                  ),
                  _VoiceChip(
                    label: zh ? '打开娱乐模式' : 'Start party mode',
                    onTap: () => state.runShortcut(
                      zh ? '“打开娱乐模式”' : '“Enable party mode”',
                      () {
                        if (!state.party) state.toggleParty();
                      },
                      zh
                          ? '娱乐模式已启动，8 组射灯轮流爆闪！'
                          : 'Party mode active across all 8 groups!',
                    ),
                  ),
                  _VoiceChip(
                    label: zh ? '全部关闭' : 'Turn all off',
                    onTap: () => state.runShortcut(
                      zh ? '“把射灯全关了”' : '“Turn off all lights”',
                      state.allOff,
                      zh ? '已关闭全部外置射灯。' : 'All external lights turned off.',
                    ),
                  ),
                  if (state.hasCampModule)
                    _VoiceChip(
                      label: zh ? '打开帐篷控制' : 'Open camp gear',
                      onTap: () => state.runShortcut(
                        zh ? '“准备展开车顶帐篷”' : '“Open roof tent controls”',
                        () => state.onNavigateTab?.call(1),
                        zh ? '已切至露营控制页，请确认周围无障碍物后长按操作。' : 'Switched to Camp tab — check clearance and hold to jog.',
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              // 真实联调输入框（非 Demo 时直连 FastAPI /api/v1/voice/chat 测试多轮记忆）
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _chatCtrl,
                      onSubmitted: (_) => _sendChat(),
                      style: const TextStyle(
                        color: AppColors.textHi,
                        fontSize: 12.5,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: s.voiceChatHint,
                        hintStyle: const TextStyle(
                          color: AppColors.textLo,
                          fontSize: 11.5,
                        ),
                        filled: true,
                        fillColor: AppColors.bg,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(11),
                          borderSide: const BorderSide(color: AppColors.border),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed:
                        state.voiceBusy ||
                            state.voiceActive ||
                            !state.aiEnabled ||
                            state.aiConfigPending ||
                            state.aiConfigDiverged
                        ? null
                        : _sendChat,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.cyan,
                      foregroundColor: const Color(0xFF0A0C10),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    child: state.voiceBusy
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Color(0xFF0A0C10),
                            ),
                          )
                        : Text(
                            s.voiceSend,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                  ),
                ],
              ),
              if (state.lastVoiceTranscript.isNotEmpty ||
                  state.voiceDisplayText.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.bg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (state.lastVoiceTranscript.isNotEmpty)
                        Text(
                          state.lastVoiceTranscript,
                          style: const TextStyle(
                            color: AppColors.textLo,
                            fontSize: 12,
                          ),
                        ),
                      const SizedBox(height: 5),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            state.lastVoiceReply.isNotEmpty
                                ? Icons.auto_awesome
                                : state.voiceProcessingText.isNotEmpty
                                ? Icons.hourglass_top_rounded
                                : state.voiceErrorText.isNotEmpty
                                ? Icons.error_outline_rounded
                                : Icons.auto_awesome,
                            size: 14,
                            color:
                                state.voiceErrorText.isNotEmpty &&
                                    state.lastVoiceReply.isEmpty
                                ? AppColors.amber
                                : AppColors.cyan,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              state.voiceDisplayText,
                              maxLines: 6,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color:
                                    state.voiceErrorText.isNotEmpty &&
                                        state.lastVoiceReply.isEmpty
                                    ? AppColors.amber
                                    : AppColors.textHi,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (state.lastVoiceReply.isNotEmpty &&
                              state.voiceProcessingText.isEmpty &&
                              state.voiceErrorText.isEmpty &&
                              !state.voiceBusy)
                            IconButton(
                              tooltip: state.speakingReply
                                  ? (zh ? '停止播报' : 'Stop speech')
                                  : (zh ? '播放回复' : 'Play reply'),
                              onPressed: state.replayVoiceReply,
                              icon: state.speakingReply && state.speechLoading
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : Icon(
                                      state.speakingReply
                                          ? Icons.stop_circle_outlined
                                          : Icons.volume_up_rounded,
                                      color: AppColors.cyan,
                                      size: 20,
                                    ),
                            ),
                        ],
                      ),
                      if (state.lastVoiceReply.isNotEmpty &&
                          (state.voiceProcessingText.isNotEmpty ||
                              state.voiceErrorText.isNotEmpty)) ...[
                        const SizedBox(height: 5),
                        Text(
                          state.voiceErrorText.isNotEmpty
                              ? state.voiceErrorText
                              : state.voiceProcessingText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: state.voiceErrorText.isNotEmpty
                                ? AppColors.amber
                                : AppColors.textLo,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        // AI 角色人设 2×2
        Text(
          s.aiRoleTitle,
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
          itemCount: kAiRoles.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            mainAxisExtent: 108,
          ),
          itemBuilder: (context, i) {
            final r = kAiRoles[i];
            final sel = r.id == state.aiRoleId;
            return Material(
              color: sel ? r.color.withValues(alpha: 0.14) : AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () {
                  HapticFeedback.selectionClick();
                  state.updateAiSettings(roleId: r.id);
                },
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: sel ? r.color : AppColors.border,
                      width: sel ? 1.5 : 1,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(r.icon, size: 19, color: r.color),
                          const Spacer(),
                          if (sel)
                            Icon(Icons.check_circle, size: 16, color: r.color),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        r.name(zh),
                        style: const TextStyle(
                          color: AppColors.textHi,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 3),
                      Expanded(
                        child: Text(
                          r.desc(zh),
                          style: const TextStyle(
                            color: AppColors.textLo,
                            fontSize: 10.5,
                            height: 1.3,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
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
        // 播报音色
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text(
            zh ? '自动播报 AI 回复' : 'Speak AI replies',
            style: const TextStyle(color: AppColors.textHi, fontSize: 13),
          ),
          subtitle: Text(
            zh ? '由手机播放，使用下方选定音色' : 'Play on phone with your selected voice',
            style: const TextStyle(color: AppColors.textLo, fontSize: 11),
          ),
          value: state.autoSpeak,
          onChanged: state.setAutoSpeak,
        ),
        Text(
          s.aiToneTitle,
          style: const TextStyle(
            color: AppColors.textHi,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            children: [
              for (var i = 0; i < kVoiceTones.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                _ToneRow(
                  tone: kVoiceTones[i],
                  zh: zh,
                  selected: state.aiToneId == kVoiceTones[i].id,
                  playing: state.playingToneId == kVoiceTones[i].id,
                  loading:
                      state.playingToneId == kVoiceTones[i].id &&
                      state.speechLoading,
                  previewLabel: s.previewTone,
                  stopLabel: s.stopPreview,
                  onSelect: () {
                    HapticFeedback.selectionClick();
                    state.updateAiSettings(toneId: kVoiceTones[i].id);
                  },
                  onTogglePreview: () {
                    HapticFeedback.selectionClick();
                    state.toggleTonePreview(kVoiceTones[i].id);
                  },
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        // 长期对话记忆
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
                  const Icon(
                    Icons.psychology_rounded,
                    size: 19,
                    color: AppColors.online,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.aiMemoryTitle,
                          style: const TextStyle(
                            color: AppColors.textHi,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          s.aiMemorySub,
                          style: const TextStyle(
                            color: AppColors.textLo,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: q.longTermMemory,
                    onChanged: (v) => state.updateAiSettings(longTermMemory: v),
                  ),
                ],
              ),
              if (q.longTermMemory && q.memorySummary(zh).isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceHi,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          q.memorySummary(zh),
                          style: const TextStyle(
                            color: AppColors.textLo,
                            fontSize: 11.5,
                            height: 1.4,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: state.clearAiMemory,
                        child: Text(
                          s.clearMemory,
                          style: const TextStyle(
                            color: AppColors.accent,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        // 套餐与 AI 用量额度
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
                  const Icon(
                    Icons.workspace_premium_rounded,
                    size: 19,
                    color: AppColors.amber,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      s.aiQuotaTitle,
                      style: const TextStyle(
                        color: AppColors.textHi,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (!state.demoMode && state.canControl)
                    IconButton(
                      tooltip: zh ? '刷新套餐与用量' : 'Refresh plan and usage',
                      onPressed: state.loadingQuota
                          ? null
                          : () => state.refreshQuota(),
                      icon: state.loadingQuota
                          ? const SizedBox.square(
                              dimension: 17,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh, size: 21),
                    ),
                  if (q.expireDate != '--')
                    Text(
                      '${s.expireAt} ${q.expireDate}',
                      style: const TextStyle(
                        color: AppColors.textLo,
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: AppColors.amber.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  q.planName(zh),
                  style: const TextStyle(
                    color: AppColors.amber,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _QuotaBar(
                label: s.todayUsage,
                used: q.todayUsed,
                limit: q.todayLimit,
                color: AppColors.cyan,
              ),
              const SizedBox(height: 10),
              _QuotaBar(
                label: s.monthUsage,
                used: q.monthUsed,
                limit: q.monthLimit,
                color: AppColors.online,
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _showRedeemDialog(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.textHi,
                        side: const BorderSide(color: AppColors.border),
                        backgroundColor: AppColors.surfaceHi,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(
                        Icons.confirmation_number_outlined,
                        size: 17,
                        color: AppColors.amber,
                      ),
                      label: Text(
                        s.redeemCode,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => _showPlansSheet(context),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.accent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.card_membership_rounded, size: 17),
                      label: Text(
                        s.viewPlans,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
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

  Future<void> _showRedeemDialog(BuildContext context) async {
    final ctrl = TextEditingController();
    final s = state.s;
    final zh = state.zh;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(s.redeemCode, style: const TextStyle(fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(
            hintText: zh ? '例如：AURORA-2027-8888' : 'e.g. AURORA-2027-8888',
            filled: true,
            fillColor: AppColors.surfaceHi,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: AppColors.border),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () async {
              final ok = await state.redeemActivationCode(ctrl.text);
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
            child: Text(s.confirm),
          ),
        ],
      ),
    );
    ctrl.dispose();
  }

  Future<void> _showPlansSheet(BuildContext context) {
    final s = state.s;
    final zh = state.zh;
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                s.planModalTitle,
                style: const TextStyle(
                  color: AppColors.textHi,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _PlanCard(
                      title: zh ? '畅聊月卡' : 'Monthly',
                      price: zh ? '¥19 / 月' : r'$2.99 / mo',
                      desc: zh
                          ? '1,500 次/月 · 全音色'
                          : '1,500 req/mo · All voices',
                      highlight: false,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _PlanCard(
                      title: zh ? '尊享年卡' : 'Annual',
                      price: zh ? '¥168 / 年' : r'$24.99 / yr',
                      desc: zh ? '2,000 次/月 · 长期记忆' : '2,000 req/mo · Memory',
                      badge: zh ? '省 26%' : 'SAVE 26%',
                      highlight: true,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.surfaceHi,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.info_outline,
                      size: 16,
                      color: AppColors.cyan,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        s.planModalNote,
                        style: const TextStyle(
                          color: AppColors.textLo,
                          fontSize: 11.5,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _showRedeemDialog(context);
                  },
                  child: Text(s.redeemCode),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color color;

  const _Badge({required this.icon, required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(
              color: color,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _VoiceChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _VoiceChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      onPressed: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      avatar: const Icon(
        Icons.play_arrow_rounded,
        size: 16,
        color: AppColors.cyan,
      ),
      label: Text(
        label,
        style: const TextStyle(color: AppColors.textHi, fontSize: 12),
      ),
      backgroundColor: AppColors.surfaceHi,
      side: const BorderSide(color: AppColors.border),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    );
  }
}

class _ToneRow extends StatelessWidget {
  final VoiceTone tone;
  final bool zh;
  final bool selected;
  final bool playing;
  final bool loading;
  final String previewLabel;
  final String stopLabel;
  final VoidCallback onSelect;
  final VoidCallback onTogglePreview;

  const _ToneRow({
    required this.tone,
    required this.zh,
    required this.selected,
    required this.playing,
    required this.loading,
    required this.previewLabel,
    required this.stopLabel,
    required this.onSelect,
    required this.onTogglePreview,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onSelect,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              size: 19,
              color: selected ? AppColors.cyan : AppColors.textLo,
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          tone.name(zh),
                          style: const TextStyle(
                            color: AppColors.textHi,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceHi,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          tone.langTag,
                          style: const TextStyle(
                            color: AppColors.textLo,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    tone.sample(zh),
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
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: onTogglePreview,
              style: TextButton.styleFrom(
                backgroundColor: playing
                    ? AppColors.cyan.withValues(alpha: 0.2)
                    : AppColors.surfaceHi,
                foregroundColor: playing ? AppColors.cyan : AppColors.textHi,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: loading
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      playing ? Icons.stop_rounded : Icons.volume_up_rounded,
                      size: 15,
                    ),
              label: Text(
                playing ? stopLabel : previewLabel,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuotaBar extends StatelessWidget {
  final String label;
  final int used;
  final int limit;
  final Color color;

  const _QuotaBar({
    required this.label,
    required this.used,
    required this.limit,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final ratio = limit > 0 ? (used / limit).clamp(0.0, 1.0) : 0.0;
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: const TextStyle(color: AppColors.textLo, fontSize: 12),
            ),
            Text(
              limit > 0 ? '$used / $limit' : '—',
              style: const TextStyle(
                color: AppColors.textHi,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: 7,
            backgroundColor: AppColors.surfaceHi,
            color: ratio > 0.85 ? AppColors.accent : color,
          ),
        ),
      ],
    );
  }
}

class _PlanCard extends StatelessWidget {
  final String title;
  final String price;
  final String desc;
  final String? badge;
  final bool highlight;

  const _PlanCard({
    required this.title,
    required this.price,
    required this.desc,
    this.badge,
    required this.highlight,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: highlight
            ? AppColors.accent.withValues(alpha: 0.14)
            : AppColors.surfaceHi,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: highlight ? AppColors.accent : AppColors.border,
          width: highlight ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: AppColors.textHi,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              if (badge != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.accent,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    badge!,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            price,
            style: TextStyle(
              color: highlight ? AppColors.amber : AppColors.textHi,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            desc,
            style: const TextStyle(color: AppColors.textLo, fontSize: 11),
          ),
        ],
      ),
    );
  }
}
