import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../supabase_storage_service.dart';
import 'e2ee.dart';
import 'e2ee_fields.dart';
import 'e2ee_rows.dart';
import 'e2ee_sync.dart';

/// Encrypts a firm's existing data on the server (docs/e2ee/DESIGN.md §7).
///
/// Rows first, then the firm's stored files (encrypted in place, same keys).
///
/// Runs on an admin's device: while the firm is `migrating` ([run], when it
/// is secured), and quietly once per session while it is `on`
/// ([encryptLeftoverRows]: plaintext the recurring-expense cron wrote).
/// Pages through every row that still has plaintext in an encrypted column
/// (server function `e2ee_rows_to_migrate`, all rows including deleted
/// ones, not the partial-sync scope), encrypts each column here and writes
/// it back with `e2ee_migrate_rows`, which skips a row a member saved
/// meanwhile (it is met again on the next pass) and never replaces a column
/// that already holds ciphertext. Safe to stop at any point and run again:
/// what is left is always asked from the server.
class E2eeMigration {
  E2eeMigration._();

  static SupabaseClient get _supa => Supabase.instance.client;

  static const _pageSize = 200;

  /// Rows of the firm that still need encrypting.
  static Future<int> remaining() async {
    final n = await _supa.rpc<dynamic>('e2ee_firm_unencrypted_rows');
    return n is num ? n.toInt() : int.parse('$n');
  }

  /// Encrypts everything left, then marks the firm `on`. [onProgress] gets
  /// rows done and the total at the start.
  static Future<void> run({
    void Function(int done, int total)? onProgress,
  }) async {
    final ring = E2ee.keyring;
    if (ring == null) throw E2eeLockedException();
    final done = await _rowsAndFiles(ring, onProgress, files: true);
    await _supa.rpc('e2ee_set_state', params: {'p_state': 'on'});
    debugPrint('E2eeMigration: firm is now encrypted ($done items)');
  }

  static bool _leftoverRowsRunning = false;

  /// Admin of an `on` firm, once per app session: quietly encrypts rows a
  /// server job wrote in plaintext (the recurring-expense cron). Failures
  /// wait for next time.
  static Future<void> encryptLeftoverRows() async {
    final ring = E2ee.keyring;
    if (_leftoverRowsRunning || ring == null) return;
    _leftoverRowsRunning = true;
    try {
      if (await remaining() == 0) return;
      await _rowsAndFiles(ring, null, files: false);
    } catch (e) {
      debugPrint('E2eeMigration: leftover rows: $e');
    }
    // Stays true: once per app session.
  }

  static Future<int> _rowsAndFiles(
    E2eeFirmKeyring ring,
    void Function(int done, int total)? onProgress, {
    required bool files,
  }) async {
    final total = await remaining();
    var done = 0;
    onProgress?.call(done, total);

    // A few passes at most: a row a member saved while a pass ran is
    // skipped by the server and met again on the next pass.
    for (var pass = 0; pass < 3; pass++) {
      for (final table in E2eeFields.tables.keys) {
        String? after;
        while (true) {
          final page = (await _supa.rpc<List<dynamic>>(
            'e2ee_rows_to_migrate',
            params: {'p_table': table, 'p_after': after, 'p_limit': _pageSize},
          )).cast<Map<String, dynamic>>();
          if (page.isEmpty) break;
          final rows = [
            for (final row in page) await _encryptRow(table, row, ring),
          ];
          await _supa.rpc(
            'e2ee_migrate_rows',
            params: {'p_table': table, 'p_rows': rows},
          );
          after = page.last['id'].toString();
          done += page.length;
          onProgress?.call(done > total ? total : done, total);
        }
      }
      if (files) {
        await _files(ring, (n) {
          done += n;
          onProgress?.call(done > total ? total : done, total);
        });
      }
      if (await remaining() == 0) break;
    }
    final left = await remaining();
    if (left > 0) {
      throw StateError(
        '$left records or files could not be encrypted yet. Check the '
        'internet connection and tap Try again.',
      );
    }
    return done;
  }

  /// Encrypts the firm's stored files that are not encrypted yet, in place
  /// (same object keys). A file that fails (deleted meanwhile, offline) is
  /// left for the next pass; [onDone] gets each page's count.
  static Future<void> _files(
    E2eeFirmKeyring ring,
    void Function(int n) onDone,
  ) async {
    String? after;
    while (true) {
      final List<String> page;
      try {
        page = (await _supa.rpc<List<dynamic>>(
          'e2ee_files_to_migrate',
          params: {'p_after': after, 'p_limit': 50},
        )).map((e) => e.toString()).toList();
      } on PostgrestException catch (e) {
        // Server without file support yet: rows still get done, files are
        // picked up later by [encryptLeftoverFiles].
        if (e.code == 'PGRST202' || e.code == '42883') return;
        rethrow;
      }
      if (page.isEmpty) return;
      var n = 0;
      for (final name in page) {
        try {
          await SupabaseStorageService.encryptStoredFile(name, ring);
          n++;
        } catch (e) {
          debugPrint('E2eeMigration: file $name not encrypted yet: $e');
        }
      }
      onDone(n);
      after = page.last;
    }
  }

  static bool _leftoverPassDone = false;

  /// Admin of an encrypted firm, once per app session: encrypts stored
  /// files that are still plain (uploaded by an old app version, or from
  /// before the server listed files). Quiet; failures wait for next time.
  static Future<void> encryptLeftoverFiles() async {
    if (_leftoverPassDone) return;
    final ring = E2ee.keyring;
    if (ring == null) return;
    _leftoverPassDone = true;
    try {
      await _files(ring, (_) {});
    } catch (e) {
      debugPrint('E2eeMigration: leftover files: $e');
    }
  }

  /// What `e2ee_migrate_rows` needs for [row] (as `e2ee_rows_to_migrate`
  /// returned it): the ciphertext of every column that is not ciphertext
  /// yet, the `updated_at` it was read with (the server skips the row if it
  /// changed meanwhile), and for cases the search tokens.
  @visibleForTesting
  static Future<Map<String, dynamic>> encryptRowForTest(
    String table,
    Map<String, dynamic> row,
    E2eeFirmKeyring ring,
  ) => _encryptRow(table, row, ring);

  static Future<Map<String, dynamic>> _encryptRow(
    String table,
    Map<String, dynamic> row,
    E2eeFirmKeyring ring,
  ) async {
    final id = row['id'].toString();
    final spec = E2eeFields.tables[table]!;
    final values = <String, dynamic>{};
    final cols = <String, String>{};
    for (final c in spec.encrypted) {
      final current = row[c];
      if (E2eeRows.isCipher(current)) {
        values[c] = await E2eeRows.decryptColumn(
          table: table,
          id: id,
          column: c,
          cipher: current as String,
          keyring: ring,
        );
        continue;
      }
      final value = E2eeRows.cloudValue(spec, c, current);
      values[c] = value;
      cols[c] = await E2eeRows.encryptColumn(
        table: table,
        id: id,
        column: c,
        value: value,
        keyring: ring,
      );
    }
    return {
      'id': id,
      'updated_at_was': row['updated_at'],
      'cols': cols,
      if (spec.search.isNotEmpty)
        'search_tokens': await E2eeRows.searchTokens(spec, values, ring),
    };
  }
}
