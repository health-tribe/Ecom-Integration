import 'package:flutter/material.dart';

/// Scoped Customer Care theme preserving Figma brand tokens:
/// Primary #14AE5C, DM Sans Bold 22 px buttons, corner radius 20 px, min 48 px height.
/// Never mutates the host application's global ThemeData.
class CareTheme {
  static const primary = Color(0xFF14AE5C);
  static const ink = Color(0xFF182620);
  static const muted = Color(0xFF52625A);
  static const accent = Color(0xFF0D6B3E);
  static const surface = Color(0xFFF5F8F6);
  static const pale = Color(0xFFEAF6EE);
  static const border = Color(0xFFE0E8E3);
  static const danger = Color(0xFFA12C27);
  static const dangerSurface = Color(0xFFFDEDEC);
  static const warning = Color(0xFF8A5A00);
  static const warningSurface = Color(0xFFFFF6DE);
  static const buttonRadius = 20.0;
  static const buttonTextSize = 22.0;
  static const buttonHeight = 48.0;

  static ThemeData of(ThemeData base) {
    final textTheme = base.textTheme.apply(bodyColor: ink, displayColor: ink);
    return base.copyWith(
      scaffoldBackgroundColor: Colors.white,
      colorScheme: base.colorScheme.copyWith(
        primary: primary,
        secondary: accent,
        secondaryContainer: pale,
        onSecondaryContainer: accent,
        surface: Colors.white,
        onSurface: ink,
        onPrimary: Colors.white,
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? primary : Colors.white,
        ),
        checkColor: WidgetStateProperty.all(Colors.white),
      ),
      chipTheme: base.chipTheme.copyWith(
        selectedColor: pale,
        checkmarkColor: accent,
        side: const BorderSide(color: border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      textTheme: textTheme,
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.white,
        foregroundColor: ink,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: Colors.white,
          minimumSize: const Size.fromHeight(buttonHeight),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          textStyle:
              textTheme.titleLarge?.copyWith(
                fontSize: buttonTextSize,
                fontWeight: FontWeight.w700,
              ) ??
              const TextStyle(
                fontSize: buttonTextSize,
                fontWeight: FontWeight.w700,
              ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(buttonRadius),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: ink,
          minimumSize: const Size.fromHeight(48),
          side: const BorderSide(color: border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(buttonRadius),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: accent),
        ),
      ),
    );
  }
}
