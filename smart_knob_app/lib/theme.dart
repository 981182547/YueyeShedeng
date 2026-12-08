import 'package:flutter/material.dart';

/// 暗黑越野视觉系统 —— 延续 Aurora Spotlight 基因，新增科技青与状态色。
class AppColors {
  static const bg = Color(0xFF0A0C10);
  static const surface = Color(0xFF141820);
  static const surfaceHi = Color(0xFF1D222D);
  static const border = Color(0xFF2A303D);

  static const accent = Color(0xFFFF3B30); // 越野红
  static const cyan = Color(0xFF38BDF8); // 智能/AI 青蓝
  static const amber = Color(0xFFFFB020); // 氛围/警示金
  static const online = Color(0xFF34D399); // 在线/正常绿
  static const offline = Color(0xFF6B7280); // 离线灰

  static const textHi = Color(0xFFF3F5F9);
  static const textLo = Color(0xFF8C96A8);

  /// 灯光渲染色
  static const lightWhite = Color(0xFFEAF2FF);
  static const lightYellow = Color(0xFFFFB020);
}

ThemeData buildTheme() {
  const scheme = ColorScheme.dark(
    primary: AppColors.accent,
    secondary: AppColors.cyan,
    surface: AppColors.surface,
    onPrimary: Colors.white,
    onSurface: AppColors.textHi,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.bg,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      titleTextStyle: TextStyle(
        color: AppColors.textHi,
        fontSize: 17,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.6,
      ),
      iconTheme: IconThemeData(color: AppColors.textHi),
    ),
    dividerTheme: const DividerThemeData(color: AppColors.border, thickness: 1),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? Colors.white : AppColors.textLo,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? AppColors.accent
            : AppColors.surfaceHi,
      ),
      trackOutlineColor: WidgetStateProperty.all(AppColors.border),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: AppColors.surfaceHi,
      contentTextStyle: TextStyle(color: AppColors.textHi, fontSize: 13),
      behavior: SnackBarBehavior.floating,
    ),
  );
}
