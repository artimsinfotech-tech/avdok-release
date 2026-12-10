import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/user_model.dart';
import 'globals.dart';

/// Outcome of a PIN check.
enum PinCheckStatus {
  /// Correct PIN.
  ok,

  /// The server has no PIN for this user (removed on another device): there
  /// is nothing to unlock with, so the lock should simply lift.
  noPin,

  /// Wrong PIN; [PinCheck.attemptsLeft] before a temporary block.
  wrong,

  /// Too many wrong tries; [PinCheck.retryAfter] until the next one.
  locked,

  /// No connection and no offline copy on this device.
  offline,

  /// Anything else; [PinCheck.message] says what.
  error,
}

class PinCheck {
  const PinCheck(
    this.status, {
    this.attemptsLeft,
    this.retryAfter,
    this.message,
  });

  final PinCheckStatus status;
  final int? attemptsLeft;
  final Duration? retryAfter;
  final String? message;
}

/// Result of a PIN change (set / remove) or of requesting its email code.
class PinActionResult {
  const PinActionResult.success() : ok = true, message = null;
  const PinActionResult.failure(this.message) : ok = false;

  final bool ok;
  final String? message;
}

/// The PIN lock's one source of truth, the same on web, macOS and Windows
/// (mobile uses biometrics and never calls this).
///
/// The server keeps only a bcrypt hash of the PIN (migration
/// 20261207200000_server_side_pin.sql): the app never receives the PIN, every
/// check goes to `verify_my_pin` (5 wrong tries block it for 10 minutes), and
/// setting / removing it needs an email code issued and checked server-side
/// (edge function `pin_otp`).
///
/// Desktop apps also work offline, so after each successful online check
/// macOS / Windows keep a salted PBKDF2 copy of the PIN in local storage and
/// fall back to it only when the server cannot be reached. Web never keeps
/// one: anyone with DevTools could read it.
class PinService {
  PinService._();

  static SupabaseClient get _supa => Supabase.instance.client;

  /// Placeholder the email templates carry; `pin_otp` puts the code there.
  static const otpPlaceholder = '{{OTP}}';

  static const _verifierKeyPrefix = 'pin_offline_verifier_';
  static const _iterations = 60000;
  static const _timeout = Duration(seconds: 12);

  static bool get _keepsOfflineCopy => !kIsWeb;

  // Offline tries are limited too, per app run.
  static int _offlineFailures = 0;
  static DateTime? _offlineBlockedUntil;

  // ── Unlock ─────────────────────────────────────────────────────────────

  static Future<PinCheck> verify(String userId, String pin) async {
    final Map<String, dynamic> res;
    try {
      final raw = await _supa
          .rpc('verify_my_pin', params: {'p_pin': pin})
          .timeout(_timeout);
      res = Map<String, dynamic>.from(raw as Map);
    } on PostgrestException catch (e) {
      // The database has not been migrated yet (function missing): the PIN
      // is still in the profile in plain text, so check it the old way.
      if (_isMissingFunction(e)) return _verifyLegacy(pin);
      debugPrint('verify_my_pin failed: ${e.message}');
      return const PinCheck(
        PinCheckStatus.error,
        message: 'Could not check your PIN. Please try again.',
      );
    } catch (e) {
      // No connection (or the request timed out).
      debugPrint('verify_my_pin unreachable: $e');
      return _verifyOffline(userId, pin);
    }

    switch (res['error']) {
      case null when res['ok'] == true:
        _offlineFailures = 0;
        _offlineBlockedUntil = null;
        if (_keepsOfflineCopy) await _saveOfflineCopy(userId, pin);
        return const PinCheck(PinCheckStatus.ok);
      case 'NO_PIN':
        await clearOfflineCopy(userId);
        return const PinCheck(PinCheckStatus.noPin);
      case 'WRONG_PIN':
        return PinCheck(
          PinCheckStatus.wrong,
          attemptsLeft: (res['attempts_left'] as num?)?.toInt(),
        );
      case 'LOCKED':
        return PinCheck(
          PinCheckStatus.locked,
          retryAfter: Duration(
            seconds: (res['retry_after_seconds'] as num?)?.toInt() ?? 600,
          ),
        );
      case 'UNAUTHORIZED':
        return const PinCheck(
          PinCheckStatus.error,
          message:
              'Your session has expired. Please log out and sign in again.',
        );
      default:
        return const PinCheck(
          PinCheckStatus.error,
          message: 'Could not check your PIN. Please try again.',
        );
    }
  }

