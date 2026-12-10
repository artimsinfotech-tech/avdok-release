import 'dart:convert';

import 'package:crypto/crypto.dart' as hash;

import 'e2ee_crypto.dart';

/// Server-side search over encrypted text with keyed trigram tokens.
///
/// A row's searchable text is lower-cased and split into words (letters and
/// digits of any script). Each word of three or more characters gives its
/// trigrams; a shorter word gives itself. Every piece becomes
/// `b64(HMAC(searchKey, piece))` cut to 12 characters. The server stores
/// these tokens and answers a query with `search_tokens @> queryTokens`,
/// without ever seeing the text. Matching every trigram of every query word
/// may return a little more than a real substring match; callers filter the
/// returned rows again on the device.
class E2eeSearch {
  E2eeSearch._();

  /// Tokens beyond this are dropped from a row (very long text).
  static const maxTokensPerRow = 600;

  static const _tokenBytes = 9; // 12 base64 characters

  static final _separator = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  /// The searchable pieces of [text], deduplicated.
  static Set<String> pieces(String? text) {
    if (text == null) return const {};
    final out = <String>{};
    for (final word in text.toLowerCase().split(_separator)) {
      if (word.isEmpty) continue;
      final runes = word.runes.toList();
      if (runes.length < 3) {
        out.add('w:$word');
        continue;
      }
      for (var i = 0; i + 3 <= runes.length; i++) {
        out.add('t:${String.fromCharCodes(runes.sublist(i, i + 3))}');
      }
    }
    return out;
  }

  /// Tokens of every text in [texts] (a row's searchable columns).
  static Future<List<String>> rowTokens(
    List<int> searchKey,
    Iterable<String?> texts,
  ) async {
    final all = <String>{};
    for (final t in texts) {
      all.addAll(pieces(t));
    }
    final mac = hash.Hmac(hash.sha256, searchKey);
    final tokens = <String>{};
    for (final p in all) {
      if (tokens.length >= maxTokensPerRow) break;
      tokens.add(_token(mac, p));
    }
    final list = tokens.toList()..sort();
    return list;
  }

  /// Tokens a row must all contain to match [query]; empty when the query
  /// has nothing searchable.
  static Future<List<String>> queryTokens(
    List<int> searchKey,
    String query,
  ) async {
    final mac = hash.Hmac(hash.sha256, searchKey);
    return {for (final p in pieces(query)) _token(mac, p)}.toList()..sort();
  }

  // Synchronous HMAC (package:crypto): a row has dozens of pieces, and an
  // async WebCrypto call per piece is far too slow in the browser.
  static String _token(hash.Hmac mac, String piece) {
    final bytes = mac.convert(utf8.encode(piece)).bytes;
    return E2eeCrypto.b64(bytes.sublist(0, _tokenBytes));
  }
}
