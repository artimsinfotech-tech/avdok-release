import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../member_pause.dart';
import 'e2ee_crypto.dart';
import 'e2ee_key_material.dart';
import 'e2ee_rows.dart';

/// What the signed-in user must do before the app can read the firm's data.
enum E2eeGate {
  /// The firm has no encryption key: nothing to do.
  none,

  /// Keys are unlocked on this device.
  ready,

  /// The user has no key pair yet, and this device does not hold the
  /// login password's key to create one: enter the login password.
  setupKeys,

  /// The user's key pair exists but is not on this device: enter the login
  /// password.
  unlock,

  /// Key pair is here, but no admin has given this user the firm key yet.
  waitingApproval,
}

/// A login member of the firm, as an admin sees them when approving access.
class E2eeMember {
  E2eeMember({
    required this.memberId,
    required this.userId,
    required this.name,
    required this.email,
    required this.isAdmin,
    required this.publicKey,
    required this.hasCurrentKey,
    this.approvedByName,
    this.approvedAt,
    this.requestedApproverId,
    this.requestedApproverName,
    this.requestedAt,
    this.userImage,
    this.designationName,
    this.approvedByImage,
    this.approvedByDesignation,
    this.requestedApproverImage,
    this.requestedApproverDesignation,
  });

  final String memberId;
  final String userId;
  final String? name;
  final String? email;
  final bool isAdmin;

  /// Null until the member has signed in on this version (key pair made).
  final Uint8List? publicKey;
  final bool hasCurrentKey;

  /// Who approved them (for the current firm key), and when.
  final String? approvedByName;
  final DateTime? approvedAt;

  /// Whom they asked to approve them (for the key they wait with).
  final String? requestedApproverId;
  final String? requestedApproverName;
  final DateTime? requestedAt;

  /// Profile image (storage path) and designation, for the lists.
  final String? userImage;
  final String? designationName;

  /// Photo and designation of whoever approved / was asked to approve.
  final String? approvedByImage;
  final String? approvedByDesignation;
  final String? requestedApproverImage;
  final String? requestedApproverDesignation;

  bool get waiting => publicKey != null && !hasCurrentKey;
}

/// A device a member is signed in on (for the approver's list).
class E2eeMemberDevice {
  const E2eeMemberDevice({
    required this.name,
    required this.type,
    required this.lastActiveAt,
    this.sessionIds = const [],
  });

  final String name;
  final String? type;
  final DateTime? lastActiveAt;

  /// The sessions behind this device (what signing it out ends). Empty when
  /// the server does not return them yet.
  final List<String> sessionIds;
}

/// Someone a waiting member may ask to approve them.
class E2eeApprover {
  E2eeApprover({
    required this.userId,
    required this.name,
    required this.email,
    required this.isAdmin,
    this.userImage,
    this.designationName,
  });

  final String userId;
  final String? name;
  final String? email;
  final bool isAdmin;
  final String? userImage;
  final String? designationName;

  String get label => name ?? email ?? 'Approver';
}

/// The approver a waiting member asked, for the key they wait with.
class E2eeApprovalRequest {
  E2eeApprovalRequest({
    required this.approverId,
    required this.approverName,
    required this.requestedAt,
  });

  final String approverId;
  final String? approverName;
  final DateTime requestedAt;
}

/// Whether the user has a key pair, and whether it is open on this device.
enum E2eeKeyPairStatus { missing, locked, unlocked }

/// What [E2ee.ensureKeyPair] did.
enum E2eeKeyPairOutcome {
  /// The key pair is open on this device.
  ready,

  /// A new key pair was made (the user had none).
  created,

  /// The stored key pair belongs to an earlier password.
  notOpened,
}

class E2eeWrongPassword implements Exception {
  @override
  String toString() => 'That password is not correct.';
}

class E2eeWrongRecoveryKey implements Exception {
  @override
  String toString() => 'The recovery key is not correct for this firm.';
}

