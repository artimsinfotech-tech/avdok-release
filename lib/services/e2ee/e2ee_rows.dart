import 'dart:convert';
import 'dart:typed_data';

import 'e2ee_crypto.dart';
import 'e2ee_fields.dart';
import 'e2ee_search.dart';

/// The unlocked keys of one firm: every firm-key version the device holds,
/// the data key of each, and the search key.
class E2eeFirmKeyring {
  E2eeFirmKeyring._(
    this.firmId,
    this.currentVersion,
    this._dataKeys,
    this.searchKey,
  );

  final String firmId;

  /// Version new data is encrypted with (the highest one held).
  final int currentVersion;

  final Map<int, Uint8List> _dataKeys;

  /// Key of the search tokens. Derived from the firm's first key version so
  /// tokens stay valid across key rotations.
  final Uint8List searchKey;

  /// Builds the keyring from raw firm keys by version (at least one).
  static Future<E2eeFirmKeyring> fromFirmKeys(
    String firmId,
    Map<int, List<int>> firmKeys,
  ) async {
    if (firmKeys.isEmpty) throw ArgumentError('no firm keys');
    final versions = firmKeys.keys.toList()..sort();
    final dataKeys = <int, Uint8List>{
      for (final v in versions)
        v: await E2eeCrypto.hkdf(firmKeys[v]!, 'avdok/data/v1'),
    };
    final searchKey = await E2eeCrypto.hkdf(
      firmKeys[versions.first]!,
      'avdok/search/v1',
    );
    return E2eeFirmKeyring._(firmId, versions.last, dataKeys, searchKey);
  }

  bool hasVersion(int v) => _dataKeys.containsKey(v);

  /// The data key of version [v] (also used for files, with their own AAD).
  /// Throws [E2eeDecryptException] when this device does not hold it.
  Uint8List dataKey(int v) => _dataKey(v);

  Uint8List _dataKey(int v) {
    final k = _dataKeys[v];
    if (k == null) {
      throw E2eeDecryptException('Firm key version $v is not on this device');
    }
    return k;
  }
}

/// Encrypts and decrypts rows in their Supabase shape (snake_case keys,
/// `jsonb` columns as decoded JSON, timestamps as ISO strings).
///
/// Every encrypted column holds its own value,
/// `e2.<keyVersion>.<base64url(nonce ‖ ciphertext ‖ tag)>`, the plaintext
/// being the JSON of that one value (a cleared field is an encrypted
/// `null`). The AAD binds it to table, row id, column, firm and key version,
/// so a value moved to another column, row, table or firm does not decrypt.
/// A save sends only the columns it changes: two people editing different
/// fields of one record do not overwrite each other.
class E2eeRows {
  E2eeRows._();

  static const _prefix = 'e2';

  /// Same rule as the server's `app.e2ee_is_cipher`.
  static final _cipherPattern = RegExp(r'^e2\.[0-9]+\.[A-Za-z0-9_-]{38,}$');

  /// Whether [value] is a column ciphertext.
  static bool isCipher(Object? value) =>
      value is String && _cipherPattern.hasMatch(value);

  static List<int> _aad(
    String table,
    String id,
    String column,
    String firmId,
    int v,
  ) => utf8.encode('avdok/col|$table|$id|$column|$firmId|$v');

  /// [value] in the representation that is encrypted for [column].
  static Object? cloudValue(E2eeTableSpec spec, String column, Object? value) {
    if (value == null) return null;
    if (spec.json.contains(column) && value is String) {
      if (value.trim().isEmpty) return null;
      try {
        return jsonDecode(value);
      } catch (_) {
        return value; // not JSON: keep the text rather than lose it
      }
    }
    if (value is DateTime) return value.toUtc().toIso8601String();
    return value;
  }

  /// The ciphertext of [value] for [column] of row [id] of [table].
  static Future<String> encryptColumn({
    required String table,
    required String id,
    required String column,
    required Object? value,
    required E2eeFirmKeyring keyring,
  }) async {
    final v = keyring.currentVersion;
    final box = await E2eeCrypto.encrypt(
      keyring._dataKey(v),
      utf8.encode(jsonEncode(value)),
      aad: _aad(table, id, column, keyring.firmId, v),
    );
    return '$_prefix.$v.${E2eeCrypto.b64(box)}';
  }

