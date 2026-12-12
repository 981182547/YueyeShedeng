import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/device_picker.dart';
import 'ai_voice_screen.dart';
import 'camp_screen.dart';
import 'device_screen.dart';
import 'dials_screen.dart';
import 'lights_screen.dart';

/// 主框架：常驻顶栏（品牌、Demo 切换、电量、蓝牙连接、电源、中/EN）+ 4 Tab IndexedStack。
class MainShell extends StatefulWidget {
  final AppState state;
  const MainShell({super.key, required this.state});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    widget.state.onNavigateTab = (idx) {
      if (!mounted) return;
      final maxIdx = widget.state.hasCampModule ? 4 : 3;
      setState(() => _tab = idx.clamp(0, maxIdx));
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
            selectedIcon:
                const Icon(Icons.lightbulb_rounded, color: AppColors.accent),
            label: s.tabLights,
          ),
          if (hasCamp)
            NavigationDestination(
              icon: const Icon(Icons.holiday_village_outlined),
              selectedIcon: const Icon(Icons.holiday_village_rounded,
                  color: AppColors.accent),
              label: s.tabCamp,
            ),
          NavigationDestination(
            icon: const Icon(Icons.watch_outlined),
            selectedIcon:
                const Icon(Icons.watch_rounded, color: AppColors.accent),
            label: s.tabDials,
          ),
          NavigationDestination(
            icon: const Icon(Icons.graphic_eq_outlined),
            selectedIcon: const Icon(Icons.graphic_eq_rounded,
                color: AppColors.accent),
            label: s.tabAi,
          ),
          NavigationDestination(
            icon: const Icon(Icons.settings_input_component_outlined),
            selectedIcon: const Icon(Icons.settings_input_component_rounded,
                color: AppColors.accent),
            label: s.tabDevice,
          ),
        ];
        final safeTab = _tab.clamp(0, pages.length - 1);
        final deviceTabIdx = pages.length - 1;
        final bleDot = st.demoMode
            ? AppColors.cyan
            : switch (st.conn) {
                ConnState.connected => AppColors.online,
                ConnState.connecting => AppColors.amber,
                ConnState.disconnected => AppColors.offline,
              };
        final bleText = st.demoMode
            ? s.demoMode
            : switch (st.conn) {
                ConnState.connected => s.connected,
                ConnState.connecting => s.connecting,
                ConnState.disconnected => s.disconnected,
              };

        return Scaffold(
          appBar: AppBar(
            titleSpacing: 12,
            title: Row(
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
                const SizedBox(width: 5),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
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
            ),
            actions: [
              // 1 键 Demo 演示切换
              _TopChip(
                onTap: () {
                  HapticFeedback.selectionClick();
                  st.setDemoMode(!st.demoMode);
                },
                bg: st.demoMode
                    ? AppColors.cyan.withValues(alpha: 0.2)
                    : AppColors.surface,
                border: st.demoMode ? AppColors.cyan : AppColors.border,
                child: Text(
                  s.demoMode,
                  style: TextStyle(
                    color: st.demoMode ? AppColors.cyan : AppColors.textLo,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              // 旋钮电量（连接后展示）
              if (st.isConnected) ...[
                _TopChip(
                  onTap: () => setState(() => _tab = deviceTabIdx),
                  bg: AppColors.surface,
                  border: AppColors.border,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        tel.charging
                            ? Icons.battery_charging_full_rounded
                            : Icons.battery_std_rounded,
                        size: 13,
                        color: tel.batteryPct == null
                            ? AppColors.textLo
                            : tel.batteryPct! < 20
                            ? AppColors.accent
                            : AppColors.online,
                      ),
                      Text(
                        tel.batteryPct == null ? '--' : '${tel.batteryPct}%',
                        style: const TextStyle(
                          color: AppColors.textHi,
                          fontSize: 10.5,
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
                    Text(
                      bleText,
                      style: const TextStyle(
                        color: AppColors.textHi,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 5),
              // 总开关
              _TopChip(
                onTap: () {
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
                  size: 15,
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
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 10),
            ],
          ),
          body: Column(
            children: [
              if (st.demoMode)
                Material(
                  color: AppColors.cyan.withValues(alpha: 0.14),
                  child: InkWell(
                    onTap: () => st.setDemoMode(false),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: AppColors.cyan.withValues(alpha: 0.35),
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.science_outlined,
                            size: 13,
                            color: AppColors.cyan,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              s.demoBanner,
                              style: const TextStyle(
                                color: AppColors.cyan,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: IndexedStack(
                  index: safeTab,
                  children: pages,
                ),
              ),
            ],
          ),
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
                HapticFeedback.selectionClick();
                if (st.camp.isMoving) st.stopMotorJog();
                setState(() => _tab = i);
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
  final VoidCallback onTap;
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
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: border),
          ),
          child: child,
        ),
      ),
    );
  }
}
