import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// 視覺基調跟輕小說文庫客戶端保持一致：玻璃卡片、暖白/墨黑雙主題、嗶哩粉點綴。
const Color mangaSeed = Color(0xFFFB7299);

ThemeData mangaTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: mangaSeed,
    brightness: brightness,
  );
  final isDark = brightness == Brightness.dark;
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: brightness,
  );

  // 小字在手機上至少使用 14 個邏輯像素，仍由系統套用使用者的字級。
  final text = base.textTheme;
  final phoneText = text.copyWith(
    labelSmall: text.labelSmall?.copyWith(
      fontSize: 14,
      height: 1.35,
      letterSpacing: .1,
    ),
    labelMedium: text.labelMedium?.copyWith(
      fontSize: 14,
      height: 1.35,
      letterSpacing: .1,
    ),
    labelLarge: text.labelLarge?.copyWith(fontSize: 15, height: 1.35),
    bodySmall: text.bodySmall?.copyWith(fontSize: 14, height: 1.4),
    bodyMedium: text.bodyMedium?.copyWith(fontSize: 15, height: 1.4),
    titleSmall: text.titleSmall?.copyWith(fontSize: 16, height: 1.35),
    titleMedium: text.titleMedium?.copyWith(fontSize: 17, height: 1.35),
  );

  return base.copyWith(
    textTheme: phoneText,
    scaffoldBackgroundColor: isDark
        ? const Color(0xFF0E0F12)
        : const Color(0xFFF7F5F2),
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      systemOverlayStyle: isDark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      centerTitle: false,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: base.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: 0.2,
        color: scheme.onSurface,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: isDark ? const Color(0xFF16181D) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: isDark
          ? Colors.white.withValues(alpha: 0.06)
          : Colors.black.withValues(alpha: 0.04),
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      labelStyle: phoneText.labelMedium,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: isDark
          ? const Color(0xFF14161B)
          : Colors.white.withValues(alpha: 0.92),
      indicatorColor: scheme.primary.withValues(alpha: 0.16),
      height: 68,
      labelTextStyle: WidgetStatePropertyAll(phoneText.labelMedium),
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      elevation: 0,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: phoneText.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    snackBarTheme: base.snackBarTheme.copyWith(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.primary.withValues(alpha: 0.14),
    ),
  );
}

/// 通用頁面留白，跟卡片圓角節奏一致。
const EdgeInsets kPagePadding = EdgeInsets.fromLTRB(16, 8, 16, 24);
