import 'package:flutter/material.dart';

class AppColors {
  static const brand = Color(0xFF1F6FEB);
  static const brandDark = Color(0xFF0B3D91);
  static const urgent = Color(0xFFE5484D);
  static const success = Color(0xFF2E9E5B);
  static const warning = Color(0xFFF5A524);
  static const neutral = Color(0xFF6B7280);

  static Color status(String status) => switch (status) {
        'new' => brand,
        'in_progress' => warning,
        'done' => success,
        'cancelled' => neutral,
        _ => neutral,
      };

  static Color role(String role) => switch (role) {
        'admin' => const Color(0xFF7C3AED),
        'manager' => const Color(0xFF0E7490),
        'dispatcher' => brand,
        'mechanic' => const Color(0xFF15803D),
        _ => neutral,
      };
}

ThemeData buildTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.brand,
    brightness: brightness,
    primary: AppColors.brand,
    error: AppColors.urgent,
  );
  final base = ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    brightness: brightness,
    visualDensity: VisualDensity.standard,
    scaffoldBackgroundColor: isDark ? const Color(0xFF14181F) : const Color(0xFFF5F7FB),
  );
  return base.copyWith(
    appBarTheme: AppBarTheme(
      backgroundColor: isDark ? const Color(0xFF1B202A) : Colors.white,
      foregroundColor: isDark ? Colors.white : const Color(0xFF111827),
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 19,
        fontWeight: FontWeight.w600,
        color: isDark ? Colors.white : const Color(0xFF111827),
      ),
    ),
    cardTheme: CardThemeData(
      color: isDark ? const Color(0xFF1B202A) : Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: isDark ? const Color(0xFF2A3140) : const Color(0xFFE4E8F0)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: isDark ? const Color(0xFF232A36) : Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: isDark ? const Color(0xFF2A3140) : const Color(0xFFD7DEEA)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: isDark ? const Color(0xFF2A3140) : const Color(0xFFD7DEEA)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.brand, width: 1.6),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      side: BorderSide.none,
    ),
    dividerTheme: DividerThemeData(
      color: isDark ? const Color(0xFF2A3140) : const Color(0xFFE4E8F0),
      space: 1,
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
