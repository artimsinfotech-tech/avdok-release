import 'package:material_ui/material_ui.dart';

class AppColors {
  const AppColors._();

  // Light Theme Palette
  static const Color lightPrimary = Color(0xFF1A1A1A);
  static const Color lightOnPrimary = Color(0xFFFFFFFF);
  static const Color lightSecondary = Color(0xFF7C9CB4);
  static const Color lightOnSecondary = Color(0xFFFFFFFF);
  static const Color lightAccent = Color(0xFFFF852F);
  static const Color lightBackground = Color(0xFFFFFFFF);
  static const Color lightSurface = Color(0xFFF5F5F5);
  static const Color lightOnSurface = Color(0xFF1A1A1A);
  static const Color lightPrimaryText = Color(0xFF1A1A1A);
  static const Color lightSecondaryText = Color(0xFF666666);
  static const Color lightHint = Color(0xFFA0A0A0);
  static const Color lightError = Color(0xFFB00020);
  static const Color lightOnError = Color(0xFFFFFFFF);
  static const Color lightSuccess = Color(0xFF4A6741);
  static const Color lightDivider = Color(0xFFE0E0E0);
  static const Color lightTransparent = Color(0x00000000);

  // Dark Theme Palette
  static const Color darkPrimary = Color(0xFFF5F5F5);
  static const Color darkOnPrimary = Color(0xFF1A1A1A);
  static const Color darkSecondary = Color(0xFF7C9CB4);
  static const Color darkOnSecondary = Color(0xFFFFFFFF);
  static const Color darkAccent = Color(0xFFFF852F);
  static const Color darkBackground = Color.fromARGB(255, 13, 13, 13);
  static const Color darkSurface = Color(0xFF1A1A1A);
  static const Color darkOnSurface = Color(0xFFF5F5F5);
  static const Color darkPrimaryText = Color(0xFFF5F5F5);
  static const Color darkSecondaryText = Color(0xFFA0A0A0);
  static const Color darkHint = Color(0xFF666666);
  static const Color darkError = Color(0xFFCF6679);
  static const Color darkOnError = Color(0xFF1A1A1A);
  static const Color darkSuccess = Color(0xFF4A6741);
  static const Color darkDivider = Color(0xFF2C2C2C);
  static const Color darkTransparent = Color(0x00000000);

  static ColorScheme lightColorScheme = const ColorScheme.light(
    primary: lightPrimary,
    onPrimary: lightOnPrimary,
    secondary: lightSecondary,
    onSecondary: lightOnSecondary,
    tertiary: lightAccent,
    surface: lightSurface,
    onSurface: lightOnSurface,
    error: lightError,
    onError: lightOnError,
    outline: lightDivider,
  );

  static ColorScheme darkColorScheme = const ColorScheme.dark(
    primary: darkPrimary,
    onPrimary: darkOnPrimary,
    secondary: darkSecondary,
    onSecondary: darkOnSecondary,
    tertiary: darkAccent,
    surface: darkSurface,
    onSurface: darkOnSurface,
    error: darkError,
    onError: darkOnError,
    outline: darkDivider,
  );
}
