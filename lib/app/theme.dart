import 'package:flutter/material.dart';

/// Colors taken from the prototype's Library frame.
abstract final class LphColors {
  static const yellow = Color(0xFFFFC72C);
  static const red = Color(0xFFB81D24);
  static const blue = Color(0xFF0B4FA8);
  static const blueSky = Color(0xFF1565C0);
  static const ink = Color(0xFF1A1A1A);
  static const muted = Color(0xFF6B6B6B);
  static const surface = Color(0xFFFFFFFF);
  static const background = Color(0xFFF6F4EE);
  static const border = Color(0xFFDED9CE);
  static const street = Color(0xFF8A6E5C);
  static const pharma = Color(0xFF2E7D6B);
  static const delivered = Color(0xFF2E7D32);
  static const cancelled = Color(0xFFB71C1C);
  static const placeholder = Color(0xFFE6E2D8);
  static const disabled = Color(0xFFC9C5BB);
}

ThemeData lphTheme() {
  const scheme = ColorScheme.light(
    primary: LphColors.blue,
    onPrimary: Colors.white,
    secondary: LphColors.yellow,
    onSecondary: LphColors.ink,
    surface: LphColors.surface,
    onSurface: LphColors.ink,
    error: LphColors.cancelled,
    onError: Colors.white,
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: LphColors.background,
    appBarTheme: const AppBarTheme(
      backgroundColor: LphColors.surface,
      foregroundColor: LphColors.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      titleTextStyle: TextStyle(
        color: LphColors.ink,
        fontSize: 17,
        fontWeight: FontWeight.w600,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: LphColors.blue,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: LphColors.ink,
        minimumSize: const Size.fromHeight(48),
        side: const BorderSide(color: LphColors.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: LphColors.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: LphColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: LphColors.border),
      ),
      hintStyle: const TextStyle(color: LphColors.muted, fontSize: 14),
    ),
    cardTheme: CardThemeData(
      color: LphColors.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: LphColors.border),
      ),
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: LphColors.surface,
      indicatorColor: Color(0xFFE3EDFA),
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(fontSize: 12, color: LphColors.blue),
      ),
    ),
    dividerTheme: const DividerThemeData(color: LphColors.border, space: 1),
  );
}
