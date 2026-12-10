import 'dart:convert';
import 'dart:typed_data';

import 'e2ee_crypto.dart';

/// What one Avdok login password turns into (see docs/e2ee/DESIGN.md §2).
///
/// The password itself never leaves the device. Argon2id makes a master key
/// from it, and two independent keys come from that master:
///
/// * [loginSecret] is sent to Supabase Auth as the account's password. The
///   server stores only its bcrypt hash and can never work back to the
///   password or to [encKey].
/// * [encKey] wraps the user's private key (and so, through the member
///   share, the firm key). Only a device that knows the password has it.
class E2eeLoginSecrets {
  const E2eeLoginSecrets({required this.loginSecret, required this.encKey});

  final String loginSecret;
  final Uint8List encKey;
}

/// Pure (no Flutter) so a command-line tool can derive the same secrets, for
/// example to set an account's starting password on the server.
class E2eeLoginKdf {
  E2eeLoginKdf._();

  /// Every existing account starts with this password and must replace it at
  /// the first sign-in (user metadata `must_change_password`).
  static const defaultPassword = '12345678';

  static const minPasswordLength = 8;

  /// Fixed for good: changing any of these makes every stored login secret
  /// unreachable. (A stronger setting needs a versioned scheme, `av2.`.)
  static const params = E2eeKdfParams(
    memoryKiB: 19456,
    iterations: 2,
    parallelism: 1,
  );

  static String normalizeEmail(String email) => email.trim().toLowerCase();

  /// The salt: the account's email, so it is known before signing in. The
  /// same password gives different secrets for different accounts.
  static Future<Uint8List> _salt(String email) async {
    final hash = await E2eeCrypto.sha256(
      utf8.encode('avdok/login/v1|${normalizeEmail(email)}'),
    );
    return Uint8List.fromList(hash.sublist(0, 16));
  }

  static Future<E2eeLoginSecrets> derive(String email, String password) async {
    final master = await E2eeCrypto.passwordKey(
      password,
      await _salt(email),
      params: params,
    );
    final auth = await E2eeCrypto.hkdf(master, 'avdok/login-auth/v1');
    final enc = await E2eeCrypto.hkdf(master, 'avdok/login-enc/v1');
    final hex = auth.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return E2eeLoginSecrets(loginSecret: 'av1.$hex', encKey: enc);
  }

  /// Error text for a new password and its confirmation, or null when fine.
  static String? newPasswordError(String password, String confirm) {
    if (password.length < minPasswordLength) {
      return 'Use at least $minPasswordLength characters.';
    }
    if (password == defaultPassword) {
      return 'Choose a password other than the starting one.';
    }
    if (password != confirm) return 'The two passwords do not match.';
    return null;
  }
}
