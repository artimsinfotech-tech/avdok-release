import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../globals.dart';
import 'e2ee.dart';
import 'e2ee_crypto.dart';
import 'e2ee_rows.dart';
import 'e2ee_sync.dart';

/// End-to-end encryption of stored files (Supabase Storage `avdok-files`).
///
/// An encrypted file is `AVDKE1` (6 bytes) + key version (4 bytes, big
/// endian) + AES-256-GCM output (nonce, ciphertext, tag) under the firm's
/// data key of that version, AAD `avdok|file|<firmId>|<version>`. Anything
/// without the marker is a plain (older) file and is returned as is, so
/// files from before encryption keep working.
class E2eeFiles {
  E2eeFiles._();

  static const _magic = [0x41, 0x56, 0x44, 0x4B, 0x45, 0x31]; // AVDKE1
  static const _headerLength = 10;

  /// Whether [bytes] is an encrypted file.
  static bool isEncrypted(List<int> bytes) {
    if (bytes.length < _headerLength) return false;
    for (var i = 0; i < _magic.length; i++) {
      if (bytes[i] != _magic[i]) return false;
    }
    return true;
  }

  static List<int> _aad(String firmId, int version) =>
      'avdok|file|$firmId|$version'.codeUnits;

  /// [plain] encrypted with [ring]'s current key.
  static Future<Uint8List> encrypt(
    Uint8List plain,
    E2eeFirmKeyring ring,
  ) async {
    final v = ring.currentVersion;
    final body = await E2eeCrypto.encrypt(
      ring.dataKey(v),
      plain,
      aad: _aad(ring.firmId, v),
    );
    final out = Uint8List(_headerLength + body.length);
    out.setRange(0, _magic.length, _magic);
    ByteData.sublistView(out).setUint32(_magic.length, v);
    out.setRange(_headerLength, out.length, body);
    return out;
  }

  /// [data] decrypted with [ring]; a plain file is returned unchanged.
  /// Throws [E2eeDecryptException] when it cannot be decrypted.
  static Future<Uint8List> decrypt(
    Uint8List data,
    E2eeFirmKeyring? ring,
  ) async {
    if (!isEncrypted(data)) return data;
    if (ring == null) {
      throw E2eeDecryptException('No firm key on this device');
    }
    final v = ByteData.sublistView(data).getUint32(_magic.length);
    return E2eeCrypto.decrypt(
      ring.dataKey(v),
      Uint8List.sublistView(data, _headerLength),
      aad: _aad(ring.firmId, v),
    );
  }

  /// Bytes to upload: encrypted when the current firm encrypts its data.
  /// Throws [E2eeLockedException] rather than upload plaintext for an
  /// encrypted firm whose key is not on this device.
  static Future<Uint8List> forUpload(Uint8List bytes) async {
    if (!E2eeSync.encryptWrites) return bytes;
    final ring = await _ring();
    if (ring == null) throw E2eeLockedException();
    return encrypt(bytes, ring);
  }

  /// Downloaded bytes as the app needs them (decrypted when encrypted).
  ///
  /// While this device is still locked (a new device before its password,
  /// or a member waiting for approval), the app underneath the lock screen
  /// already asks for photos and logos: those wait for the key and then
  /// finish by themselves, instead of failing and staying blank.
  static Future<Uint8List> afterDownload(Uint8List bytes) async {
    if (!isEncrypted(bytes)) return bytes;
    return decrypt(bytes, await _ring() ?? await _ringOnceUnlocked());
  }

  static Future<E2eeFirmKeyring?> _ringOnceUnlocked({
    Duration max = const Duration(minutes: 30),
  }) async {
    final unlocked = Completer<void>();
    void check() {
      if (E2ee.keyring != null && !unlocked.isCompleted) unlocked.complete();
    }

    E2ee.gate.addListener(check);
    try {
      check();
      await unlocked.future.timeout(max, onTimeout: () {});
    } finally {
      E2ee.gate.removeListener(check);
    }
    return _ring();
  }

  static Future<E2eeFirmKeyring?> _ring() async {
    final firmId = Globals.firmDetails?.id;
    var ring = E2ee.keyring;
    if (ring == null || (firmId != null && ring.firmId != firmId)) {
      String? uid;
      try {
        uid = Supabase.instance.client.auth.currentUser?.id;
      } catch (_) {} // not signed in / not initialised
      if (uid != null && firmId != null) {
        try {
          await E2ee.restoreLocal(uid: uid, firmId: firmId);
        } catch (e) {
          debugPrint('E2eeFiles: could not load local keys: $e');
        }
      }
      ring = E2ee.keyring;
    }
    if (ring == null || (firmId != null && ring.firmId != firmId)) return null;
    return ring;
  }
}
