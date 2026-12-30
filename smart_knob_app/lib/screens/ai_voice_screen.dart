import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/knob_models.dart';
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
    if (text.isEmpty || !state.canSendVoiceText) return;
    _chatCtrl.clear();
    FocusScope.of(context).unfocus();
    await state.sendVoiceText(text);
  }

  Future<void> _choose(bool voice) async {
    final id = state.boundDeviceId;
    final value = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (_) => _SoundPicker(state: state, voice: voice),
    );
    if (!mounted) return;
    if (state.playingToneId != null) await state.stopSpeech();
    if (!mounted ||
        value == null ||
        state.boundDeviceId != id ||
        !state.canEditVoice) {
      return;
    }
    if (voice && value != state.aiToneId) state.updateAiSettings(toneId: value);
    if (!voice && value != state.aiRoleId) {
      state.updateAiSettings(roleId: value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = state.s;
    final zh = state.zh;
    final q = state.aiQuota;
    final onlineAi = state.aiEnabled && state.hardwareVoiceOnline;

    final tone = kVoiceTones.firstWhere(
      (t) => t.id == state.aiToneId,
      orElse: () => kVoiceTones.first,
    );
    final role = kAiRoles.firstWhere(
      (r) => r.id == state.aiRoleId,
      orElse: () => kAiRoles.first,
    );
    final fls = state.isEp50 || state.telemetry.knobFw.toLowerCase().startsWith('fls32');
    final live = onlineAi && state.canControl;
    final wake = state.wakeStatus;
    final supportsWake = fls && live && wake.isNotEmpty;
    final muted = state.instrument.value(2) == 0;
    final ready =
        wake == tone.id && !state.aiConfigPending && !state.aiConfigDiverged;
    final wakeInfo = muted
        ? (zh ? (state.isEp50 ? '方屏静音，调高音量即可听到回复' : '圆屏静音，调高音量即可听到回复') : 'Raise device volume to hear replies')
        : state.aiConfigDiverged
        ? (zh ? '等待云端确认音色' : 'Waiting for cloud confirmation')
        : wake == 'legacy'
        ? (zh ? '更新语音服务后可同步唤醒音色' : 'Update the server for matching wake audio')
        : wake == 'error'
        ? (zh ? '唤醒音下载失败，暂用提示音' : 'Wake audio unavailable. Using a chime.')
        : ready
        ? (zh ? '唤醒和对话已使用同一音色' : 'Wake and chat voices match')
        : (zh ? '正在准备唤醒音，暂用提示音' : 'Preparing wake voice. Using a chime.');
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 13, 16, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: (live ? AppColors.cyan : AppColors.border).withValues(
                alpha: live ? .36 : 1,
              ),
            ),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xff122b3b), Color(0xff141b28), AppColors.surface],
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.graphic_eq_rounded,
                    size: 30,
                    color: AppColors.cyan,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          fls ? (zh ? '小北同学' : 'Xiaobei') : s.aiOnlineTitle,
                          style: const TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textHi,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          !state.isConnected
                              ? (zh ? '请先连接设备' : 'Connect your device')
                              : !state.aiEnabled
                              ? (zh ? '语音已关闭' : 'Voice off')
                              : live
                              ? (zh ? '设备语音在线' : 'Voice online')
                              : (zh ? '语音未连接' : 'Voice offline'),
                          style: TextStyle(
                            fontSize: 12,
                            color: live ? AppColors.online : AppColors.textLo,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch.adaptive(
                    value: state.aiEnabled,
                    activeTrackColor: AppColors.online,
                    onChanged: state.canEditVoice
                        ? (v) => state.updateAiSettings(enabled: v)
                        : null,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                fls
                    ? (zh
                          ? '喊「小北同学」唤醒，说「拜拜」退出'
                          : 'Say “Xiao Bei Tong Xue” to start. Say goodbye to exit.')
                    : s.aiOnlineSub,
                style: const TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: Color(0xffadbdcf),
                ),
              ),
              if (supportsWake || (muted && live))
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      Icon(
                        muted
                            ? Icons.volume_off_rounded
                            : ready
                            ? Icons.check_circle_rounded
                            : Icons.info_outline_rounded,
                        color: muted || wake == 'error'
                            ? AppColors.amber
                            : ready
                            ? AppColors.online
                            : AppColors.cyan,
                        size: 15,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          wakeInfo,
                          style: const TextStyle(
                            color: AppColors.textHi,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      if (wake == 'error' &&
                          state.canEditVoice &&
                          !state.aiConfigPending)
                        TextButton(
                          onPressed: () => state.updateAiSettings(),
                          child: Text(zh ? '重试' : 'Retry'),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 10),
              const Divider(height: 1, color: Color(0xff2b3b4c)),
              _ChoiceLink(
                icon: Icons.multitrack_audio_rounded,
                ink: AppColors.cyan,
                title: zh ? '音色' : 'Voice',
                value: tone.name(zh),
                onTap: () => _choose(true),
              ),
              _ChoiceLink(
                icon: role.icon,
                ink: role.color,
                title: zh ? '角色' : 'Persona',
                value: role.name(zh),
                onTap: () => _choose(false),
              ),
              if (state.canControl && state.instrument.value(2) != null)
                _DialVolume(state: state),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (state.aiConfigPending || state.aiConfigDiverged)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              state.aiConfigPending
                  ? (zh ? '正在同步设备和云端' : 'Syncing device and cloud')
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
                    Icons.forum_outlined,
                    size: 19,
                    color: AppColors.cyan,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      zh ? '对话' : 'Chat',
                      style: const TextStyle(
                        color: AppColors.textHi,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (state.voiceActive)
                    Text(
                      zh ? '设备对话中' : 'On device',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.online,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),

              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _chatCtrl,
                      textInputAction: TextInputAction.send,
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
                    onPressed: state.canSendVoiceText ? _sendChat : null,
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
        if (!state.needsFrontPairing && state.canControl)
        ExpansionTile(
          key: const PageStorageKey('voice-shortcuts'),
          tilePadding: const EdgeInsets.symmetric(horizontal: 6),
          title: Text(
            s.quickVoiceTest,
            style: const TextStyle(
              color: AppColors.textHi,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          leading: const Icon(Icons.bolt_rounded, color: AppColors.amber),
          childrenPadding: const EdgeInsets.only(bottom: 10),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _VoiceChip(
                  label: zh ? '进营地只留氛围灯' : 'Camp ambient only',
                  onTap: () => state.sendVoiceText(
                    zh ? '进营地了只留氛围灯' : 'Camp mode, ambient only',
                  ),
                ),
                _VoiceChip(
                  label: zh ? '白光亮度 50%' : 'White brightness 50%',
                  onTap: () => state.sendVoiceText(
                    zh ? '白光亮度调到50%' : 'Set white brightness 50%',
                  ),
                ),
                _VoiceChip(
                  label: zh ? '打开娱乐模式' : 'Start party mode',
                  onTap: () =>
                      state.sendVoiceText(zh ? '打开娱乐模式' : 'Enable party mode'),
                ),
                _VoiceChip(
                  label: zh ? '全部关闭' : 'Turn all off',
                  onTap: () => state.sendVoiceText(
                    zh ? '把射灯全关了' : 'Turn off all lights',
                  ),
                ),
                if (state.hasCampModule)
                  _VoiceChip(
                    label: zh ? '打开帐篷控制' : 'Open camp gear',
                    onTap: () => state.sendVoiceText(
                      zh ? '打开帐篷控制页面' : 'Open roof tent controls',
                    ),
                  ),
              ],
            ),
          ],
        ),
        // 播报音色
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text(
            zh ? '手机自动朗读' : 'Speak AI replies',
            style: const TextStyle(color: AppColors.textHi, fontSize: 13),
          ),
          subtitle: Text(
            zh ? '只影响手机，设备音量独立调节' : 'Device volume is independent',
            style: const TextStyle(color: AppColors.textLo, fontSize: 11),
          ),
          activeTrackColor: AppColors.online,
          value: state.autoSpeak,
          onChanged: state.setAutoSpeak,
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
                    activeTrackColor: AppColors.online,
                    value: q.longTermMemory,
                    onChanged: state.canEditVoice
                        ? (v) => state.updateAiSettings(longTermMemory: v)
                        : null,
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
                  if (state.canControl)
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

class _DialVolume extends StatefulWidget {
  const _DialVolume({required this.state});
  final AppState state;
  @override
  State<_DialVolume> createState() => _DialVolumeState();
}

class _DialVolumeState extends State<_DialVolume> {
  double? drag;
  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final level = drag ?? (st.instrument.value(2) ?? 0).toDouble();
    return Row(
      children: [
        Icon(
          level == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
          color: level == 0 ? AppColors.amber : AppColors.online,
          size: 20,
        ),
        const SizedBox(width: 8),
        Text(
          st.zh ? (st.isEp50 ? '方屏音量' : '圆屏音量') : 'Device volume',
          style: const TextStyle(color: AppColors.textLo, fontSize: 13),
        ),
        Expanded(
          child: Slider(
            min: 0,
            max: 100,
            value: level,
            activeColor: AppColors.online,
            semanticFormatterCallback: (v) => '${v.round()}%',
            onChanged: (x) => setState(() => drag = x),
            onChangeEnd: (x) {
              setState(() => drag = null);
              if (st.canControl) {
                st.instrument.adjust(2, x.round());
              }
            },
          ),
        ),
        Text(
          '${level.round()}%',
          style: const TextStyle(
            color: AppColors.textHi,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class _ChoiceLink extends StatelessWidget {
  const _ChoiceLink({
    required this.icon,
    required this.ink,
    required this.title,
    required this.value,
    required this.onTap,
  });
  final IconData icon;
  final Color ink;
  final String title, value;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Row(
          children: [
            Icon(icon, color: ink, size: 19),
            const SizedBox(width: 8),
            Text(
              title,
              style: const TextStyle(color: AppColors.textLo, fontSize: 13),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: const TextStyle(
                  color: AppColors.textHi,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 4),
            const Icon(
              Icons.chevron_right_rounded,
              color: AppColors.textLo,
              size: 19,
            ),
          ],
        ),
      ),
    ),
  );
}

// Selection lives in the sheet. Preview, closing and filtering have no BLE or
// settings side effects. Only the bottom action commits one change.
class _SoundPicker extends StatefulWidget {
  const _SoundPicker({required this.state, required this.voice});
  final AppState state;
  final bool voice;
  @override
  State<_SoundPicker> createState() => _SoundPickerState();
}

class _SoundPickerState extends State<_SoundPicker> {
  AppState get st => widget.state;
  late final String device = st.boundDeviceId;
  late final String original = widget.voice ? st.aiToneId : st.aiRoleId;
  late String candidate = original;
  Set<String>? available;
  bool failed = false;
  int category = 0;
  final scroll = ScrollController();
  @override
  void initState() {
    super.initState();
    if (widget.voice) _load();
  }

  Future<void> _load() async {
    try {
      final voices = await st.availableTones();
      if (mounted) {
        setState(() {
          available = voices;
          failed = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          available = kVoiceTones.take(4).map((t) => t.id).toSet();
          failed = true;
        });
      }
    }
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  void _select(String id) {
    if (st.playingToneId != null && st.playingToneId != id) st.stopSpeech();
    HapticFeedback.selectionClick();
    setState(() => candidate = id);
  }

  @override
  Widget build(BuildContext context) {
    final voice = widget.voice;
    return ListenableBuilder(
      listenable: st,
      builder: (context, _) {
        final zh = st.zh;
        final canSave =
            st.canEditVoice &&
            st.boundDeviceId == device &&
            !st.aiConfigPending &&
            (!voice || (available?.contains(candidate) ?? false));
        final selected = voice
            ? kVoiceTones
                  .firstWhere(
                    (t) => t.id == candidate,
                    orElse: () => kVoiceTones.first,
                  )
                  .name(zh)
            : kAiRoles
                  .firstWhere(
                    (r) => r.id == candidate,
                    orElse: () => kAiRoles.first,
                  )
                  .name(zh);
        final visible = kVoiceTones
            .where(
              (t) =>
                  (available?.contains(t.id) ?? false) &&
                  switch (category) {
                    1 => t.female && !t.english,
                    2 => !t.female && !t.english,
                    3 => t.english,
                    _ => true,
                  },
            )
            .toList();
        final filters = zh
            ? ['全部', '女声', '男声', '英语']
            : ['All', 'Female', 'Male', 'EN'];
        final canPreview =
            st.canEditVoice &&
            st.boundDeviceId == device &&
            !st.voiceActive &&
            !st.voiceBusy;
        return SafeArea(
          top: false,
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * (voice ? .83 : .75),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      height: 4,
                      width: 36,
                      decoration: BoxDecoration(
                        color: AppColors.border,
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          voice
                              ? (zh ? '选择音色' : 'Choose voice')
                              : (zh ? '对话风格' : 'Choose persona'),
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textHi,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                        tooltip: zh ? '取消' : 'Cancel',
                      ),
                    ],
                  ),
                  Text(
                    !st.canEditVoice || st.boundDeviceId != device
                        ? (zh
                              ? '连接设备并完成同步后可修改'
                              : 'Connect and sync the device to edit.')
                        : voice
                        ? (zh
                              ? '试听由手机播放，确认后同步唤醒和对话音色。'
                              : 'Preview on your phone. Apply to wake and chat together.')
                        : (zh
                              ? '角色决定回复风格，音色保持不变。'
                              : 'Changes speaking style only.'),
                    style: const TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: AppColors.textLo,
                    ),
                  ),
                  if (voice) ...[
                    const SizedBox(height: 12),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (var i = 0; i < filters.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(right: 7),
                              child: ChoiceChip(
                                showCheckmark: false,
                                selected: category == i,
                                selectedColor: AppColors.cyan,
                                backgroundColor: AppColors.surfaceHi,
                                side: BorderSide.none,
                                labelStyle: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: category == i
                                      ? AppColors.bg
                                      : AppColors.textHi,
                                ),
                                label: Text(filters[i]),
                                onSelected: (_) {
                                  if (scroll.hasClients) scroll.jumpTo(0);
                                  if (st.playingToneId != null) st.stopSpeech();
                                  setState(() => category = i);
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (failed)
                      TextButton(
                        onPressed: _load,
                        child: Text(
                          zh
                              ? '音色列表加载失败，点此重试'
                              : 'Voice list unavailable. Retry',
                        ),
                      ),
                  ],
                  const SizedBox(height: 8),
                  Expanded(
                    child: voice && available == null
                        ? const Center(child: CircularProgressIndicator())
                        : ListView.separated(
                            controller: scroll,
                            padding: const EdgeInsets.only(bottom: 10),
                            itemCount: voice ? visible.length : kAiRoles.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (context, i) {
                              final t = voice ? visible[i] : null;
                              final r = voice ? null : kAiRoles[i];
                              final id = t?.id ?? r!.id;
                              final active = id == candidate;
                              final playing = id == st.playingToneId;
                              final ink = r?.color ?? AppColors.cyan;
                              final name = t?.name(zh) ?? r!.name(zh);
                              final parts = name.split(' · ');
                              final info = voice ? parts.first : r!.desc(zh);
                              return Material(
                                color: active
                                    ? ink.withValues(alpha: .11)
                                    : AppColors.surfaceHi,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                  side: BorderSide(
                                    color: active ? ink : Colors.transparent,
                                  ),
                                ),
                                child: InkWell(
                                  onTap: () => _select(id),
                                  borderRadius: BorderRadius.circular(16),
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      12,
                                      11,
                                      8,
                                      11,
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          active
                                              ? Icons.check_circle_rounded
                                              : (r?.icon ??
                                                    Icons
                                                        .radio_button_off_rounded),
                                          size: 21,
                                          color: active
                                              ? ink
                                              : AppColors.textLo,
                                        ),
                                        const SizedBox(width: 11),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                parts.last,
                                                style: const TextStyle(
                                                  color: AppColors.textHi,
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 15,
                                                ),
                                              ),
                                              const SizedBox(height: 3),
                                              Text(
                                                id == original
                                                    ? (zh
                                                          ? '当前 · $info'
                                                          : 'Current · $info')
                                                    : info,
                                                style: const TextStyle(
                                                  color: Color(0xffadbdcf),
                                                  fontSize: 12.5,
                                                  height: 1.38,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        if (t != null)
                                          IconButton(
                                            tooltip: playing
                                                ? (zh ? '停止试听' : 'Stop preview')
                                                : "${zh ? '试听' : 'Preview'} ${parts.last}",
                                            style: IconButton.styleFrom(
                                              backgroundColor: AppColors.bg,
                                              foregroundColor: AppColors.cyan,
                                              minimumSize: const Size(44, 44),
                                            ),
                                            onPressed: canPreview || playing
                                                ? () => st.toggleTonePreview(id)
                                                : null,
                                            icon: playing && st.speechLoading
                                                ? const SizedBox.square(
                                                    dimension: 18,
                                                    child:
                                                        CircularProgressIndicator(
                                                          strokeWidth: 2,
                                                        ),
                                                  )
                                                : Icon(
                                                    playing
                                                        ? Icons.stop_rounded
                                                        : Icons
                                                              .play_arrow_rounded,
                                                  ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed:
                        canSave &&
                            candidate != original &&
                            (!voice || visible.any((t) => t.id == candidate))
                        ? () => Navigator.of(context).pop(candidate)
                        : null,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                      backgroundColor: AppColors.cyan,
                      foregroundColor: AppColors.bg,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Text(
                      "${candidate == original ? (zh ? '已使用' : 'Current') : (zh ? '使用' : 'Apply')}  ${selected.split(' · ').last}",
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
