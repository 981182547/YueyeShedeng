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
        final pages = <Widget>[
          LightsScreen(state: st),
          if (hasCamp) CampScreen(state: st),
          DialsScreen(state: st),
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
            icon: const Icon(Icons.watch_outlined),
            selectedIcon: const Icon(
              Icons.watch_rounded,
              color: AppColors.accent,
            ),
            label: s.tabDials,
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

        return Scaffold(
          appBar: AppBar(
            titleSpacing: 12,
            title: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    s.appTitle,
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.8,
                    ),
                  ),
                  if (!compact) ...[
                    const SizedBox(width: 5),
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
                        s.proTag,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              // 旋钮电量（连接后展示）
              if (st.isConnected &&
                  MediaQuery.sizeOf(context).width >= 320) ...[
                _TopChip(
                  onTap: () => showDialPower(context, st),
                  bg: AppColors.surface,
                  border: AppColors.border,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DialBattery(tel, width: 21, zh: st.zh),
                      const SizedBox(width: 4),
                      Text(
                        tel.batteryPct == null ? '--' : '${tel.batteryPct}%',
                        style: const TextStyle(
                          color: AppColors.textHi,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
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
