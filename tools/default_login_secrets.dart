// Prints SQL that gives auth accounts the starting password
// (E2eeLoginKdf.defaultPassword) and makes them choose their own at the
// next sign-in.
//
//   dart run tools/default_login_secrets.dart < accounts.json > set.sql
//
// accounts.json: [{"id": "<auth user id>", "email": "..."}, ...]
//
// The SQL holds working login secrets: keep it out of the repository and
// delete it after use.
import 'dart:convert';
import 'dart:io';

import 'package:avdok/services/e2ee/e2ee_login_kdf.dart';

final _uuid = RegExp(r'^[0-9a-f-]{36}$');

String _lit(String s) => "'${s.replaceAll("'", "''")}'";

Future<void> main() async {
  final accounts = (jsonDecode(await stdin.transform(utf8.decoder).join())
          as List)
      .cast<Map<String, dynamic>>();
  stdout.writeln('-- ${accounts.length} accounts');
  for (final a in accounts) {
    final id = a['id'] as String;
    final email = E2eeLoginKdf.normalizeEmail(a['email'] as String);
    if (!_uuid.hasMatch(id)) throw FormatException('bad id: $id');
    final s = await E2eeLoginKdf.derive(email, E2eeLoginKdf.defaultPassword);
    stdout.writeln(
      'update auth.users set '
      "encrypted_password = extensions.crypt(${_lit(s.loginSecret)}, "
      "extensions.gen_salt('bf', 10)), "
      "raw_user_meta_data = coalesce(raw_user_meta_data, '{}'::jsonb) || "
      "'{\"must_change_password\": true}'::jsonb, "
      'updated_at = now() '
      "where id = ${_lit(id)} and lower(email) = ${_lit(email)};",
    );
  }
}