  static PinCheck _verifyLegacy(String pin) {
    final legacy = Globals.userDetails?.pin;
    if (legacy == null) return const PinCheck(PinCheckStatus.noPin);
    final ok =
        pin == legacy.toString().padLeft(4, '0') || pin == legacy.toString();
    return PinCheck(ok ? PinCheckStatus.ok : PinCheckStatus.wrong);
  }

  static Future<PinCheck> _verifyOffline(String userId, String pin) async {
    if (!_keepsOfflineCopy) return const PinCheck(PinCheckStatus.offline);
    final blockedUntil = _offlineBlockedUntil;
    if (blockedUntil != null && DateTime.now().isBefore(blockedUntil)) {
      return PinCheck(
        PinCheckStatus.locked,
        retryAfter: blockedUntil.difference(DateTime.now()),
      );
    }
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString('$_verifierKeyPrefix$userId');
    if (stored == null) return const PinCheck(PinCheckStatus.offline);
    final parts = stored.split(':');
    if (parts.length != 3) return const PinCheck(PinCheckStatus.offline);
    final iterations = int.tryParse(parts[0]) ?? _iterations;
    final salt = base64Decode(parts[1]);
    final expected = base64Decode(parts[2]);
    final actual = await compute(
      _deriveIsolate,
      _DeriveArgs(pin, salt, iterations),
    );
    if (_constantTimeEquals(actual, expected)) {
      _offlineFailures = 0;
      return const PinCheck(PinCheckStatus.ok);
    }
    _offlineFailures++;
    if (_offlineFailures >= 5) {
      _offlineFailures = 0;
      _offlineBlockedUntil = DateTime.now().add(const Duration(minutes: 10));
      return const PinCheck(
        PinCheckStatus.locked,
        retryAfter: Duration(minutes: 10),
      );
    }
    return PinCheck(PinCheckStatus.wrong, attemptsLeft: 5 - _offlineFailures);
  }

