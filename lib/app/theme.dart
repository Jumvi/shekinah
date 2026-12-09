import 'package:flutter/material.dart';

/// Couleurs de la maquette : bleu nuit pour la structure, orange pour l'action.
class AppColors {
  static const navy = Color(0xFF14213D);
  static const navySoft = Color(0xFF24345A);
  static const accent = Color(0xFFE07A1F);
  static const accentSoft = Color(0xFFFDF0E4);
  static const background = Color(0xFFF4F5F7);
  static const line = Color(0xFFE3E6EB);
  static const ink = Color(0xFF1B2333);
  static const muted = Color(0xFF5B6472);
  static const success = Color(0xFF1F8A4C);
  static const successSoft = Color(0xFFE6F4EC);
  static const warning = Color(0xFF9A6700);
  static const warningSoft = Color(0xFFFEF6E4);
  static const danger = Color(0xFFC0392B);
  static const dangerSoft = Color(0xFFFBEAEA);
  static const info = Color(0xFF2563EB);
  static const infoSoft = Color(0xFFE8F0FE);
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.navy,
    primary: AppColors.navy,
    secondary: AppColors.accent,
    surface: Colors.white,
    error: AppColors.danger,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme);
  return base.copyWith(
    scaffoldBackgroundColor: AppColors.background,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.navy,
      foregroundColor: Colors.white,
      elevation: 0,
      centerTitle: false,
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.line),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.accent,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.ink,
        minimumSize: const Size.fromHeight(48),
        side: const BorderSide(color: AppColors.line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.line)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
    ),
    chipTheme: base.chipTheme.copyWith(
      selectedColor: AppColors.navy,
      secondarySelectedColor: AppColors.navy,
      checkmarkColor: Colors.white,
      side: const BorderSide(color: AppColors.line),
      shape: const StadiumBorder(),
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: AppColors.accentSoft,
    ),
    navigationRailTheme: const NavigationRailThemeData(
      backgroundColor: Colors.white,
      indicatorColor: AppColors.accentSoft,
    ),
    dividerTheme: const DividerThemeData(color: AppColors.line, space: 1),
  );
}
