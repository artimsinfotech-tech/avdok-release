import 'dart:io';

import 'package:avdok/database/database.dart';
import 'package:avdok/database/db_file_location_io.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('avdok_db_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  test(
    'an old file whose migration throws is rebuilt, not left broken',
    () async {
      final path = '${dir.path}/advok.sqlite';
      // Version 1 file without the `users` table the v2 step alters: the
      // unguarded `ALTER TABLE users ...` throws.
      final raw = sqlite3.open(path)
        ..execute('CREATE TABLE junk (x INTEGER)')
        ..execute('PRAGMA user_version = 1');
      raw.dispose();

      AppDatabase.localDataWasReset = false;
      final db = AppDatabase.forTesting(NativeDatabase(File(path)));
      // Opens the database (runs the migration) and must not throw.
      final rows = await db.select(db.designation).get();
      expect(rows, isEmpty);
      expect(AppDatabase.localDataWasReset, isTrue);

      // Writable with the current schema, and the version was saved.
      await db
          .into(db.designation)
          .insert(
            DesignationCompanion.insert(
              id: 'd1',
              createdAt: Value(DateTime.now()),
            ),
          );
      expect(await db.select(db.designation).get(), hasLength(1));
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.data.values.first, db.schemaVersion);
      final junk = await db
          .customSelect("SELECT name FROM sqlite_master WHERE name='junk'")
          .get();
      expect(junk, isEmpty);
      await db.close();

      // Reopening runs no migration and keeps the data.
      AppDatabase.localDataWasReset = false;
      final again = AppDatabase.forTesting(NativeDatabase(File(path)));
      expect(await again.select(again.designation).get(), hasLength(1));
      expect(AppDatabase.localDataWasReset, isFalse);
      await again.close();
    },
  );

  test('a corrupt file is set aside, a healthy one is kept', () async {
    final bad = File('${dir.path}/bad.sqlite')
      ..writeAsStringSync('this is not a database' * 200);
    await setAsideIfUnusable(bad.path);
    expect(bad.existsSync(), isFalse);
    expect(
      dir.listSync().any((f) => f.path.contains('bad.sqlite.unusable-')),
      isTrue,
    );

    final goodPath = '${dir.path}/good.sqlite';
    sqlite3.open(goodPath)
      ..execute('CREATE TABLE t (x)')
      ..execute('INSERT INTO t VALUES (1)')
      ..dispose();
    await setAsideIfUnusable(goodPath);
    expect(File(goodPath).existsSync(), isTrue);
    final reopened = sqlite3.open(goodPath);
    expect(reopened.select('SELECT x FROM t').first['x'], 1);
    reopened.dispose();
  });
}
