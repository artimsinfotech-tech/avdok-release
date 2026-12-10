import 'package:avdok/database/sync_to_drift_and_subscribe.dart';
import 'package:avdok/models/firm_model.dart';
import 'package:avdok/services/e2ee/e2ee.dart';
import 'package:avdok/services/e2ee/e2ee_crypto.dart';
import 'package:avdok/services/e2ee/e2ee_fields.dart';
import 'package:avdok/services/e2ee/e2ee_rows.dart';
import 'package:avdok/services/e2ee/e2ee_search.dart';
import 'package:avdok/services/e2ee/e2ee_sync.dart';
import 'package:avdok/services/globals.dart';
import 'package:flutter_test/flutter_test.dart';

/// Case import (Excel and eCourts) saves through LocalToCloud.insertAll,
/// which sends every row through `E2eeSync.encryptPayload(table, payload,
/// localRow: {})`. These are the rows an import builds (only some columns
/// filled, the rest null), put through that same call.
void main() {
  late E2eeFirmKeyring ring;

  FirmModel firm(String state) => FirmModel(
    id: 'firm-1',
    createdAt: DateTime.utc(2026),
    firmName: 'Test firm',
    ownerId: 'owner-1',
    e2eeState: state,
  );

  // Shaped like buildCaseImportOps' case row: every column it writes, most
  // of them empty, as an Excel row usually leaves them.
  Map<String, dynamic> importedCase() => {
    'id': 'case-1',
    'court': 'District Court',
    'high_court': null,
    'bench': null,
    'tribunal': null,
    'tribunal_location': null,
    'sub_bench': null,
    'state': 'West Bengal',
    'district': 'Darjeeling',
    'court_complex': null,
    'case_filling_date': '2024-01-15T00:00:00.000Z',
    'case_number': 'OS 12/2024',
    'case_type': null,
    'cnr_number': 'WBDJ010012342024',
    'court_proceeding': 'Applicant',
    'case_status': 'Ongoing',
    'decision_date': null,
    'verdict': null,
    'firm_id': 'firm-1',
    'applicant_advocate_id': 'adv-1',
    'applicant_advocate_name': null,
    'respondent_advocate_id': null,
    'respondent_advocate_name': null,
    'applicant_advocate_logs': [
      {'advocate': 'adv-1', 'date': '2026-12-08T00:00:00.000Z'},
    ],
    'respondent_advocate_logs': <dynamic>[],
    'court_number': null,
    'judge': null,
    'case_filling_type': null,
    'diary_no': null,
    'applicant_client_id': 'client-1',
    'respondent_client_id': null,
    'applicant_name': 'Rahul Sharma',
    'respondent_name': 'State of West Bengal',
    'applicant_address': null,
    'respondent_address': null,
    'applicant_contact_number': '+919876543210',
    'respondent_contact_number': null,
    'police_station': null,
    'investigation_officer': null,
    'under_section': null,
    'fir_number': null,
    'investigation_officer_contact_number': null,
    'row_deleted': false,
  };

  Map<String, dynamic> importedHearing() => {
    'id': 'hearing-1',
    'case_id': 'case-1',
    'firm_id': 'firm-1',
    'date': '2027-01-10T00:00:00.000Z',
    'summary': 'Arguments on interim relief',
    'hearing_mode': 'Physical',
    'row_deleted': false,
  };

  setUp(() async {
    ring = await E2eeFirmKeyring.fromFirmKeys('firm-1', {
      1: E2eeCrypto.newKey(),
    });
    E2ee.keyring = ring;
  });

  tearDown(() {
    E2ee.keyring = null;
    Globals.firmDetails = null;
  });

  test('secured firm: an imported case leaves the device encrypted', () async {
    Globals.firmDetails = firm('on');
    final row = importedCase();
    final cloud = await E2eeSync.encryptPayload(
      table: 'cases',
      payload: row,
      localRow: const <String, dynamic>{},
    );

    for (final c in E2eeFields.tables['cases']!.encrypted) {
      if (!row.containsKey(c)) continue;
      expect(
        E2eeRows.isCipher(cloud[c]),
        isTrue,
        reason: '$c must go out as its own ciphertext',
      );
    }
    for (final secret in ['Rahul', 'Darjeeling', 'OS 12', '98765', 'WBDJ']) {
      expect(cloud.toString(), isNot(contains(secret)), reason: secret);
    }
    // Links, status and owner stay as they were (server and sync use them).
    expect(cloud['firm_id'], 'firm-1');
    expect(cloud['applicant_client_id'], 'client-1');
    expect(cloud['applicant_advocate_id'], 'adv-1');
    expect(cloud['case_status'], 'Ongoing');

    // Searchable on the server by the encrypted tokens.
    final tokens = (cloud['search_tokens'] as List).cast<String>();
    final query = await E2eeSearch.queryTokens(ring.searchKey, 'rahul');
    expect(query, isNotEmpty);
    expect(tokens, containsAll(query));

    // And it comes back exactly as imported.
    final back = await E2eeRows.decryptRow('cases', cloud, ring);
    for (final c in E2eeFields.tables['cases']!.encrypted) {
      expect(back[c], row[c], reason: c);
    }
  });

  test('advocate logs of an encrypted case download as stored text', () async {
    // Regression: the logs come back from `enc` as a decoded JSON list (they
    // are jsonb), and the case download read them as a String: "type
    // 'List<dynamic>' is not a subtype of type 'String?'" stopped the whole
    // download of an encrypted firm.
    Globals.firmDetails = firm('on');
    const logs =
        '[{"advocate_id":"adv-1","name":"Adv. Priya Das","from":"2024-01-15"}]';
    final row = {
      ...importedCase(),
      'applicant_advocate_logs': logs,
      'respondent_advocate_logs': null,
    };
    final cloud = await E2eeSync.encryptPayload(
      table: 'cases',
      payload: row,
      localRow: const <String, dynamic>{},
    );
    expect(E2eeRows.isCipher(cloud['applicant_advocate_logs']), isTrue);
    final back = await E2eeRows.decryptRow('cases', cloud, ring);
    expect(back['applicant_advocate_logs'], isA<List<dynamic>>());
    expect(
      SyncToDriftAndSubscribe.parseJsonField(back['applicant_advocate_logs']),
      logs,
    );
    expect(
      SyncToDriftAndSubscribe.parseJsonField(back['respondent_advocate_logs']),
      isNull,
    );
    // A plain (not encrypted) row still arrives as text.
    expect(SyncToDriftAndSubscribe.parseJsonField(logs), logs);
  });

  test('secured firm: imported hearings are encrypted too', () async {
    Globals.firmDetails = firm('on');
    final cloud = await E2eeSync.encryptPayload(
      table: 'hearing_date',
      payload: importedHearing(),
      localRow: const <String, dynamic>{},
    );
    expect(E2eeRows.isCipher(cloud['summary']), isTrue);
    expect(E2eeRows.isCipher(cloud['hearing_mode']), isTrue);
    expect(cloud['date'], '2027-01-10T00:00:00.000Z');
    expect(cloud['case_id'], 'case-1');
    final back = await E2eeRows.decryptRow('hearing_date', cloud, ring);
    expect(back['summary'], 'Arguments on interim relief');
    expect(back['hearing_mode'], 'Physical');
  });

  test('a live update missing a large unchanged field is completed first', () {
    final full = {
      'id': 'h1',
      for (final c in E2eeFields.tables['hearing_date']!.encrypted) c: null,
    };
    expect(E2eeSync.isIncompleteRecord('hearing_date', full), isFalse);
    expect(
      E2eeSync.isIncompleteRecord('hearing_date', {...full}..remove('summary')),
      isTrue,
    );
    expect(E2eeSync.isIncompleteRecord('clients', {'id': 'x'}), isFalse);
  });

  test('clients and advocates an import creates go out unchanged', () async {
    Globals.firmDetails = firm('on');
    final client = {
      'id': 'client-1',
      'name': 'Rahul Sharma',
      'firm_id': 'firm-1',
    };
    expect(
      await E2eeSync.encryptPayload(
        table: 'clients',
        payload: client,
        localRow: const <String, dynamic>{},
      ),
      client,
    );
  });

  test('firm not secured yet: the import is sent as before', () async {
    Globals.firmDetails = firm('off');
    final row = importedCase();
    final cloud = await E2eeSync.encryptPayload(
      table: 'cases',
      payload: row,
      localRow: const <String, dynamic>{},
    );
    expect(cloud, row);
  });
}