  /// The value inside [cipher] (from [encryptColumn]).
  static Future<Object?> decryptColumn({
    required String table,
    required String id,
    required String column,
    required String cipher,
    required E2eeFirmKeyring keyring,
  }) async {
    final v = versionOf(cipher);
    if (v == null) throw E2eeDecryptException('Not an e2 value');
    final clear = await E2eeCrypto.decrypt(
      keyring._dataKey(v),
      E2eeCrypto.unb64(cipher.split('.')[2]),
      aad: _aad(table, id, column, keyring.firmId, v),
    );
    return jsonDecode(utf8.decode(clear));
  }

  /// The key version [cipher] was written with, or null when it is not a
  /// column ciphertext.
  static int? versionOf(Object? cipher) {
    if (cipher is! String) return null;
    final parts = cipher.split('.');
    if (parts.length != 3 || parts[0] != _prefix) return null;
    return int.tryParse(parts[1]);
  }

  /// Turns [payload] (what is about to be sent for row [id] of [table]) into
  /// its encrypted form: every encrypted column IN the payload is replaced
  /// by its ciphertext (null included); columns not in it are left alone on
  /// the server.
  ///
  /// For cases, a payload that sets a searchable column also gets the row's
  /// `search_tokens`, computed from [fullValues]: the row's complete values
  /// after this write (required then).
  static Future<Map<String, dynamic>> encryptPayload({
    required String table,
    required String id,
    required Map<String, dynamic> payload,
    required Map<String, dynamic>? fullValues,
    required E2eeFirmKeyring keyring,
  }) async {
    final spec = E2eeFields.tables[table];
    if (spec == null) return payload;
    final out = Map<String, dynamic>.of(payload)
      ..remove(E2eeFields.searchColumn);
    for (final c in spec.encrypted) {
      if (!payload.containsKey(c)) continue;
      out[c] = await encryptColumn(
        table: table,
        id: id,
        column: c,
        value: cloudValue(spec, c, payload[c]),
        keyring: keyring,
      );
    }
    if (touchesSearch(spec, payload)) {
      if (fullValues == null) {
        throw StateError('E2eeRows: $table $id search tokens need the row');
      }
      out[E2eeFields.searchColumn] = await searchTokens(
        spec,
        fullValues,
        keyring,
      );
    }
    return out;
  }

  /// Whether [data] sets a column the row's search tokens come from.
  static bool touchesSearch(E2eeTableSpec spec, Map<String, dynamic> data) =>
      spec.search.any(data.containsKey);

  /// The search tokens of a row with these (plaintext) [values].
  static Future<List<String>> searchTokens(
    E2eeTableSpec spec,
    Map<String, dynamic> values,
    E2eeFirmKeyring keyring,
  ) => E2eeSearch.rowTokens(keyring.searchKey, [
    for (final c in spec.search) cloudValue(spec, c, values[c])?.toString(),
  ]);

  /// Whether [row] carries anything that needs the firm key.
  static bool needsKey(String table, Map<String, dynamic> row) {
    final spec = E2eeFields.tables[table];
    if (spec == null) return false;
    return spec.encrypted.any((c) => isCipher(row[c]));
  }

  /// [row] (as Supabase returned it) with its encrypted columns decrypted
  /// and `search_tokens` removed. A column that is not ciphertext is
  /// plaintext (a firm that is not encrypted, or a value a server job wrote)
  /// and kept as it is.
  static Future<Map<String, dynamic>> decryptRow(
    String table,
    Map<String, dynamic> row,
    E2eeFirmKeyring? keyring,
  ) async {
    final spec = E2eeFields.tables[table];
    if (spec == null) return row;
    final out = Map<String, dynamic>.of(row)..remove(E2eeFields.searchColumn);
    if (!needsKey(table, row)) return out;
    if (keyring == null) {
      throw E2eeDecryptException('No firm key on this device');
    }
    final id = row['id'].toString();
    for (final c in spec.encrypted) {
      final value = row[c];
      if (!isCipher(value)) continue;
      out[c] = await decryptColumn(
        table: table,
        id: id,
        column: c,
        cipher: value as String,
        keyring: keyring,
      );
    }
    return out;
  }
}
