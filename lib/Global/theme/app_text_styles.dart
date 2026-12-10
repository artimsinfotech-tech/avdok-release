import 'package:material_ui/material_ui.dart';

class AppTextStyles {
  const AppTextStyles._();

  /// App-wide UI font, bundled via the `fonts:` section of pubspec.yaml.
  static const String fontFamily = 'Inter';

  static TextStyle _baseStyle({
    required double size,
    required FontWeight weight,
    required double height,
    Color? color,
  }) {
    return TextStyle(
      fontFamily: fontFamily,
      fontSize: size,
      fontWeight: weight,
      height: height,
      color: color,
    );
  }

  static TextTheme getTextTheme([Color? textColor]) {
    return TextTheme(
      headlineLarge: _baseStyle(
        size: 32,
        weight: FontWeight.w700,
        height: 1.2,
        color: textColor,
      ),
      headlineMedium: _baseStyle(
        size: 26,
        weight: FontWeight.w600,
        height: 1.25,
        color: textColor,
      ),
      headlineSmall: _baseStyle(
        size: 24,
        weight: FontWeight.w600,
        height: 1.3,
        color: textColor,
      ),
      titleLarge: _baseStyle(
        size: 20,
        weight: FontWeight.w600,
        height: 1.3,
        color: textColor,
      ),
      titleMedium: _baseStyle(
        size: 16,
        weight: FontWeight.w600,
        height: 1.4,
        color: textColor,
      ),
      bodyLarge: _baseStyle(
        size: 16,
        weight: FontWeight.w400,
        height: 1.5,
        color: textColor,
      ),
      bodyMedium: _baseStyle(
        size: 14,
        weight: FontWeight.w400,
        height: 1.5,
        color: textColor,
      ),
      bodySmall: _baseStyle(
        size: 12,
        weight: FontWeight.w400,
        height: 1.4,
        color: textColor,
      ),
      labelLarge: _baseStyle(
        size: 14,
        weight: FontWeight.w600,
        height: 1.3,
        color: textColor,
      ),
      labelMedium: _baseStyle(
        size: 12,
        weight: FontWeight.w600,
        height: 1.3,
        color: textColor,
      ),
      labelSmall: _baseStyle(
        size: 10,
        weight: FontWeight.w600,
        height: 1.2,
        color: textColor,
      ),
    );
  }
}