/// End-to-end encryption keys of the signed-in user (see
/// docs/e2ee/DESIGN.md §2 and §6).
///
/// Unlocked keys are kept in this device's app storage, next to the local
/// database that already holds the decrypted data, and are wiped on logout.
class E2ee {
  E2ee._();

  static SupabaseClient get _supa => Supabase.instance.client;

  /// Keys of the current firm, or null when the firm has none or they are
  /// not unlocked on this device.
  static E2eeFirmKeyring? keyring;

  /// Current gate, for screens that wait on it.
  static final gate = ValueNotifier<E2eeGate>(E2eeGate.none);

  static const _prefsPrefix = 'e2ee.v1';

  // ── Local storage ─────────────────────────────────────────────────────

  static String _prefsKey(String uid, String firmId) =>
      '$_prefsPrefix.$uid.$firmId';

  static Future<_LocalKeys?> _load(String uid, String firmId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey(uid, firmId));
    if (raw == null) return null;
    try {
      return _LocalKeys.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (e) {
      debugPrint('E2ee: unreadable local keys, ignoring: $e');
      return null;
    }
  }

  static Future<void> _save(String uid, String firmId, _LocalKeys k) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey(uid, firmId), jsonEncode(k.toJson()));
  }

  /// Wipes every unlocked key from this device (logout).
  static Future<void> forgetDevice() async {
    keyring = null;
    gate.value = E2eeGate.none;
    final prefs = await SharedPreferences.getInstance();
    for (final k in prefs.getKeys().toList()) {
      if (k.startsWith('$_prefsPrefix.')) await prefs.remove(k);
    }
  }

  static Future<void> _setKeyring(
    String firmId,
    Map<int, Uint8List> firmKeys,
  ) async {
    keyring = firmKeys.isEmpty
        ? null
        : await E2eeFirmKeyring.fromFirmKeys(firmId, firmKeys);
  }

  /// Puts the firm keys this device already holds for [uid] / [firmId] into
  /// [keyring], without asking the server or changing [gate]. For saves and
  /// realtime rows that come before the online check of a sync. True when
  /// there is a keyring for [firmId] afterwards.
  static Future<bool> restoreLocal({
    required String uid,
    required String firmId,
  }) async {
    if (keyring?.firmId == firmId) return true;
    final local = await _load(uid, firmId);
    if (local == null || local.firmKeys.isEmpty) return false;
    await _setKeyring(firmId, local.firmKeys);
    return keyring != null;
  }

  // ── Session start ─────────────────────────────────────────────────────

  /// Loads the keys for user [uid] of firm [firmId] whose current key
  /// version is [currentVersion] (null: the firm has no key) and works out
  /// what the user must do. Offline, keys already on the device are used.
  static Future<E2eeGate> prepare({
    required String uid,
    required String firmId,
    required int? currentVersion,
    bool online = true,
  }) async {
    final local = await _load(uid, firmId);
    if (currentVersion == null) {
      keyring = null;
      return gate.value = E2eeGate.none;
    }
    if (local != null && local.privateKey != null) {
      await _setKeyring(firmId, local.firmKeys);
      if (local.firmKeys.containsKey(currentVersion)) {
        return gate.value = E2eeGate.ready;
      }
      if (!online) {
        // Data written with a newer key version will not decrypt until the
        // device is online again; everything older still works.
        return gate.value = keyring != null
            ? E2eeGate.ready
            : E2eeGate.waitingApproval;
      }
    }
    if (!online) {
      return gate.value = local?.privateKey == null
          ? E2eeGate.unlock
          : E2eeGate.waitingApproval;
    }

    final row = await _supa
        .from('e2ee_user_keys')
        .select('public_key')
        .eq('user_id', uid)
        .maybeSingle();
    if (row == null) return gate.value = E2eeGate.setupKeys;
    if (local?.privateKey == null ||
        local!.publicKey == null ||
        E2eeCrypto.b64(local.publicKey!) != row['public_key']) {
      return gate.value = E2eeGate.unlock;
    }
    final has = await refreshShares(
      uid: uid,
      firmId: firmId,
      currentVersion: currentVersion,
    );
    return gate.value = has ? E2eeGate.ready : E2eeGate.waitingApproval;
  }

  /// Fetches this user's shares of firm [firmId] and opens them. True when
  /// the share of [currentVersion] is now on the device.
  static Future<bool> refreshShares({
    required String uid,
    required String firmId,
    required int currentVersion,
  }) async {
    final local = await _load(uid, firmId);
    if (local?.privateKey == null) return false;
    final rows = await _supa
        .from('e2ee_key_shares')
        .select('key_version, sealed_key')
        .eq('firm_id', firmId)
        .eq('user_id', uid);
    final keys = Map<int, Uint8List>.of(local!.firmKeys);
    for (final r in rows) {
      final v = (r['key_version'] as num).toInt();
      try {
        keys[v] = await E2eeKeyMaterial.openShare(
          firmId: firmId,
          version: v,
          userId: uid,
          privateKey: local.privateKey!,
          publicKey: local.publicKey!,
          sealed: r['sealed_key'] as String,
        );
      } on E2eeDecryptException catch (e) {
        debugPrint('E2ee: share v$v does not open: $e');
      }
    }
    await _save(uid, firmId, local.copyWith(firmKeys: keys));
    await _setKeyring(firmId, keys);
    final ready = keys.containsKey(currentVersion);
    if (ready) gate.value = E2eeGate.ready;
    return ready;
  }

  // ── Key pair (protected by the login password) ───────────────────────

  /// Creates the user's key pair protected by [encKey], the login password's
  /// encryption key (first time, or a reset when the old pair cannot be
  /// opened: the user must then be approved again).
  static Future<void> setupKeyPair({
    required String uid,
    required String firmId,
    required List<int> encKey,
  }) async {
    final pair = await E2eeCrypto.newKeyPair();
    final wrapped = await E2eeKeyMaterial.wrapPrivateKeyWithKey(
      userId: uid,
      privateKey: pair.privateKey,
      encKey: encKey,
    );
    await _supa.from('e2ee_user_keys').upsert({
      'user_id': uid,
      'public_key': E2eeCrypto.b64(pair.publicKey),
      'wrapped_private_key': wrapped,
      'kdf': E2eeKeyMaterial.loginKdf,
    });
    await _save(
      uid,
      firmId,
      _LocalKeys(
        privateKey: pair.privateKey,
        publicKey: pair.publicKey,
        firmKeys: {},
      ),
    );
    keyring = null;
  }

  /// See [E2eeKeyPairStatus].
  static Future<E2eeKeyPairStatus> keyPairStatus({
    required String uid,
    required String firmId,
  }) async {
    final row = await _supa
        .from('e2ee_user_keys')
        .select('public_key')
        .eq('user_id', uid)
        .maybeSingle();
    if (row == null) return E2eeKeyPairStatus.missing;
    final local = await _load(uid, firmId);
    return local?.privateKey != null &&
            local!.publicKey != null &&
            E2eeCrypto.b64(local.publicKey!) == row['public_key']
        ? E2eeKeyPairStatus.unlocked
        : E2eeKeyPairStatus.locked;
  }

  /// The user's private key from the server, opened with [encKey]. Throws
  /// [E2eeWrongPassword] when [encKey] does not open it.
  static Future<({Uint8List priv, Uint8List pub})> _openServerKeyPair(
    String uid,
    List<int> encKey,
  ) async {
    final row = await _supa
        .from('e2ee_user_keys')
        .select('public_key, wrapped_private_key, kdf')
        .eq('user_id', uid)
        .single();
    final kdf = row['kdf'] == null
        ? null
        : Map<String, dynamic>.from(row['kdf'] as Map);
    if (!E2eeKeyMaterial.isLoginWrapped(kdf)) throw E2eeWrongPassword();
    final Uint8List priv;
    try {
      priv = await E2eeKeyMaterial.unwrapPrivateKeyWithKey(
        userId: uid,
        wrapped: row['wrapped_private_key'] as String,
        encKey: encKey,
      );
    } on E2eeDecryptException {
      throw E2eeWrongPassword();
    }
    final pub = E2eeCrypto.unb64(row['public_key'] as String);
    if (E2eeCrypto.b64(await E2eeCrypto.publicKeyOf(priv)) !=
        row['public_key']) {
      throw E2eeWrongPassword();
    }
    return (priv: priv, pub: pub);
  }

  /// Unlocks the user's key pair on this device with [encKey]. Throws
  /// [E2eeWrongPassword].
  static Future<void> unlockWithKey({
    required String uid,
    required String firmId,
    required List<int> encKey,
  }) async {
    final pair = await _openServerKeyPair(uid, encKey);
    final local = await _load(uid, firmId);
    await _save(
      uid,
      firmId,
      _LocalKeys(
        privateKey: pair.priv,
        publicKey: pair.pub,
        firmKeys:
            local?.publicKey != null &&
                E2eeCrypto.b64(local!.publicKey!) == E2eeCrypto.b64(pair.pub)
            ? local.firmKeys
            : {},
      ),
    );
  }

  /// With the login password's [encKey] on this device: creates the key pair
  /// when the user has none, or opens it here when it is not here yet.
  /// [E2eeKeyPairOutcome.notOpened]: the password does not open the stored
  /// pair (it was reset with an email code); the caller decides what next.
  static Future<E2eeKeyPairOutcome> ensureKeyPair({
    required String uid,
    required String firmId,
    required List<int> encKey,
  }) async {
    final status = await keyPairStatus(uid: uid, firmId: firmId);
    switch (status) {
      case E2eeKeyPairStatus.unlocked:
        return E2eeKeyPairOutcome.ready;
      case E2eeKeyPairStatus.missing:
        await setupKeyPair(uid: uid, firmId: firmId, encKey: encKey);
        return E2eeKeyPairOutcome.created;
      case E2eeKeyPairStatus.locked:
        try {
          await unlockWithKey(uid: uid, firmId: firmId, encKey: encKey);
          return E2eeKeyPairOutcome.ready;
        } on E2eeWrongPassword {
          return E2eeKeyPairOutcome.notOpened;
        }
    }
  }

  /// Whether the user holds a share of firm [firmId]'s key [version].
  static Future<bool> hasShare({
    required String uid,
    required String firmId,
    required int? version,
  }) async {
    if (version == null) return false;
    final row = await _supa
        .from('e2ee_key_shares')
        .select('user_id')
        .eq('firm_id', firmId)
        .eq('user_id', uid)
        .eq('key_version', version)
        .maybeSingle();
    return row != null;
  }

  /// The login password changed: protects the key pair with [newEncKey].
  /// The private key comes from this device, or from the server opened with
  /// [oldEncKey]. False when neither has it (nothing to protect yet, or a
  /// pair only another password opens: the user resets access later).
  /// Shares stay valid.
  static Future<bool> rewrapKeyPair({
    required String uid,
    required String? firmId,
    required List<int>? oldEncKey,
    required List<int> newEncKey,
  }) async {
    final row = await _supa
        .from('e2ee_user_keys')
        .select('public_key')
        .eq('user_id', uid)
        .maybeSingle();
    if (row == null) return false;
    Uint8List? priv;
    final local = firmId == null ? null : await _load(uid, firmId);
    if (local?.privateKey != null &&
        local!.publicKey != null &&
        E2eeCrypto.b64(local.publicKey!) == row['public_key']) {
      priv = local.privateKey;
    } else if (oldEncKey != null) {
      try {
        priv = (await _openServerKeyPair(uid, oldEncKey)).priv;
      } on E2eeWrongPassword {
        priv = null;
      }
    }
    if (priv == null) return false;
    final wrapped = await E2eeKeyMaterial.wrapPrivateKeyWithKey(
      userId: uid,
      privateKey: priv,
      encKey: newEncKey,
    );
    await _supa
        .from('e2ee_user_keys')
        .update({
          'wrapped_private_key': wrapped,
          'kdf': E2eeKeyMaterial.loginKdf,
        })
        .eq('user_id', uid);
    return true;
  }

  // ── Firm key (admin) ──────────────────────────────────────────────────

  /// Creates the firm's next key version and returns the new recovery key
  /// (formatted) for the admin to save. When another device created this
  /// version first, returns null and loads that key instead.
  static Future<String?> createFirmKey({
    required String uid,
    required String firmId,
    required int? currentVersion,
  }) async {
    final local = await _load(uid, firmId);
    if (local?.publicKey == null) {
      throw StateError('Sign in again to set up your encryption keys.');
    }
    final version = (currentVersion ?? 0) + 1;
    final firmKey = E2eeCrypto.newKey();
    final recovery = E2eeKeyMaterial.newRecoveryKey();
    final sealed = await E2eeKeyMaterial.sealShare(
      firmId: firmId,
      version: version,
      userId: uid,
      publicKey: local!.publicKey!,
      firmKey: firmKey,
    );
    final wrapped = await E2eeKeyMaterial.wrapWithRecovery(
      firmId: firmId,
      version: version,
      recoveryKey: recovery,
      firmKey: firmKey,
    );
    try {
      await _supa.rpc(
        'e2ee_create_firm_key',
        params: {
          'p_key_version': version,
          'p_sealed_for_me': sealed,
          'p_recovery_wrapped': wrapped,
        },
      );
    } on PostgrestException catch (e) {
      if (e.message.contains('e2ee_key_exists')) {
        await refreshShares(uid: uid, firmId: firmId, currentVersion: version);
        return null;
      }
      rethrow;
    }
    final keys = {...local.firmKeys, version: firmKey};
    await _save(uid, firmId, local.copyWith(firmKeys: keys));
    await _setKeyring(firmId, keys);
    gate.value = E2eeGate.ready;
    return E2eeKeyMaterial.formatRecoveryKey(recovery);
  }

  /// Admin: replaces the firm's recovery key (the old one stops working)
  /// and returns the new one, formatted, for the admin to save. Needs every
  /// key version 1..[currentVersion] on this device.
  static Future<String> newRecoveryKey({
    required String uid,
    required String firmId,
    required int currentVersion,
  }) async {
    final local = await _load(uid, firmId);
    final keys = local?.firmKeys ?? const <int, Uint8List>{};
    for (var v = 1; v <= currentVersion; v++) {
      if (!keys.containsKey(v)) {
        throw StateError(
          'This device does not hold every firm key yet. Try again after a '
          'sync, or from another admin device.',
        );
      }
    }
    final recovery = E2eeKeyMaterial.newRecoveryKey();
    final rows = [
      for (var v = 1; v <= currentVersion; v++)
        {
          'firm_id': firmId,
          'key_version': v,
          'wrapped_key': await E2eeKeyMaterial.wrapWithRecovery(
            firmId: firmId,
            version: v,
            recoveryKey: recovery,
            firmKey: keys[v]!,
          ),
          'created_by': uid,
        },
    ];
    await _supa
        .from('e2ee_recovery')
        .upsert(rows, onConflict: 'firm_id,key_version');
    return E2eeKeyMaterial.formatRecoveryKey(recovery);
  }

  /// Restores the firm keys with [recoveryKeyText] and protects them with a
  /// new key pair under [encKey], the current login password's key (an admin
  /// whose key pair no longer opens). Throws [E2eeWrongRecoveryKey].
  static Future<void> recover({
    required String uid,
    required String firmId,
    required String recoveryKeyText,
    required List<int> encKey,
  }) async {
    final recovery = E2eeKeyMaterial.parseRecoveryKey(recoveryKeyText);
    if (recovery == null) throw E2eeWrongRecoveryKey();
    final rows = await _supa
        .from('e2ee_recovery')
        .select('key_version, wrapped_key')
        .eq('firm_id', firmId);
    final keys = <int, Uint8List>{};
    for (final r in rows) {
      final v = (r['key_version'] as num).toInt();
      try {
        keys[v] = await E2eeKeyMaterial.unwrapWithRecovery(
          firmId: firmId,
          version: v,
          recoveryKey: recovery,
          wrapped: r['wrapped_key'] as String,
        );
      } on E2eeDecryptException {
        throw E2eeWrongRecoveryKey();
      }
    }
    if (keys.isEmpty) throw E2eeWrongRecoveryKey();
    await setupKeyPair(uid: uid, firmId: firmId, encKey: encKey);
    final local = (await _load(uid, firmId))!;
    final shares = [
      for (final e in keys.entries)
        {
          'firm_id': firmId,
          'key_version': e.key,
          'user_id': uid,
          'sealed_key': await E2eeKeyMaterial.sealShare(
            firmId: firmId,
            version: e.key,
            userId: uid,
            publicKey: local.publicKey!,
            firmKey: e.value,
          ),
          'granted_by': uid,
        },
    ];
    await _supa
        .from('e2ee_key_shares')
        .upsert(
          shares,
          onConflict: 'firm_id,key_version,user_id',
          ignoreDuplicates: true,
        );
    await _save(uid, firmId, local.copyWith(firmKeys: keys));
    await _setKeyring(firmId, keys);
    gate.value = E2eeGate.ready;
  }

  // ── Members (admin) ───────────────────────────────────────────────────

  static Future<List<E2eeMember>> members() async {
    final rows = await _supa.rpc<List<dynamic>>('e2ee_firm_members');
    return [
      for (final r in rows.cast<Map<String, dynamic>>())
        E2eeMember(
          memberId: r['member_id'] as String,
          userId: r['user_id'] as String,
          name: r['name'] as String?,
          email: r['email'] as String?,
          isAdmin: r['is_admin'] == true,
          publicKey: r['public_key'] == null
              ? null
              : E2eeCrypto.unb64(r['public_key'] as String),
          hasCurrentKey: r['has_current_key'] == true,
          approvedByName: r['approved_by_name'] as String?,
          approvedAt: _time(r['approved_at']),
          requestedApproverId: r['requested_approver'] as String?,
          requestedApproverName: r['requested_approver_name'] as String?,
          requestedAt: _time(r['requested_at']),
          userImage: r['user_image'] as String?,
          designationName: r['designation_name'] as String?,
          approvedByImage: r['approved_by_image'] as String?,
          approvedByDesignation: r['approved_by_designation'] as String?,
          requestedApproverImage: r['requested_approver_image'] as String?,
          requestedApproverDesignation:
              r['requested_approver_designation'] as String?,
        ),
    ];
  }

  /// Devices [userId] is signed in on (approvers and admins only).
  static Future<List<E2eeMemberDevice>> memberDevices(String userId) async {
    final rows = await _supa.rpc<List<dynamic>>(
      'e2ee_member_devices',
      params: {'p_user': userId},
    );
    return [
      for (final r in rows.cast<Map<String, dynamic>>())
        E2eeMemberDevice(
          name: (r['device_name'] as String?) ?? 'Device',
          type: r['device_type'] as String?,
          lastActiveAt: _time(r['last_active_at']),
          sessionIds: [
            for (final id in (r['session_ids'] as List<dynamic>? ?? const []))
              id.toString(),
          ],
        ),
    ];
  }

  /// Signs [device] of the member [userId] out, after the server re-checks
  /// the caller's own [password]. Throws [PasswordCheckFailed] for a wrong or
  /// locked password and a [String] for anything else.
  static Future<void> signOutMemberDevice({
    required String userId,
    required E2eeMemberDevice device,
    required String password,
  }) async {
    final secret = await MemberPause.loginSecret(password);
    final res = await _supa
        .rpc(
          'e2ee_sign_out_member_device',
          params: {
            'p_user': userId,
            'p_session_ids': device.sessionIds,
            'p_login_secret': secret,
          },
        )
        .timeout(const Duration(seconds: 20));
    switch (res) {
      case 'ok':
      case 'none': // already signed out
        return;
      case 'wrong':
        throw PasswordCheckFailed('The password is not correct.');
      case 'locked':
        throw PasswordCheckFailed(
          'Too many wrong passwords. Try again in 15 minutes.',
        );
      default:
        throw 'You are not allowed to sign this device out.';
    }
  }

  static DateTime? _time(Object? v) =>
      v == null ? null : DateTime.tryParse(v.toString())?.toLocal();

  /// Waiting member: who they may ask to approve them (admins, and approvers
  /// above them who are approved themselves).
  static Future<List<E2eeApprover>> myApprovers() async {
    final rows = await _supa.rpc<List<dynamic>>('e2ee_my_approvers');
    final list = [
      for (final r in rows.cast<Map<String, dynamic>>())
        E2eeApprover(
          userId: r['user_id'] as String,
          name: r['name'] as String?,
          email: r['email'] as String?,
          isAdmin: r['is_admin'] == true,
          userImage: r['user_image'] as String?,
          designationName: r['designation_name'] as String?,
        ),
    ];
    // Admins first, then by name.
    list.sort((a, b) {
      if (a.isAdmin != b.isAdmin) return a.isAdmin ? -1 : 1;
      return a.label.toLowerCase().compareTo(b.label.toLowerCase());
    });
    return list;
  }

  /// Waiting member: whom they asked, if anyone (for their current key).
  static Future<E2eeApprovalRequest?> myApprovalRequest() async {
    final rows = await _supa.rpc<List<dynamic>>('e2ee_my_approval_request');
    if (rows.isEmpty) return null;
    final r = rows.first as Map<String, dynamic>;
    return E2eeApprovalRequest(
      approverId: r['approver_id'] as String,
      approverName: r['approver_name'] as String?,
      requestedAt: _time(r['requested_at']) ?? DateTime.now(),
    );
  }

  /// Gives [member] every firm key version held on this device. Call only
  /// after the admin confirmed it with their login password.
  static Future<void> approve({
    required String firmId,
    required String adminUid,
    required E2eeMember member,
  }) async {
    final pub = member.publicKey;
    final local = await _load(adminUid, firmId);
    if (pub == null || local == null || local.firmKeys.isEmpty) {
      throw StateError('Nothing to share yet.');
    }
    final shares = [
      for (final e in local.firmKeys.entries)
        {
          'firm_id': firmId,
          'key_version': e.key,
          'user_id': member.userId,
          'sealed_key': await E2eeKeyMaterial.sealShare(
            firmId: firmId,
            version: e.key,
            userId: member.userId,
            publicKey: pub,
            firmKey: e.value,
          ),
          'granted_by': adminUid,
        },
    ];
    await _supa
        .from('e2ee_key_shares')
        .upsert(
          shares,
          onConflict: 'firm_id,key_version,user_id',
          ignoreDuplicates: true,
        );
  }
}

