import 'dart:js_interop';
import 'package:flutter/foundation.dart';

@JS('setFavicon')
external void _setFavicon(bool isDark);

void updateFavicon(bool isDark) {
  try {
    _setFavicon(isDark);
  } catch (e) {
    debugPrint('Favicon sync failed: $e');
  }
}
