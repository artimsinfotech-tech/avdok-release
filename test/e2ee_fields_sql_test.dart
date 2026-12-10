import 'dart:io';

import 'package:avdok/services/e2ee/e2ee_fields.dart';
import 'package:flutter_test/flutter_test.dart';

/// The encrypted-column registry in the e2ee SQL migration must list exactly
/// the columns the app encrypts: the server guard and the migration check
/// use the SQL list, the app the Dart one.
void main() {
  test('SQL registry matches E2eeFields', () {
    // The registry is (re)built by the e2ee migration; later migrations add
    // the columns of new features with another insert.
    const insert =
        'insert into public.e2ee_encrypted_columns (table_name, column_name) values';
    final pairs = <String>{};
    final migrations = Directory('supabase/migrations')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.sql'));
    for (final f in migrations) {
      final sql = f.readAsStringSync();
      var start = sql.indexOf(insert);
      while (start != -1) {
        final end = sql.indexOf(';', start);
        final block = sql.substring(start, end);
        pairs.addAll(
          RegExp(
            r"\('([a-z_]+)', '([a-z_]+)'\)",
          ).allMatches(block).map((m) => '${m[1]}.${m[2]}'),
        );
        start = sql.indexOf(insert, end);
      }
    }
    final dart = {
      for (final e in E2eeFields.tables.entries)
        for (final c in e.value.encrypted) '${e.key}.$c',
    };
    expect(pairs.difference(dart), isEmpty, reason: 'only in SQL');
    expect(dart.difference(pairs), isEmpty, reason: 'only in Dart');
  });
}
