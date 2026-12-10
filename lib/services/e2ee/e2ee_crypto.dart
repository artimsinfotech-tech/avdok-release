import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Thrown when data cannot be decrypted: wrong key, wrong password, or the
/// ciphertext was changed, moved to another row, or is malformed.
class E2eeDecryptException implements Exception {
  E2eeDecryptException(this.message);
  final String message;
  @override
  String toString() => 'E2eeDecryptException: $message';
}

/// Argon2id settings used to turn a login password into a key (see
/// E2eeLoginKdf.params).
class E2eeKdfParams {
  const E2eeKdfParams({
    required this.memoryKiB,
    required this.iterations,
    required this.parallelism,
  });

  final int memoryKiB;
  final int iterations;
  final int parallelism;
}

/// Low-level primitives of Avdok's end-to-end encryption (see
/// docs/e2ee/DESIGN.md). Everything here works on raw bytes; key handling
/// and row formats live in the other e2ee files.
///
/// * AES-256-GCM: 12-byte random nonce, 16-byte tag, output
///   `nonce ‖ ciphertext ‖ tag`.
/// * X25519 + HKDF-SHA256 + AES-256-GCM "sealed box" for sending a key to
///   one member's public key.
/// * Argon2id for login passwords, HKDF-SHA256 for sub-keys, HMAC-SHA256
///   for search tokens.
class E2eeCrypto {
  E2eeCrypto._();

  static const keyLength = 32;
  static const nonceLength = 12;
  static const macLength = 16;

  static final _aes = AesGcm.with256bits();
  static final _x25519 = X25519();
  static final _hmac = Hmac.sha256();
  static final _random = Random.secure();