  /// One-time move for desktop installs upgrading from the plain-text PIN:
  /// while the old value is still in the local profile cache, turn it into
  /// the offline copy so the app can still be unlocked offline right after
  /// the update. No-op on web or when a copy already exists.
  static Future<void> adoptLegacyPin(String userId) async {
    if (!_keepsOfflineCopy) return;
    final legacy = Globals.userDetails?.pin;
    if (legacy == null) return;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.containsKey('$_verifierKeyPrefix$userId')) return;
    await _saveOfflineCopy(userId, legacy.toString().padLeft(4, '0'));
  }

  static Future<void> _saveOfflineCopy(String userId, String pin) async {
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final hash = await compute(
      _deriveIsolate,
      _DeriveArgs(pin, salt, _iterations),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      '$_verifierKeyPrefix$userId',
      '$_iterations:${base64Encode(salt)}:${base64Encode(hash)}',
    );
  }

  static Future<void> clearOfflineCopy(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_verifierKeyPrefix$userId');
  }

  // ── Set / change / remove ──────────────────────────────────────────────

  /// Emails a 6-digit code to the signed-in account. [purpose] is `set` or
  /// `remove`; [html] must contain [otpPlaceholder].
  static Future<PinActionResult> requestOtp({
    required String purpose,
    required String subject,
    required String html,
  }) async {
    try {
      final response = await _supa.functions.invoke(
        'pin_otp',
        body: {'purpose': purpose, 'subject': subject, 'html': html},
      );
      final data = response.data;
      if (data is Map && data['success'] == true) {
        return const PinActionResult.success();
      }
      return PinActionResult.failure(_otpRequestMessage(data));
    } on FunctionException catch (e) {
      return PinActionResult.failure(_otpRequestMessage(e.details));
    } catch (e) {
      debugPrint('pin_otp failed: $e');
      return const PinActionResult.failure(
        'Could not send the verification code. Check your connection.',
      );
    }
  }

  static String _otpRequestMessage(Object? data) {
    if (data is Map && data['error'] == 'OTP_TOO_SOON') {
      return 'Please wait a few seconds before requesting another code.';
    }
    if (data is Map && data['message'] is String) {
      return data['message'] as String;
    }
    return 'Could not send the verification code. Please try again.';
  }

  /// Saves [pin] as the user's PIN, confirmed by the emailed [otp].
  static Future<PinActionResult> setPin({
    required String userId,
    required String pin,
    required String otp,
  }) async {
    final result = await _call('set_my_pin', {'p_pin': pin, 'p_otp': otp});
    if (result.ok) {
      final user = Globals.userDetails;
      if (user != null) {
        Globals.userDetails = _withPin(user, enabled: true, timeout: 15);
      }
      if (_keepsOfflineCopy) await _saveOfflineCopy(userId, pin);
    }
    return result;
  }

  /// Removes the user's PIN, confirmed by the emailed [otp].
  static Future<PinActionResult> removePin({
    required String userId,
    required String otp,
  }) async {
    final result = await _call('remove_my_pin', {'p_otp': otp});
    if (result.ok) {
      final user = Globals.userDetails;
      if (user != null) {
        Globals.userDetails = _withPin(user, enabled: false, timeout: null);
      }
      await clearOfflineCopy(userId);
    }
    return result;
  }

  static Future<PinActionResult> _call(
    String fn,
    Map<String, dynamic> params,
  ) async {
    try {
      final raw = await _supa.rpc(fn, params: params).timeout(_timeout);
      final res = Map<String, dynamic>.from(raw as Map);
      if (res['ok'] == true) return const PinActionResult.success();
      return PinActionResult.failure(_actionMessage(res['error'] as String?));
    } catch (e) {
      debugPrint('$fn failed: $e');
      return const PinActionResult.failure(
        'Something went wrong. Check your connection and try again.',
      );
    }
  }

  static String _actionMessage(String? code) => switch (code) {
    'OTP_INVALID' => 'Invalid verification code. Please try again.',
    'OTP_EXPIRED' =>
      'The verification code has expired. Please request a new one.',
    'OTP_TOO_MANY_ATTEMPTS' =>
      'Too many wrong codes. Please request a new verification code.',
    'OTP_NOT_REQUESTED' => 'Please request a verification code first.',
    'INVALID_PIN' => 'PIN must be exactly 4 digits.',
    'UNAUTHORIZED' => 'Your session has expired. Please sign in again.',
    _ => 'Something went wrong. Please try again.',
  };

  static bool _isMissingFunction(PostgrestException e) =>
      e.code == 'PGRST202' || e.code == '42883';

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}

/// Copy of [user] with the PIN state the server just confirmed. Built from
/// JSON so screen_timeout can also be cleared (copyWith cannot set null).
UserModel _withPin(
  UserModel user, {
  required bool enabled,
  required int? timeout,
}) => UserModel.fromJson(
  user.toJson()
    ..['pin'] = null
    ..['pin_enabled'] = enabled
    ..['screen_timeout'] = timeout,
);

class _DeriveArgs {
  const _DeriveArgs(this.pin, this.salt, this.iterations);
  final String pin;
  final List<int> salt;
  final int iterations;
}

// PBKDF2-HMAC-SHA256, one 32-byte block.
List<int> _deriveIsolate(_DeriveArgs args) {
  final hmac = Hmac(sha256, utf8.encode(args.pin));
  var block = hmac.convert([...args.salt, 0, 0, 0, 1]).bytes;
  final result = List<int>.from(block);
  for (var i = 1; i < args.iterations; i++) {
    block = hmac.convert(block).bytes;
    for (var j = 0; j < result.length; j++) {
      result[j] ^= block[j];
    }
  }
  return result;
}
