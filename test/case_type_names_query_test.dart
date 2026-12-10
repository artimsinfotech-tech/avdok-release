import 'package:avdok/database/database.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// The query SupabaseRefFetchService.watchCaseTypeNames runs on the local
/// database: the distinct case type values the cases hold (ids or names),
/// re-run as cases arrive.
void main() {
  test('distinct case types of the local cases, live', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final seen = <List<String>>[];
    final sub = db
        .customSelect(
          'SELECT DISTINCT case_type AS v FROM cases '
          "WHERE case_type IS NOT NULL AND case_type <> ''",
          readsFrom: {db.cases},
        )
        .watch()
        .listen(
          (rows) =>
              seen.add([for (final r in rows) r.read<String>('v')]..sort()),
        );
    addTearDown(sub.cancel);

    Future<void> add(String id, String? type) => db
        .into(db.cases)
        .insert(CasesCompanion.insert(id: id, caseType: Value(type)));
    await add('a', 'Civil Suit');
    await add('b', '3f1f0c1e-2b7a-4c55-9d7e-0a1b2c3d4e5f');
    await add('c', 'Civil Suit');
    await add('d', null);
    await add('e', '');
    await pumpEventQueue();
    expect(seen.last, ['3f1f0c1e-2b7a-4c55-9d7e-0a1b2c3d4e5f', 'Civil Suit']);
  });
}