  /// [length] cryptographically secure random bytes.
  static Uint8List randomBytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _random.nextInt(256);
    }
    return out;
  }

  /// A new random 256-bit key.
  static Uint8List newKey() => randomBytes(keyLength);

  // ── Symmetric ────────────────────────────────────────────────────────

  /// Encrypts [plaintext] with [key] (32 bytes), binding it to [aad].
  static Future<Uint8List> encrypt(
    List<int> key,
    List<int> plaintext, {
    List<int> aad = const [],
  }) async {
    _checkKey(key);
    final box = await _aes.encrypt(
      plaintext,
      secretKey: SecretKey(List<int>.unmodifiable(key)),
      nonce: randomBytes(nonceLength),
      aad: aad,
    );
    return Uint8List.fromList(box.concatenation());
  }

  /// Decrypts the output of [encrypt]. Throws [E2eeDecryptException] when
  /// the key or [aad] is wrong or the data was altered.
  static Future<Uint8List> decrypt(
    List<int> key,
    List<int> data, {
    List<int> aad = const [],
  }) async {
    _checkKey(key);
    if (data.length < nonceLength + macLength) {
      throw E2eeDecryptException('Ciphertext too short');
    }
    try {
      final box = SecretBox.fromConcatenation(
        data,
        nonceLength: nonceLength,
        macLength: macLength,
        copy: true,
      );
      final clear = await _aes.decrypt(
        box,
        secretKey: SecretKey(List<int>.unmodifiable(key)),
        aad: aad,
      );
      return Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      throw E2eeDecryptException('Authentication failed');
    }
  }

  // ── Key derivation ───────────────────────────────────────────────────

  /// HKDF-SHA256 of [inputKey] for the purpose named by [info].
  static Future<Uint8List> hkdf(
    List<int> inputKey,
    String info, {
    List<int> salt = const [],
    int length = keyLength,
  }) async {
    final out = await Hkdf(hmac: _hmac, outputLength: length).deriveKey(
      secretKey: SecretKey(List<int>.unmodifiable(inputKey)),
      nonce: salt,
      info: utf8.encode(info),
    );
    return Uint8List.fromList(await out.extractBytes());
  }

  /// The key a password gives with [salt] (Argon2id).
  static Future<Uint8List> passwordKey(
    String password,
    List<int> salt, {
    required E2eeKdfParams params,
  }) async {
    if (salt.length < 16) throw ArgumentError('salt must be 16+ bytes');
    final out = await Argon2id(
      parallelism: params.parallelism,
      memory: params.memoryKiB,
      iterations: params.iterations,
      hashLength: keyLength,
    ).deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);
    return Uint8List.fromList(await out.extractBytes());
  }

  /// HMAC-SHA256 of [data] under [key].
  static Future<Uint8List> hmac(List<int> key, List<int> data) async {
    final mac = await _hmac.calculateMac(
      data,
      secretKey: SecretKey(List<int>.unmodifiable(key)),
    );
    return Uint8List.fromList(mac.bytes);
  }

  /// SHA-256 of [data].
  static Future<Uint8List> sha256(List<int> data) async {
    final hash = await Sha256().hash(data);
    return Uint8List.fromList(hash.bytes);
  }

  // ── Public-key ───────────────────────────────────────────────────────

  /// A new X25519 key pair (32-byte private seed, 32-byte public key).
  static Future<({Uint8List privateKey, Uint8List publicKey})>
  newKeyPair() async {
    final seed = newKey();
    return (privateKey: seed, publicKey: await publicKeyOf(seed));
  }

  /// The X25519 public key of the private seed [privateKey].
  static Future<Uint8List> publicKeyOf(List<int> privateKey) async {
    _checkKey(privateKey);
    final pair = await _x25519.newKeyPairFromSeed(privateKey);
    final pub = await pair.extractPublicKey();
    return Uint8List.fromList(pub.bytes);
  }

  static Future<Uint8List> _sharedKey(
    List<int> privateKey,
    List<int> remotePublic,
    List<int> salt,
  ) async {
    final pair = await _x25519.newKeyPairFromSeed(privateKey);
    final shared = await _x25519.sharedSecretKey(
      keyPair: pair,
      remotePublicKey: SimplePublicKey(
        List<int>.unmodifiable(remotePublic),
        type: KeyPairType.x25519,
      ),
    );
    return hkdf(await shared.extractBytes(), 'avdok/seal/v1', salt: salt);
  }

  /// Encrypts [message] so that only the holder of the private key of
  /// [recipientPublicKey] can read it. Output: `ephemeralPublic ‖ box`.
  static Future<Uint8List> seal(
    List<int> recipientPublicKey,
    List<int> message, {
    List<int> aad = const [],
  }) async {
    _checkKey(recipientPublicKey);
    final eph = await newKeyPair();
    final key = await _sharedKey(eph.privateKey, recipientPublicKey, [
      ...eph.publicKey,
      ...recipientPublicKey,
    ]);
    final box = await encrypt(key, message, aad: aad);
    return Uint8List.fromList([...eph.publicKey, ...box]);
  }

  /// Opens the output of [seal] with the recipient's key pair.
  static Future<Uint8List> openSealed(
    List<int> privateKey,
    List<int> publicKey,
    List<int> sealed, {
    List<int> aad = const [],
  }) async {
    if (sealed.length < keyLength + nonceLength + macLength) {
      throw E2eeDecryptException('Sealed box too short');
    }
    final ephPublic = sealed.sublist(0, keyLength);
    final key = await _sharedKey(privateKey, ephPublic, [
      ...ephPublic,
      ...publicKey,
    ]);
    return decrypt(key, sealed.sublist(keyLength), aad: aad);
  }

  // ── Encoding ─────────────────────────────────────────────────────────

  /// URL-safe base64 without padding.
  static String b64(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  /// Decodes [b64] output (padding optional).
  static Uint8List unb64(String s) {
    final pad = (4 - s.length % 4) % 4;
    return Uint8List.fromList(base64Url.decode(s + '=' * pad));
  }

  static const _base32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

  /// RFC 4648 base32 without padding (used for recovery keys).
  static String base32(List<int> bytes) {
    final out = StringBuffer();
    var buffer = 0, bits = 0;
    for (final b in bytes) {
      buffer = ((buffer << 8) | b) & 0xffff;
      bits += 8;
      while (bits >= 5) {
        out.write(_base32[(buffer >> (bits - 5)) & 31]);
        bits -= 5;
      }
    }
    if (bits > 0) out.write(_base32[(buffer << (5 - bits)) & 31]);
    return out.toString();
  }

  /// Decodes [base32] output. Ignores spaces, dashes and case; reads the
  /// look-alikes 0/1/8 as O/I/B. Throws [FormatException] on other input.
  static Uint8List unbase32(String s) {
    final clean = s
        .toUpperCase()
        .replaceAll(RegExp(r'[\s-]'), '')
        .replaceAll('0', 'O')
        .replaceAll('1', 'I')
        .replaceAll('8', 'B');
    final out = <int>[];
    var buffer = 0, bits = 0;
    for (final ch in clean.split('')) {
      final v = _base32.indexOf(ch);
      if (v < 0) throw FormatException('Invalid character "$ch"');
      buffer = ((buffer << 5) | v) & 0xffff;
      bits += 5;
      if (bits >= 8) {
        out.add((buffer >> (bits - 8)) & 0xff);
        bits -= 8;
      }
    }
    return Uint8List.fromList(out);
  }

  static void _checkKey(List<int> key) {
    if (key.length != keyLength) {
      throw ArgumentError('key must be $keyLength bytes, got ${key.length}');
    }
  }
}
