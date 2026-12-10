import 'package:avdok/services/e2ee/e2ee_crypto.dart';
import 'package:avdok/services/e2ee/e2ee_fields.dart';
import 'package:avdok/services/e2ee/e2ee_migration.dart';
import 'package:avdok/services/e2ee/e2ee_rows.dart';
import 'package:avdok/services/e2ee/e2ee_search.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the server does with the migrator's output (e2ee_migrate_rows):
/// each sent column replaces a value that is not ciphertext yet, the case's
/// tokens are set.
Map<String, dynamic> _serverApply(
  String table,
  Map<String, dynamic> row,
  Map<String, dynamic> sent,
) {
  final out = Map<String, dynamic>.of(row);
  final cols = (sent['cols'] as Map).cast<String, String>();
  for (final e in cols.entries) {
    expect(E2eeRows.isCipher(e.value), isTrue, reason: e.key);
    if (!E2eeRows.isCipher(out[e.key])) out[e.key] = e.value;
  }
  if (table == 'cases') out['search_tokens'] = sent['search_tokens'];
  return out;
}

void main() {
  late E2eeFirmKeyring ring;
  setUp(() async {
    ring = await E2eeFirmKeyring.fromFirmKeys('firm-1', {
      1: E2eeCrypto.newKey(),
    });
  });

  final samples = <String, Map<String, dynamic>>{
    'cases': {
      'id': 'c1',
      'firm_id': 'firm-1',
      'case_status': 'Ongoing',
      'case_number': 'OS 12/2023',
      'applicant_name': 'Ramesh Kumar',
      'case_filling_date': '2023-01-02T00:00:00+00:00',
      'applicant_advocate_logs': [
        {'a': 1},
      ],
    },
    'hearing_date': {'id': 'h1', 'summary': 'Adjourned', 'date': '2026-12-10'},
    'tasks': {'id': 't1', 'task_details': 'Draft reply', 'pending': true},
    'assigned_task': {
      'id': 'a1',
      'submission_message': 'Done',
      'logs': [
        {'x': 'y'},
      ],
    },
    'invoice': {
      'id': 'i1',
      'invoice_number': 'INV-1',
      'grand_total': 1180.0,
      'items': [
        {'name': 'Fee', 'amount': 1000},
      ],
      'tds_percentage': 10,
    },
    'receipt_payment': {
      'id': 'r1',
      'payment_amount': 500,
      'per_invoice_payment': [
        {'invoice_id': 'i1', 'amount': 500},
      ],
    },
    'expenses': {
      'id': 'e1',
      'expence_details': 'Stamp paper',
      'expence_amount': 200,
      'credit_payment_history': [
        {'amount': 50},
      ],
    },
    'global_approval': {
      'id': 'g1',
      'description': 'Invoice Create Request: INV-1',
      'new_data': '{"grand_total":1180}',
      'status': 'Pending',
    },
    'logs': {'id': 'l1', 'description': 'INSERT on invoice', 'action': 'x'},
  };

  test(
    'securing: every table, plaintext row → one ciphertext per column',
    () async {
      expect(samples.keys.toSet(), E2eeFields.tables.keys.toSet());
      for (final e in samples.entries) {
        final sent = await E2eeMigration.encryptRowForTest(
          e.key,
          e.value,
          ring,
        );
        final server = _serverApply(e.key, e.value, sent);
        for (final c in E2eeFields.tables[e.key]!.encrypted) {
          // Empty fields too: an empty field looks like a filled one.
          expect(E2eeRows.isCipher(server[c]), isTrue, reason: '${e.key}.$c');
        }
        final back = await E2eeRows.decryptRow(e.key, server, ring);
        for (final k in e.value.keys) {
          expect(back[k], e.value[k], reason: '${e.key}.$k');
        }
      }
    },
  );

  test(
    'a column a member already encrypted is kept, the rest encrypted',
    () async {
      final newer = await E2eeRows.encryptColumn(
        table: 'expenses',
        id: 'e1',
        column: 'expence_details',
        value: 'Member text',
        keyring: ring,
      );
      // A cron-made expense (plaintext) one field of which a member saved.
      final row = {
        'id': 'e1',
        'expence_details': newer,
        'expence_amount': 1500,
        'updated_at': '2026-12-01T10:00:00.123456+00:00',
      };
      final sent = await E2eeMigration.encryptRowForTest('expenses', row, ring);
      expect(sent['updated_at_was'], row['updated_at']);
      expect((sent['cols'] as Map).containsKey('expence_details'), isFalse);
      final back = await E2eeRows.decryptRow(
        'expenses',
        _serverApply('expenses', row, sent),
        ring,
      );
      expect(back['expence_details'], 'Member text');
      expect(back['expence_amount'], 1500);
    },
  );

  test('cases get search tokens from all their values', () async {
    final renamed = await E2eeRows.encryptColumn(
      table: 'cases',
      id: 'c1',
      column: 'applicant_name',
      value: 'Ramesh Kumar',
      keyring: ring,
    );
    // Applicant already encrypted by a save, case number still plaintext.
    final sent = await E2eeMigration.encryptRowForTest('cases', {
      'id': 'c1',
      'case_number': 'OS 12/2023',
      'applicant_name': renamed,
    }, ring);
    final tokens = (sent['search_tokens'] as List).toSet();
    for (final q in ['ramesh', 'os 12']) {
      expect(
        tokens.containsAll(await E2eeSearch.queryTokens(ring.searchKey, q)),
        isTrue,
        reason: q,
      );
    }
  });
}
