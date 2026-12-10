import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ThemeNotifier extends ValueNotifier<ThemeMode> {
  static const String _themeModeKey = 'themeMode';

  ThemeNotifier([super.initialValue = ThemeMode.system]) {
    _loadThemeMode();
  }

  Future<void> _loadThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    final savedThemeIndex = prefs.getInt(_themeModeKey);

    if (savedThemeIndex != null) {
      if (savedThemeIndex >= 0 && savedThemeIndex < ThemeMode.values.length) {
        value = ThemeMode.values[savedThemeIndex];
      }
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    value = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_themeModeKey, mode.index);
  }
}
