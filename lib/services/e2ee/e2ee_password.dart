import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../globals.dart';
import 'e2ee.dart';
import 'e2ee_crypto.dart';
import 'e2ee_login_kdf.dart';

/// Email + password sign-in where the password also protects the user's
/// encryption keys (see [E2eeLoginKdf]). Supabase only ever receives the
/// derived login secret, never the password.
///
/// The password's encryption key is kept on this device (next to the
/// unlocked keys and the decrypted local data, see [E2ee]) so keys can be
/// created and opened without asking again, and is wiped on logout with
/// the other `e2ee.v1.` entries ([E2ee.forgetDevice]).
class E2eePassword {
  E2eePassword._();

  static SupabaseClient get _supa => Supabase.instance.client;

  /// User metadata flag: the account still has the starting password and
  /// must choose its own before using the app.
  static const mustChangeFlag = 'must_change_password';

  static const _keyPrefix = 'e2ee.v1.login.';
  static const _rewrapPrefix = 'e2ee.v1.rewrap.';

  static bool mustChangePassword(User? user) =>
      user?.userMetadata?[mustChangeFlag] == true;

  static String _email(String email) => E2eeLoginKdf.normalizeEmail(email);

  // ── The password's encryption key on this device ─────────────────────

  static Future<void> _remember(String email, List<int> encKey) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyPrefix + _email(email), E2eeCrypto.b64(encKey));
  }

  static Future<void> _forget(String email) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyPrefix + _email(email));
  }

  /// The encryption key of the signed-in user's password, when this device
  /// has it (it was typed here since the last logout).
  static Future<Uint8List?> currentEncKey() async {
    final email = _supa.auth.currentUser?.email;
    if (email == null) return null;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyPrefix + _email(email));
    return raw == null ? null : E2eeCrypto.unb64(raw);
  }

  // ── Sign in / sign up ─────────────────────────────────────────────────

  /// Signs in. Throws [AuthException] (wrong email or password, email not
  /// confirmed, ...).
  static Future<void> signIn(String email, String password) async {
    final s = await E2eeLoginKdf.derive(email, password);
    // Saved before signing in: the sign-in event starts the post-login
    // work (and the encryption check) at once.
    await _remember(email, s.encKey);
    try {
      await _supa.auth
          .signInWithPassword(email: _email(email), password: s.loginSecret)
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      await _forget(email);
      rethrow;
    }
  }

  /// Whether the email already has a confirmed account (an account whose
  /// email was never confirmed does not count).
  static Future<bool> emailIsRegistered(String email) async {
    final res = await _supa
        .rpc('email_is_registered', params: {'p_email': _email(email)})
        .timeout(const Duration(seconds: 20));
    return res == true;
  }

  /// Step 1 of creating an account: emails the 6-digit code. The account has
  /// a throwaway password until [finishSignUp] sets the real one, so nobody
  /// can use it (or take over an existing account) in between. False when the
  /// email already has an account.
  static Future<bool> startSignUp(String email) async {
    final rnd = Random.secure();
    final throwaway = E2eeCrypto.b64(
      List<int>.generate(32, (_) => rnd.nextInt(256)),
    );
    final res = await _supa.auth
        .signUp(email: _email(email), password: 'av1.$throwaway')
        .timeout(const Duration(seconds: 20));
    // A confirmed account is answered with an empty user, nothing is sent.
    return !(res.user?.identities?.isEmpty ?? false);
  }

  /// Step 3: sets the verified account's password (and with it the keys'
  /// protection) and clears the "choose a password" flag.
  static Future<void> finishSignUp(String email, String password) async {
    final s = await E2eeLoginKdf.derive(email, password);
    await _supa.auth
        .updateUser(
          UserAttributes(
            password: s.loginSecret,
            data: {mustChangeFlag: false},
          ),
        )
        .timeout(const Duration(seconds: 20));
    await _remember(email, s.encKey);
  }

  /// Confirms a new account with the 6-digit code from the email.
  /// Signs in with no usable password yet ([finishSignUp] sets it).
  static Future<void> verifySignUpCode(String email, String code) async {
    await _supa.auth
        .verifyOTP(email: _email(email), token: code, type: OtpType.signup)
        .timeout(const Duration(seconds: 20));
  }

  static Future<void> resendSignUpCode(String email) async {
    await _supa.auth
        .resend(type: OtpType.signup, email: _email(email))
        .timeout(const Duration(seconds: 20));
  }

  // ── Forgot password ───────────────────────────────────────────────────

  /// Emails a 6-digit password reset code (sent only if the account exists;
  /// the answer is the same either way).
  static Future<void> sendResetCode(String email) async {
    await _supa.auth
        .resetPasswordForEmail(_email(email))
        .timeout(const Duration(seconds: 20));
  }

  /// Signs in with the reset [code] and sets [newPassword]. The old
  /// password's keys cannot be opened by the new one: the encryption check
  /// then makes new keys (approval again) or, for an admin, asks for the
  /// recovery key. Throws [AuthException] for a wrong or expired code.
  static Future<void> resetWithCode(
    String email,
    String code,
    String newPassword,
  ) async {
    final s = await E2eeLoginKdf.derive(email, newPassword);
    await _supa.auth
        .verifyOTP(email: _email(email), token: code, type: OtpType.recovery)
        .timeout(const Duration(seconds: 20));
    try {
      await _supa.auth
          .updateUser(
            UserAttributes(
              password: s.loginSecret,
              data: {mustChangeFlag: false},
            ),
          )
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      // Not set: leave no half-reset session behind (the old password still
      // works, and its key must not be replaced by the new one's).
      await _supa.auth.signOut();
      rethrow;
    }
    await _remember(email, s.encKey);
  }

  /// Checks [password] against the signed-in account (by signing in with
  /// it again) and keeps its encryption key on this device. Throws
  /// [E2eeWrongPassword].
  static Future<Uint8List> verify(String password) async {
    final email = _supa.auth.currentUser?.email;
    if (email == null) throw StateError('Please sign in again.');
    final s = await E2eeLoginKdf.derive(email, password);
    try {
      await _supa.auth
          .signInWithPassword(email: _email(email), password: s.loginSecret)
          .timeout(const Duration(seconds: 20));
    } on AuthException catch (e) {
      if (e.statusCode == '400' || e.code == 'invalid_credentials') {
        throw E2eeWrongPassword();
      }
      rethrow;
    }
    await _remember(email, s.encKey);
    return s.encKey;
  }

  // ── Changing the password ─────────────────────────────────────────────

  /// Sets the signed-in user's password to [newPassword] (the first
  /// sign-in, which clears [mustChangeFlag], or a change from Settings) and
  /// protects their encryption keys with it. [oldEncKey] opens the keys when
  /// they are not on this device; by default the key of the password typed
  /// here at sign-in.
  static Future<void> setNewPassword(
    String newPassword, {
    Uint8List? oldEncKey,
  }) async {
    final user = _supa.auth.currentUser;
    final email = user?.email;
    if (user == null || email == null) {
      throw StateError('Please sign in again.');
    }
    final old = oldEncKey ?? await currentEncKey();
    final s = await E2eeLoginKdf.derive(email, newPassword);
    await _supa.auth.updateUser(
      UserAttributes(password: s.loginSecret, data: {mustChangeFlag: false}),
    );
    await _remember(email, s.encKey);
    await _rewrap(user.id, old, s.encKey);
  }

  /// Settings: checks [currentPassword], then sets [newPassword].
  static Future<void> change(String currentPassword, String newPassword) async {
    final old = await verify(currentPassword);
    await setNewPassword(newPassword, oldEncKey: old);
  }

  /// Protects the key pair with the new password's key. A failure (lost
  /// connection) is remembered and retried by [retryPendingRewrap]: until
  /// then other devices could not open the keys with the new password.
  static Future<void> _rewrap(
    String uid,
    Uint8List? oldEncKey,
    Uint8List newEncKey,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      await E2ee.rewrapKeyPair(
        uid: uid,
        firmId: Globals.firmDetails?.id ?? Globals.userDetails?.firmId,
        oldEncKey: oldEncKey,
        newEncKey: newEncKey,
      );
      await prefs.remove(_rewrapPrefix + uid);
    } catch (e) {
      debugPrint('E2eePassword: re-protecting the keys failed: $e');
      if (oldEncKey != null) {
        await prefs.setString(_rewrapPrefix + uid, E2eeCrypto.b64(oldEncKey));
      }
    }
  }

  /// Finishes a re-protection that failed after a password change.
  static Future<void> retryPendingRewrap() async {
    final user = _supa.auth.currentUser;
    if (user == null) return;
    final prefs = await SharedPreferences.getInstance();
    final old = prefs.getString(_rewrapPrefix + user.id);
    final enc = await currentEncKey();
    if (old == null || enc == null) return;
    await _rewrap(user.id, E2eeCrypto.unb64(old), enc);
  }
}
