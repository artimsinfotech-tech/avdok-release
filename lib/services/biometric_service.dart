import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:local_auth/local_auth.dart';

class BiometricService {
  static const String _biometricEnabledKey = 'biometricEnabled';

  static final LocalAuthentication _auth = LocalAuthentication();
  static final ValueNotifier<bool> isBiometricEnabled = ValueNotifier<bool>(
    false,
  );

  /// Initialize the service by loading the saved preference.
  static Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    isBiometricEnabled.value = prefs.getBool(_biometricEnabledKey) ?? false;
  }

  /// Check if the device has biometric hardware and it is enrolled.
  static Future<bool> canAuthenticate() async {
    final bool canAuthenticateWithBiometrics = await _auth.canCheckBiometrics;
    final bool canAuthenticate =
        canAuthenticateWithBiometrics || await _auth.isDeviceSupported();
    return canAuthenticate;
  }

  /// Trigger the biometric authentication prompt
  static Future<bool> authenticate({
    String localizedReason = 'Authenticate to access the app',
  }) async {
    try {
      final bool didAuthenticate = await _auth.authenticate(
        localizedReason: localizedReason,
        biometricOnly: false,
        persistAcrossBackgrounding: true,
      );
      return didAuthenticate;
    } catch (e) {
      debugPrint('Error during biometric authentication: $e');
      return false;
    }
  }

  /// Toggle the biometric lock setting
  static Future<void> setBiometricEnabled(bool enabled) async {
    isBiometricEnabled.value = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_biometricEnabledKey, enabled);
  }
}
