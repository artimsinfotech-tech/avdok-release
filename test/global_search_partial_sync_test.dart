import 'package:avdok/all_pages_and_component_tree/Global_Search/Function/global_search_data.dart';
import 'package:avdok/database/database.dart';
import 'package:avdok/database/sync_to_drift_and_subscribe.dart';
import 'package:avdok/models/firm_model.dart';
import 'package:avdok/models/user_model.dart';
import 'package:avdok/services/e2ee/e2ee.dart';
import 'package:avdok/services/e2ee/e2ee_crypto.dart';
import 'package:avdok/services/e2ee/e2ee_rows.dart';
import 'package:avdok/services/e2ee/e2ee_search.dart';
import 'package:avdok/services/globals.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Global search under partial sync: local results, plus the server search
/// for older cases (narrowed to what the user may see, encrypted-aware).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  FirmModel firm(String state) => FirmModel(
    id: 'f1',
    createdAt: DateTime.utc(2026),
    firmName: 'Firm',
    ownerId: 'o1',
    e2eeState: state,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Globals.init();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    SyncToDriftAndSubscribe.debugDatabase = db;
    Globals.internet.value = false;
    Globals.firmDetails = firm('off');
    Globals.userDetails = UserModel(
      id: 'u1',
      createdAt: DateTime.utc(2026),
      admin: true,
      firmId: 'f1',
    );
    await db
        .into(db.clients)
        .insert(
          ClientsCompanion.insert(
            id: 'cl-name',
            firmId: const Value('f1'),
            name: const Value('Rahul Sharma'),
          ),
        );
    await db
        .into(db.clients)
        .insert(
          ClientsCompanion.insert(
            id: 'cl-ref',
            firmId: const Value('f1'),
            name: const Value('Someone'),
            refFirmName: const Value('Rahul & Co'),
            clientSource: const Value('Referred'),
          ),
        );
    await db
        .into(db.clients)
        .insert(
          ClientsCompanion.insert(
            id: 'cl-other',
            firmId: const Value('f1'),
            name: const Value('Priya'),
          ),
        );
  });

  tearDown(() async {
    SyncOnDemand.reset();
    SyncToDriftAndSubscribe.debugDatabase = null;
    Globals.internet.value = true;
    Globals.firmDetails = null;
    Globals.userDetails = null;
    E2ee.keyring = null;
    await db.close();
  });

  group('server parameters', () {
    test('plain firm: text, device-matched clients (name or referring '
        'firm), firm-wide', () async {
      final p = await SyncOnDemand.debugCaseSearchParams('rahul', limit: 25);
      expect(p['p_query'], 'rahul');
      expect(p['p_tokens'], isEmpty);
      expect(p['p_client_ids'], unorderedEquals(['cl-name', 'cl-ref']));
      expect(p['p_advocate_ids'], isNull);
      expect(p['p_limit'], 25);
    });

    test('user without "view all": narrowed to their advocates', () async {
      final p = await SyncOnDemand.debugCaseSearchParams(
        'rahul',
        advocateIds: {'u1', 'u2'},
      );
      expect(p['p_advocate_ids'], unorderedEquals(['u1', 'u2']));
    });

    test('LIKE wildcards in the query are literal', () async {
      final p = await SyncOnDemand.debugCaseSearchParams('%');
      expect(p['p_client_ids'], isEmpty);
    });

    test('encrypted firm: the text never leaves the device', () async {
      final ring = await E2eeFirmKeyring.fromFirmKeys('f1', {
        1: E2eeCrypto.newKey(),
      });
      E2ee.keyring = ring;
      Globals.firmDetails = firm('on');
      final p = await SyncOnDemand.debugCaseSearchParams('rahul');
      expect(p['p_query'], isNull);
      expect(
        p['p_tokens'],
        await E2eeSearch.queryTokens(ring.searchKey, 'rahul'),
      );
      expect(p['p_tokens'], isNotEmpty);
      expect(p.toString(), isNot(contains('rahul')));
      expect(p['p_client_ids'], unorderedEquals(['cl-name', 'cl-ref']));
    });
  });

  group('global search', () {
    test('local cases are found at once (by party or client)', () async {
      await db
          .into(db.cases)
          .insert(
            CasesCompanion.insert(
              id: 'case-1',
              firmId: const Value('f1'),
              caseNumber: const Value('OS 1/2026'),
              applicantClientId: const Value('cl-ref'),
              createdAt: Value(DateTime.now()),
            ),
          );
      final hits = await GlobalSearchData(db: db).search('rahul', {'cases'});
      expect(hits.map((h) => h.id), ['case-1']);
    });

    test(
      'offline with older cases on the server: says it could not ask',
      () async {
        final data = GlobalSearchData(db: db);
        expect(await data.allCasesLocal(), isFalse);
        expect(await data.searchOlderCases('rahul', {'cases'}), isNull);
      },
    );

    test('every case on the device: no server search needed', () async {
      await db
          .into(db.syncCoverages)
          .insert(
            SyncCoveragesCompanion.insert(
              key: 'all|cases',
              fetchedAt: DateTime.now(),
            ),
          );
      expect(await GlobalSearchData(db: db).allCasesLocal(), isTrue);
    });

    test('no Cases section: nothing asked', () async {
      expect(
        await GlobalSearchData(db: db).searchOlderCases('rahul', {'tasks'}),
        isEmpty,
      );
    });
  });
}
