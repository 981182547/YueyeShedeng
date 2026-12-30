import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/device_picker.dart';
import '../widgets/power_icon.dart';
import 'ai_voice_screen.dart';
import 'camp_screen.dart';
import 'device_screen.dart';
import 'dials_screen.dart';
import '../features/ep50/desktop.dart';
import 'lights_screen.dart';

/// 主框架：常驻顶栏（品牌、电量、蓝牙连接、电源、中/EN）+ 4 Tab IndexedStack。
class MainShell extends StatefulWidget {
  final AppState state;
  const MainShell({super.key, required this.state});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  // Keep logical page IDs stable when the optional camping tab appears.
  int _tab = 0;
  int _pageId(int index) =>
      !widget.state.hasCampModule && index > 0 ? index + 1 : index;

  @override
  void initState() {
    super.initState();
    widget.state.onNavigateTab = (idx) {
      if (!mounted) return;
      FocusManager.instance.primaryFocus?.unfocus();
      if (widget.state.camp.isMoving) widget.state.stopMotorJog();
      final maxIdx = widget.state.hasCampModule ? 4 : 3;
      setState(() => _tab = _pageId(idx.clamp(0, maxIdx)));
    };
  }

  @override
  void dispose() {
    widget.state.onNavigateTab = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return ListenableBuilder(
      listenable: st,
      builder: (context, _) {
        final s = st.s;
        final tel = st.telemetry;
        final hasCamp = st.hasCampModule;
        final round = st.showDials;
        final pages = <Widget>[
          LightsScreen(state: st),
          if (hasCamp) CampScreen(state: st),
          if (st.isEp50)
            Ep50Desktop(st,key: ValueKey(st.ep50.session))
          else if (round)
            DialsScreen(state: st)
          else
            Center(child: Text(!st.isConnected
                  ? (st.zh ? '连接设备后显示对应的屏幕设置' : 'Connect to see display settings.')
                  : st.hasRoundDisplay
                      ? (st.zh ? '正在识别屏幕…' : 'Identifying display…')
                      : (st.zh ? '暂不支持此屏幕型号' : 'Unsupported display'))),
          AiVoiceScreen(state: st),
          DeviceScreen(state: st),
        ];
        final destinations = <NavigationDestination>[
          NavigationDestination(
            icon: const Icon(Icons.lightbulb_outline_rounded),
            selectedIcon: const Icon(
              Icons.lightbulb_rounded,
              color: AppColors.accent,
            ),
            label: s.tabLights,
          ),
          if (hasCamp)
            NavigationDestination(
              icon: const Icon(Icons.holiday_village_outlined),
              selectedIcon: const Icon(
                Icons.holiday_village_rounded,
                color: AppColors.accent,
              ),
              label: s.tabCamp,
            ),
          NavigationDestination(
            icon: Icon(round ? Icons.watch_outlined : Icons.monitor_outlined),
            selectedIcon: Icon(
              round ? Icons.watch_rounded : Icons.monitor_rounded,
              color: AppColors.accent,
            ),
            label: round ? s.tabDials : st.isEp50
                ? (st.zh ? '桌面' : 'Desktop')
                : (st.zh ? '屏幕' : 'Display'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.graphic_eq_outlined),
            selectedIcon: const Icon(
              Icons.graphic_eq_rounded,
              color: AppColors.accent,
            ),
            label: s.tabAi,
          ),
          NavigationDestination(
            icon: const Icon(Icons.settings_input_component_outlined),
            selectedIcon: const Icon(
              Icons.settings_input_component_rounded,
              color: AppColors.accent,
            ),
            label: s.tabDevice,
          ),
        ];
        final safeTab = hasCamp || _tab == 0 ? _tab : _tab - 1;
        final bleDot = st.canControl
            ? AppColors.online
            : st.conn == ConnState.disconnected
            ? AppColors.offline
            : AppColors.amber;
        final compact =
            MediaQuery.sizeOf(context).width < 380 ||
            MediaQuery.textScalerOf(context).scale(12) > 14;
        final bleText = st.linkLabel;

        final shell = Scaffold(
          appBar: AppBar(
            titleSpacing: 12,
            title: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.asset(
                      'assets/brand/ridgedial.png',
                      width: 24,
                      height: 24,
                      excludeFromSemantics: true,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    s.appTitle,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.4,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              // 旋钮电量（连接后展示）
              if (st.isConnected && tel.batteryBars != null &&
                  MediaQuery.sizeOf(context).width >= 320) ...[
                _TopChip(
                  onTap: () => showDialPower(context, st),
                  bg: Colors.transparent,
                  border: Colors.transparent,
                  child: DialBattery(tel, zh: st.zh),
                ),
                const SizedBox(width: 5),
              ],
              // 蓝牙状态按钮
              _TopChip(
                onTap: () => showDevicePicker(context, st),
                bg: AppColors.surface,
                border: st.isConnected
                    ? bleDot.withValues(alpha: 0.6)
                    : AppColors.border,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6.5,
                      height: 6.5,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: bleDot,
                      ),
                    ),
                    const SizedBox(width: 4),
                    if (compact)
                      Tooltip(
                        message: bleText,
                        child: Icon(
                          Icons.bluetooth_rounded,
                          size: 17,
                          color: bleDot,
                        ),
                      )
                    else
                      Text(
                        bleText,
                        style: const TextStyle(
                          color: AppColors.textHi,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 5),
              if (st.canControl && st.synced && !st.needsFrontPairing) ...[
                // 总开关
                _TopChip(
                  onTap: !st.canControl || !st.synced
                      ? null
                      : () {
                          HapticFeedback.mediumImpact();
                          st.togglePower();
                        },
                  bg: st.allDark
                      ? AppColors.surface
                      : AppColors.accent.withValues(alpha: 0.22),
                  border: st.allDark ? AppColors.border : AppColors.accent,
                  padding: const EdgeInsets.all(5.5),
                  child: Icon(
                    Icons.power_settings_new_rounded,
                    size: 21,
                    color: st.allDark ? AppColors.textLo : AppColors.accent,
                  ),
                ),
                const SizedBox(width: 5),
              ],
              // 中 / EN 切换
              _TopChip(
                onTap: () {
                  HapticFeedback.selectionClick();
                  st.toggleLang();
                },
                bg: AppColors.surface,
                border: AppColors.border,
                child: Text(
                  st.zh ? 'EN' : '中',
                  style: const TextStyle(
                    color: AppColors.textLo,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 10),
            ],
          ),
          body: IndexedStack(index: safeTab, children: pages),
          bottomNavigationBar: Container(
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: AppColors.border)),
            ),
            child: NavigationBar(
              height: 64,
              backgroundColor: AppColors.surface,
              indicatorColor: AppColors.accent.withValues(alpha: 0.18),
              selectedIndex: safeTab,
              onDestinationSelected: (i) {
                FocusManager.instance.primaryFocus?.unfocus();
                HapticFeedback.selectionClick();
                if (st.camp.isMoving) st.stopMotorJog();
                setState(() => _tab = _pageId(i));
              },
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              destinations: destinations,
            ),
          ),
        );
        // Keep reconnect available after the display goes offline.
        return AbsorbPointer(
          absorbing: st.otaInstalling && st.isConnected,
          child: shell,
        );
      },
    );
  }
}

class _TopChip extends StatelessWidget {
  final VoidCallback? onTap;
  final Color bg;
  final Color border;
  final EdgeInsetsGeometry padding;
  final Widget child;

  const _TopChip({
    required this.onTap,
    required this.bg,
    required this.border,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            alignment: Alignment.center,

            padding: padding,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: border),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}
