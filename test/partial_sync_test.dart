import 'dart:async';

import 'package:avdok/database/database.dart';
import 'package:avdok/database/sync_to_drift_and_subscribe.dart';
import 'package:avdok/services/globals.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Partial sync bookkeeping, without a server: every case here is decided
/// from local state alone (the device is offline in these tests, so any
/// attempt to fetch would surface as `false`).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Globals.init();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    SyncToDriftAndSubscribe.debugDatabase = db;
    Globals.internet.value = false;
  });

  tearDown(() async {
    // Fetches that failed offline wait for the connection: drop them before
    // it "comes back", or they would run against the real database.
    SyncOnDemand.reset();
    SyncToDriftAndSubscribe.debugDatabase = null;
    Globals.internet.value = true;
    await db.close();
  });

  Future<void> cover(String key) => db
      .into(db.syncCoverages)
      .insert(
        SyncCoveragesCompanion.insert(key: key, fetchedAt: DateTime.now()),
      );

  group('keeping local data on sign-in', () {
    final now = DateTime.utc(2026, 12, 8, 12);
    bool keep({
      String? signedIn = 'u1|f1',
      String? stored = 'u1|f1',
      DateTime? last,
      int watermark = Globals.currentWatermarkVersion,
      int scope = Globals.currentSyncScopeVersion,
    }) => SyncToDriftAndSubscribe.canKeepLocalData(
      signedInOwner: signedIn,
      storedOwner: stored,
      lastDownloadedAt: last ?? now.subtract(const Duration(hours: 3)),
      now: now,
      watermarkVersion: watermark,
      scopeVersion: scope,
    );

    test('same user and firm, synced recently: kept', () {
      expect(keep(), isTrue);
    });
    test('another user or firm: not kept', () {
      expect(keep(stored: 'u2|f1'), isFalse);
      expect(keep(stored: 'u1|f2'), isFalse);
      expect(keep(stored: null), isFalse);
      expect(keep(signedIn: null), isFalse);
    });
    test('away 25 days or more (tombstones may be gone): not kept', () {
      expect(keep(last: now.subtract(const Duration(days: 24))), isTrue);
      expect(keep(last: now.subtract(const Duration(days: 25))), isFalse);
    });
    test('never finished a download: not kept', () {
      expect(
        SyncToDriftAndSubscribe.canKeepLocalData(
          signedInOwner: 'u1|f1',
          storedOwner: 'u1|f1',
          lastDownloadedAt: null,
          now: now,
          watermarkVersion: Globals.currentWatermarkVersion,
          scopeVersion: Globals.currentSyncScopeVersion,
        ),
        isFalse,
      );
    });
    test('downloaded under older rules: not kept', () {
      expect(keep(scope: Globals.currentSyncScopeVersion - 1), isFalse);
      expect(keep(watermark: Globals.currentWatermarkVersion - 1), isFalse);
    });
  });

  group('scope start', () {
    test('unknown bounds mean nothing is known to be local', () {
      Globals.syncScopeBounds = null;
      expect(SyncOnDemand.scopeStart('hearing_date'), isNull);
    });

    test('one day after the server bound (the server adds a day)', () {
      Globals.syncScopeBounds = {
        'activity_from': '2026-06-10T14:23:33.712574+00:00',
        'attendance_from': '2026-09-30',
      };
      expect(
        SyncOnDemand.scopeStart('hearing_date'),
        DateTime.utc(2026, 6, 11),
      );
      expect(
        SyncOnDemand.scopeStart('appointments'),
        DateTime.utc(2026, 6, 11),
      );
      expect(SyncOnDemand.scopeStart('attendance'), DateTime.utc(2026, 10, 1));
      // Cases are not scoped by a date column.
      expect(SyncOnDemand.scopeStart('cases'), isNull);
    });
  });

  group('ensureRange', () {
    setUp(() {
      Globals.syncScopeBounds = {
        'activity_from': '2026-06-10T14:23:33Z',
        'attendance_from': '2026-09-30',
      };
    });

    test('a period inside the downloaded scope needs no fetch', () async {
      // Given as India-local midnights, as the screens pass them.
      expect(
        await SyncOnDemand.ensureRange(
          'hearing_date',
          DateTime(2026, 6, 11),
          DateTime(2027, 1, 1),
        ),
        isTrue,
      );
      expect(
        await SyncOnDemand.ensureRange(
          'appointments',
          DateTime(2026, 12, 1),
          null,
        ),
        isTrue,
      );
      expect(
        await SyncOnDemand.ensureRange(
          'attendance',
          DateTime(2026, 10, 1),
          DateTime(2026, 11, 1),
        ),
        isTrue,
      );
    });

    test('a period before the scope is not complete offline', () async {
      expect(
        await SyncOnDemand.ensureRange(
          'hearing_date',
          DateTime(2025, 1, 1),
          DateTime(2025, 2, 1),
        ),
        isFalse,
      );
      // Starting one day before the scope is already outside it.
      expect(
        await SyncOnDemand.ensureRange(
          'hearing_date',
          DateTime(2026, 6, 10),
          DateTime(2026, 7, 1),
        ),
        isFalse,
      );
      expect(
        await SyncOnDemand.ensureRange(
          'attendance',
          DateTime(2026, 9, 1),
          DateTime(2026, 10, 1),
        ),
        isFalse,
      );
      expect(
        await SyncOnDemand.ensureRange(
          'hearing_date',
          null,
          DateTime(2026, 1, 1),
        ),
        isFalse,
      );
    });

    test('a fetch that could not run offline is retried when online', () async {
      expect(SyncOnDemand.pendingRetries, 0);
      await SyncOnDemand.ensureRange(
        'hearing_date',
        DateTime(2025, 1, 1),
        DateTime(2025, 2, 1),
      );
      expect(SyncOnDemand.pendingRetries, 1);
      // Asking again offline does not queue it twice.
      await SyncOnDemand.ensureRange(
        'hearing_date',
        DateTime(2025, 1, 1),
        DateTime(2025, 2, 1),
      );
      expect(SyncOnDemand.pendingRetries, 1);
      SyncOnDemand.reset();
      expect(SyncOnDemand.pendingRetries, 0);
    });

    test('unknown scope: even a recent period must be fetched', () async {
      Globals.syncScopeBounds = null;
      expect(
        await SyncOnDemand.ensureRange(
          'hearing_date',
          DateTime(2026, 12, 1),
          null,
        ),
        isFalse,
      );
    });

    test('cases by age are never "in scope" by date', () async {
      expect(
        await SyncOnDemand.ensureRange('cases', DateTime(2026, 12, 1), null),
        isFalse,
      );
    });

    test('an earlier, wider fetch covers the period offline', () async {
      // Fetched before: everything up to the scope start.
      await cover('range|hearing_date||2026-06-11');
      expect(
        await SyncOnDemand.ensureRange(
          'hearing_date',
          DateTime(2022, 4, 1),
          DateTime(2023, 4, 1),
        ),
        isTrue,
      );
      // A period reaching into the scope: only the part before it counts,
      // and that part is covered.
      expect(
        await SyncOnDemand.ensureRange(
          'hearing_date',
          DateTime(2026, 1, 1),
          DateTime(2026, 12, 1),
        ),
        isTrue,
      );
      // Another table is not covered by it.
      expect(
        await SyncOnDemand.ensureRange(
          'appointments',
          DateTime(2022, 4, 1),
          DateTime(2023, 4, 1),
        ),
        isFalse,
      );
    });

    test('a narrower earlier fetch does not cover a wider period', () async {
      await cover('range|hearing_date|2024-04-01|2025-04-01');
      expect(
        await SyncOnDemand.ensureRange(
          'hearing_date',
          DateTime(2023, 4, 1),
          DateTime(2025, 4, 1),
        ),
        isFalse,
      );
      expect(
        await SyncOnDemand.ensureRange(
          'hearing_date',
          DateTime(2024, 6, 1),
          DateTime(2024, 9, 1),
        ),
        isTrue,
      );
    });

    test('a fetched whole table covers every period', () async {
      await cover('all|hearing_date');
      expect(
        await SyncOnDemand.ensureRange(
          'hearing_date',
          null,
          DateTime(2020, 1, 1),
        ),
        isTrue,
      );
      expect(await SyncOnDemand.isComplete('hearing_date'), isTrue);
      expect(await SyncOnDemand.isComplete('cases'), isFalse);
    });
  });

  group('ensureWhere / ensureRows', () {
    test('a fetched case is complete offline', () async {
      await db
          .into(db.cases)
          .insert(
            CasesCompanion.insert(id: 'c1', createdAt: Value(DateTime.now())),
          );
      await cover('eq|hearing_date|case_id|c1');
      await cover('eq|tasks|case_id|c1');
      expect(await SyncOnDemand.ensureCase('c1'), isTrue);
      expect(await SyncOnDemand.ensureCase('c2'), isFalse);
    });

    test('a whole table covers every "where"', () async {
      await cover('all|attendance');
      expect(
        await SyncOnDemand.ensureWhere('attendance', 'employee_id', 'e1'),
        isTrue,
      );
    });

    test('rows already on the device need no fetch', () async {
      await db
          .into(db.cases)
          .insert(
            CasesCompanion.insert(
              id: 'case-1',
              createdAt: Value(DateTime.now()),
            ),
          );
      expect(
        await SyncOnDemand.ensureRows('cases', ['case-1', null, '']),
        isTrue,
      );
      expect(
        await SyncOnDemand.ensureRows('cases', ['case-1', 'case-2']),
        isFalse,
      );
    });

    test('parents already on the device: nothing to fetch', () async {
      await db
          .into(db.cases)
          .insert(
            CasesCompanion.insert(
              id: 'case-1',
              createdAt: Value(DateTime.now()),
            ),
          );
      await db
          .into(db.appTasks)
          .insert(
            AppTasksCompanion.insert(
              id: 't1',
              createdAt: Value(DateTime.now()),
            ),
          );
      // Would throw (no server in tests) if it tried to fetch anything.
      await SyncOnDemand.hydrateParents('hearing_date', [
        {'id': 'h1', 'case_id': 'case-1'},
        {'id': 'h2', 'case_id': null},
        {'id': 'h3', 'case_id': 'gone', 'row_deleted': true},
      ]);
      await SyncOnDemand.hydrateParents('assigned_task', [
        {'id': 'a1', 'task_id': 't1'},
      ]);
      // A case/task already on the device brings no children either.
      await SyncOnDemand.afterRemoteRows(
        'cases',
        [
          {'id': 'case-1'},
        ],
        {'case-1'},
      );
      // Tables without parents or children: nothing to do.
      await SyncOnDemand.afterRemoteRows('attendance', [
        {'id': 'x', 'employee_id': 'e1'},
      ], null);
    });
  });

  test(
    'afterEnsure waits for the fetch and can be listened to twice',
    () async {
      final gate = Completer<bool>();
      var started = 0;
      final stream = SyncOnDemand.afterEnsure(gate.future, () {
        started++;
        return Stream.fromIterable([1, 2]);
      });
      final a = stream.toList();
      final b = stream.toList();
      await Future<void>.delayed(Duration.zero);
      expect(started, 0); // nothing before the fetch is done
      gate.complete(false); // even an incomplete fetch shows the local rows
      expect(await a, [1, 2]);
      expect(await b, [1, 2]);
      expect(started, 2);
    },
  );

  test('afterEnsure stops when the listener cancels', () async {
    final source = StreamController<int>();
    final stream = SyncOnDemand.afterEnsure(
      Future.value(true),
      () => source.stream,
    );
    final seen = <int>[];
    final sub = stream.listen(seen.add);
    await Future<void>.delayed(Duration.zero);
    source.add(1);
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(source.hasListener, isFalse);
    expect(seen, [1]);
    await source.close();
  });

  test('a whole-table download marks every partial table complete', () async {
    for (final t in SyncToDriftAndSubscribe.scopedTables) {
      expect(await SyncOnDemand.isComplete(t), isFalse);
    }
    await SyncOnDemand.markAllComplete();
    for (final t in SyncToDriftAndSubscribe.scopedTables) {
      expect(await SyncOnDemand.isComplete(t), isTrue);
    }
    // Small-firm check needs no server once complete.
    expect(await SyncOnDemand.ensureAllIfSmall('cases'), isTrue);
    expect(await SyncOnDemand.casesCompleteSince(), DateTime.utc(1970));
  });

  test('wiping the local data also forgets what was fetched', () async {
    await cover('all|invoice');
    await db.clearAllTables();
    expect(await db.select(db.syncCoverages).get(), isEmpty);
  });
}