class _LocalKeys {
  _LocalKeys({
    required this.privateKey,
    required this.publicKey,
    required this.firmKeys,
  });

  final Uint8List? privateKey;
  final Uint8List? publicKey;
  final Map<int, Uint8List> firmKeys;

  _LocalKeys copyWith({Map<int, Uint8List>? firmKeys}) => _LocalKeys(
    privateKey: privateKey,
    publicKey: publicKey,
    firmKeys: firmKeys ?? this.firmKeys,
  );

  Map<String, dynamic> toJson() => {
    if (privateKey != null) 'priv': E2eeCrypto.b64(privateKey!),
    if (publicKey != null) 'pub': E2eeCrypto.b64(publicKey!),
    'keys': {
      for (final e in firmKeys.entries) '${e.key}': E2eeCrypto.b64(e.value),
    },
  };

  factory _LocalKeys.fromJson(Map<String, dynamic> j) => _LocalKeys(
    privateKey: j['priv'] == null ? null : E2eeCrypto.unb64(j['priv']),
    publicKey: j['pub'] == null ? null : E2eeCrypto.unb64(j['pub']),
    firmKeys: {
      for (final e in (j['keys'] as Map? ?? {}).entries)
        int.parse(e.key as String): E2eeCrypto.unb64(e.value as String),
    },
  );
}
