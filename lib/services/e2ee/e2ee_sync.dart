import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../globals.dart';
import 'e2ee.dart';
import 'e2ee_crypto.dart';
import 'e2ee_fields.dart';
import 'e2ee_rows.dart';

/// Thrown when an encrypted firm's data must be written but this device has
/// no unlocked firm key.
class E2eeLockedException implements Exception {
  @override
  String toString() =>
      'Encryption is locked on this device. Sign in again and try again.';
}

/// Where the sync engine meets end-to-end encryption: every row that comes
/// from Supabase passes [decrypt] before it is stored in Drift, and every row
/// sent to Supabase passes [encryptPayload] (one ciphertext per column, see
/// [E2eeRows]). Local Drift data stays
/// plaintext, so screens and reports are unchanged.
class E2eeSync {
  E2eeSync._();

  /// Rows that could not be decrypted since start (shown as a warning).
  static final undecryptable = ValueNotifier<int>(0);

  /// Whether writes of the current firm must be encrypted.
  static bool get encryptWrites =>
      (Globals.firmDetails?.e2eeState ?? 'off') != 'off';

  /// Loads this device's saved firm keys when none are in memory yet (app
  /// start: a save or realtime row may come before the sync's check).
  static Future<void> _restore() async {
    if (E2ee.keyring != null) return;
    final uid = Supabase.instance.client.auth.currentUser?.id;
    final firmId = Globals.firmDetails?.id;
    if (uid == null || firmId == null) return;
    try {
      await E2ee.restoreLocal(uid: uid, firmId: firmId);
    } catch (e) {
      debugPrint('E2eeSync: could not load local keys: $e');
    }
  }

  static E2eeFirmKeyring _requireKeyring() {
    final ring = E2ee.keyring;
    final firmId = Globals.firmDetails?.id;
    if (ring == null || (firmId != null && ring.firmId != firmId)) {
      throw E2eeLockedException();
    }
    return ring;
  }

  // ── Download ──────────────────────────────────────────────────────────

  /// [row] of [table] as Supabase sent it, with encrypted columns decrypted
  /// and `search_tokens` removed. Null when it cannot be decrypted:
  /// the row is then skipped (never stored half-empty) and counted.
  static Future<Map<String, dynamic>?> decrypt(
    String table,
    Map<String, dynamic> row,
  ) async {
    if (!E2eeFields.isEncrypted(table)) return row;
    if (E2eeRows.needsKey(table, row)) await _restore();
    try {
      return await E2eeRows.decryptRow(table, row, E2ee.keyring);
    } on E2eeDecryptException catch (e) {
      undecryptable.value++;
      debugPrint('E2eeSync: cannot decrypt $table ${row['id']}: $e');
      return null;
    }
  }

  /// [decrypt] for a list, dropping rows that cannot be decrypted.
  static Future<List<Map<String, dynamic>>> decryptAll(
    String table,
    Iterable<Map<String, dynamic>> rows,
  ) async {
    final out = <Map<String, dynamic>>[];
    for (final r in rows) {
      final d = await decrypt(table, r);
      if (d != null) out.add(d);
    }
    return out;
  }

  /// Whether a realtime [record] of [table] lacks an encrypted column.
  /// Postgres leaves large unchanged values (stored out of line) out of
  /// change events: storing such a record would blank those fields on the
  /// device, so the full row must be read first.
  static bool isIncompleteRecord(String table, Map<String, dynamic> record) {
    final spec = E2eeFields.tables[table];
    if (spec == null || record.isEmpty) return false;
    return spec.encrypted.any((c) => !record.containsKey(c));
  }

  // ── Upload ────────────────────────────────────────────────────────────

  /// [payload] (a row or partial row of [table] about to be written to
  /// Supabase) in the form the server must receive.
  ///
  /// Firm not encrypted: returned unchanged. Encrypted: every encrypted
  /// column in the payload is replaced by its own ciphertext; columns not in
  /// the payload are not sent, so the server keeps them (another member's
  /// newer value included). A case payload that sets a searchable column
  /// also carries the row's new search tokens, computed from [payload] over
  /// [localRow] (the Drift row after the local write, or before a delete; a
  /// Drift data class or a snake_case map; an empty map for a new row).
  static Future<Map<String, dynamic>> encryptPayload({
    required String table,
    required Map<String, dynamic> payload,
    Object? localRow,
  }) async {
    if (!E2eeFields.isEncrypted(table) || !encryptWrites) return payload;
    await _restore();
    final ring = _requireKeyring();
    final id = payload['id']?.toString();
    if (id == null) throw StateError('E2eeSync: $table payload without id');

    final spec = E2eeFields.tables[table]!;
    Map<String, dynamic>? full;
    if (E2eeRows.touchesSearch(spec, payload)) {
      final base = localRow == null ? null : cloudMap(localRow);
      if (base == null && !spec.search.every(payload.containsKey)) {
        // Tokens from only the payload's columns would drop the others.
        throw StateError(
          'E2eeSync: $table $id is not on this device; cannot update it',
        );
      }
      full = {...?base, ...payload};
    }
    return E2eeRows.encryptPayload(
      table: table,
      id: id,
      payload: payload,
      fullValues: full,
      keyring: ring,
    );
  }

  /// A local row as a snake_case map: a Drift data class (via its columns)
  /// or a map as is.
  static Map<String, dynamic>? cloudMap(Object row) {
    if (row is Map<String, dynamic>) return row;
    if (row is Insertable) {
      return {
        for (final e in row.toColumns(false).entries)
          e.key: e.value is Variable ? (e.value as Variable).value : null,
      };
    }
    return null;
  }

  /// A `logs` row with its encrypted columns encrypted (the audit log is
  /// written straight to Supabase, not through the batch).
  static Future<Map<String, dynamic>> encryptLog(Map<String, dynamic> log) =>
      encryptPayload(table: 'logs', payload: log, localRow: log);
}
