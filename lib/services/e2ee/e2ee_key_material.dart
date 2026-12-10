import 'dart:convert';
import 'dart:typed_data';

import 'e2ee_crypto.dart';

/// The pure key operations of end-to-end encryption: wrapping and unwrapping
/// the user's private key, sharing the firm key with a member, the recovery
/// key. No I/O here; see [E2ee] for the flows.
class E2eeKeyMaterial {
  E2eeKeyMaterial._();

  // ── User private key, sealed by the login password ────────────────────

  static List<int> _userKeyAad(String userId) =>
      utf8.encode('avdok|userkey|$userId');

  /// `kdf` marker of a private key wrapped by the login password's
  /// encryption key ([E2eeLoginSecrets.encKey]), the only kind there is.
  static const loginKdf = {'alg': 'login-v1'};

  /// Whether a stored `kdf` is [loginKdf].
  static bool isLoginWrapped(Map<String, dynamic>? kdf) =>
      kdf?['alg'] == loginKdf['alg'];

  /// The private key wrapped by [encKey] (32 bytes, from the login password).
  static Future<String> wrapPrivateKeyWithKey({
    required String userId,
    required List<int> privateKey,
    required List<int> encKey,
  }) async {
    final box = await E2eeCrypto.encrypt(
      encKey,
      privateKey,
      aad: _userKeyAad(userId),
    );
    return E2eeCrypto.b64(box);
  }

  /// The private key, or throws [E2eeDecryptException] for another
  /// password's key.
  static Future<Uint8List> unwrapPrivateKeyWithKey({
    required String userId,
    required String wrapped,
    required List<int> encKey,
  }) => E2eeCrypto.decrypt(
    encKey,
    E2eeCrypto.unb64(wrapped),
    aad: _userKeyAad(userId),
  );

  // ── Firm key shares ───────────────────────────────────────────────────

  static List<int> _shareAad(String firmId, int version, String userId) =>
      utf8.encode('avdok|share|$firmId|$version|$userId');

  /// Firm key [firmKey] (version [version]) sealed to member [userId]'s
  /// [publicKey].
  static Future<String> sealShare({
    required String firmId,
    required int version,
    required String userId,
    required List<int> publicKey,
    required List<int> firmKey,
  }) async {
    final sealed = await E2eeCrypto.seal(
      publicKey,
      firmKey,
      aad: _shareAad(firmId, version, userId),
    );
    return E2eeCrypto.b64(sealed);
  }

  static Future<Uint8List> openShare({
    required String firmId,
    required int version,
    required String userId,
    required List<int> privateKey,
    required List<int> publicKey,
    required String sealed,
  }) => E2eeCrypto.openSealed(
    privateKey,
    publicKey,
    E2eeCrypto.unb64(sealed),
    aad: _shareAad(firmId, version, userId),
  );

  // ── Recovery key ──────────────────────────────────────────────────────

  /// A new recovery key: 16 random bytes.
  static Uint8List newRecoveryKey() => E2eeCrypto.randomBytes(16);

  /// [recoveryKey] as the user sees it: 26 base32 characters in groups of
  /// four or five (`ABCD-EFGH-…`).
  static String formatRecoveryKey(List<int> recoveryKey) {
    final s = E2eeCrypto.base32(recoveryKey);
    final groups = <String>[];
    for (var i = 0; i < s.length; i += 4) {
      groups.add(s.substring(i, i + 4 > s.length ? s.length : i + 4));
    }
    return groups.join('-');
  }

  /// Parses what the user typed; null when it is not a recovery key.
  static Uint8List? parseRecoveryKey(String typed) {
    try {
      final bytes = E2eeCrypto.unbase32(typed);
      return bytes.length == 16 ? bytes : null;
    } on FormatException {
      return null;
    }
  }

  static List<int> _recoveryAad(String firmId, int version) =>
      utf8.encode('avdok|recovery|$firmId|$version');

  static Future<String> wrapWithRecovery({
    required String firmId,
    required int version,
    required List<int> recoveryKey,
    required List<int> firmKey,
  }) async {
    final key = await E2eeCrypto.hkdf(recoveryKey, 'avdok/recovery/v1');
    final box = await E2eeCrypto.encrypt(
      key,
      firmKey,
      aad: _recoveryAad(firmId, version),
    );
    return E2eeCrypto.b64(box);
  }

  static Future<Uint8List> unwrapWithRecovery({
    required String firmId,
    required int version,
    required List<int> recoveryKey,
    required String wrapped,
  }) async {
    final key = await E2eeCrypto.hkdf(recoveryKey, 'avdok/recovery/v1');
    return E2eeCrypto.decrypt(
      key,
      E2eeCrypto.unb64(wrapped),
      aad: _recoveryAad(firmId, version),
    );
  }
}
