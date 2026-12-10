import 'dart:convert';
import 'dart:typed_data';

import 'package:avdok/services/e2ee/e2ee_crypto.dart';
import 'package:avdok/services/e2ee/e2ee_login_kdf.dart';
import 'package:avdok/services/e2ee/e2ee_rows.dart';
import 'package:avdok/services/e2ee/e2ee_search.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _hex(String h) => Uint8List.fromList([
  for (var i = 0; i < h.length; i += 2)
    int.parse(h.substring(i, i + 2), radix: 16),
]);

String _toHex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('symmetric', () {
    test('round trip with aad', () async {
      final key = E2eeCrypto.newKey();
      final box = await E2eeCrypto.encrypt(key, utf8.encode('hello'), aad: [1]);
      expect(
        utf8.decode(await E2eeCrypto.decrypt(key, box, aad: [1])),
        'hello',
      );
    });

    test('fresh nonce every time', () async {
      final key = E2eeCrypto.newKey();
      final a = await E2eeCrypto.encrypt(key, [1, 2, 3]);
      final b = await E2eeCrypto.encrypt(key, [1, 2, 3]);
      expect(_toHex(a), isNot(_toHex(b)));
    });

    test('wrong key, wrong aad and tampering are rejected', () async {
      final key = E2eeCrypto.newKey();
      final box = await E2eeCrypto.encrypt(key, [9, 9], aad: [1]);
      await expectLater(
        E2eeCrypto.decrypt(E2eeCrypto.newKey(), box, aad: [1]),
        throwsA(isA<E2eeDecryptException>()),
      );
      await expectLater(
        E2eeCrypto.decrypt(key, box, aad: [2]),
        throwsA(isA<E2eeDecryptException>()),
      );
      final bad = Uint8List.fromList(box)..[15] ^= 1;
      await expectLater(
        E2eeCrypto.decrypt(key, bad, aad: [1]),
        throwsA(isA<E2eeDecryptException>()),
      );
      await expectLater(
        E2eeCrypto.decrypt(key, [1, 2, 3]),
        throwsA(isA<E2eeDecryptException>()),
      );
    });
  });

  group('public key', () {
    test('X25519 matches RFC 7748 test vectors', () async {
      final alicePriv = _hex(
        '77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a',
      );
      final bobPriv = _hex(
        '5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb',
      );
      expect(
        _toHex(await E2eeCrypto.publicKeyOf(alicePriv)),
        '8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a',
      );
      expect(
        _toHex(await E2eeCrypto.publicKeyOf(bobPriv)),
        'de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f',
      );
    });

    test('sealed box opens only for the recipient', () async {
      final bob = await E2eeCrypto.newKeyPair();
      final eve = await E2eeCrypto.newKeyPair();
      final firmKey = E2eeCrypto.newKey();
      final sealed = await E2eeCrypto.seal(bob.publicKey, firmKey, aad: [7]);
      expect(
        await E2eeCrypto.openSealed(
          bob.privateKey,
          bob.publicKey,
          sealed,
          aad: [7],
        ),
        firmKey,
      );
      await expectLater(
        E2eeCrypto.openSealed(eve.privateKey, eve.publicKey, sealed, aad: [7]),
        throwsA(isA<E2eeDecryptException>()),
      );
      await expectLater(
        E2eeCrypto.openSealed(bob.privateKey, bob.publicKey, sealed, aad: [8]),
        throwsA(isA<E2eeDecryptException>()),
      );
    });
  });

  group('password key', () {
    test('same password and salt give the same key', () async {
      final salt = E2eeCrypto.randomBytes(16);
      const params = E2eeLoginKdf.params;
      final sw = Stopwatch()..start();
      final a = await E2eeCrypto.passwordKey(
        'correct horse',
        salt,
        params: params,
      );
      // ignore: avoid_print
      print('Argon2id (login params) took ${sw.elapsedMilliseconds} ms');
      final b = await E2eeCrypto.passwordKey(
        'correct horse',
        salt,
        params: params,
      );
      final c = await E2eeCrypto.passwordKey(
        'correct horsE',
        salt,
        params: params,
      );
      final d = await E2eeCrypto.passwordKey(
        'correct horse',
        E2eeCrypto.randomBytes(16),
        params: params,
      );
      expect(a, b);
      expect(a, isNot(c));
      expect(a, isNot(d));
      expect(a.length, 32);
    });
  });

  group('encoding', () {
    test('base32 round trip and forgiving input', () {
      for (var n = 0; n < 40; n++) {
        final bytes = E2eeCrypto.randomBytes(16);
        final s = E2eeCrypto.base32(bytes);
        expect(s.length, 26);
        expect(E2eeCrypto.unbase32(s), bytes);
        final messy = s.toLowerCase().replaceAllMapped(
          RegExp('.{4}'),
          (m) => '${m[0]}-',
        );
        expect(E2eeCrypto.unbase32(messy), bytes);
      }
      expect(() => E2eeCrypto.unbase32('ABC!'), throwsFormatException);
    });

    test('b64 round trip', () {
      for (var n = 0; n < 20; n++) {
        final bytes = E2eeCrypto.randomBytes(n);
        expect(E2eeCrypto.unb64(E2eeCrypto.b64(bytes)), bytes);
      }
    });
  });

  group('rows', () {
    late E2eeFirmKeyring ring;
    final firmKey = E2eeCrypto.newKey();

    setUp(() async {
      ring = await E2eeFirmKeyring.fromFirmKeys('firm-1', {1: firmKey});
    });

    Map<String, dynamic> invoiceRow() => {
      'id': 'inv-1',
      'firm_id': 'firm-1',
      'invoice_number': 'INV-25-26-0001',
      'invoice_date': '2026-12-01T00:00:00.000Z',
      'client_id': 'client-1',
      'items': '[{"name":"Drafting","amount":5000}]',
      'grand_total': 5900.5,
      'tds_percentage': 10,
      'receipt_amount': 0.0,
      'subject': 'Loan recovery',
      'row_deleted': false,
    };

    test(
      'encryptPayload encrypts each column on its own; decryptRow restores',
      () async {
        final row = invoiceRow();
        final cloud = await E2eeRows.encryptPayload(
          table: 'invoice',
          id: 'inv-1',
          payload: row,
          fullValues: row,
          keyring: ring,
        );
        // Every encrypted column of the payload holds its own ciphertext.
        for (final c in ['items', 'tds_percentage', 'subject']) {
          expect(E2eeRows.isCipher(cloud[c]), isTrue, reason: c);
          expect(cloud[c], startsWith('e2.1.'));
        }
        expect(cloud['subject'], isNot(contains('Loan')));
        // Columns not in the payload are not sent (the server keeps them).
        expect(cloud.containsKey('bank_details'), isFalse);
        // Amounts the server computes with stay plaintext.
        expect(cloud['grand_total'], 5900.5);
        expect(cloud['receipt_amount'], 0.0);
        expect(cloud['invoice_number'], 'INV-25-26-0001');
        expect(cloud['invoice_date'], row['invoice_date']);

        final back = await E2eeRows.decryptRow('invoice', cloud, ring);
        expect(back['grand_total'], 5900.5);
        expect(back['tds_percentage'], 10);
        expect(back['subject'], 'Loan recovery');
        // jsonb columns come back decoded, as PostgREST returns them.
        expect(back['items'], [
          {'name': 'Drafting', 'amount': 5000},
        ]);
        expect(back['bank_details'], isNull);
        expect(back['invoice_number'], 'INV-25-26-0001');
      },
    );

    test('a cleared field is an encrypted null, not an empty column', () async {
      final cloud = await E2eeRows.encryptPayload(
        table: 'invoice',
        id: 'inv-1',
        payload: {'id': 'inv-1', 'subject': null},
        fullValues: null,
        keyring: ring,
      );
      expect(E2eeRows.isCipher(cloud['subject']), isTrue);
      final back = await E2eeRows.decryptRow('invoice', cloud, ring);
      expect(back['subject'], isNull);
    });

    test('two members edit different fields: both edits survive', () async {
      // The server row after a full save.
      final server = await E2eeRows.encryptPayload(
        table: 'invoice',
        id: 'inv-1',
        payload: invoiceRow(),
        fullValues: invoiceRow(),
        keyring: ring,
      );
      // Member A changes the subject, member B the file number, each from
      // an older copy; each save carries only its own field.
      final a = await E2eeRows.encryptPayload(
        table: 'invoice',
        id: 'inv-1',
        payload: {'id': 'inv-1', 'subject': 'Recovery suit'},
        fullValues: null,
        keyring: ring,
      );
      final b = await E2eeRows.encryptPayload(
        table: 'invoice',
        id: 'inv-1',
        payload: {'id': 'inv-1', 'file_number': 'F-77'},
        fullValues: null,
        keyring: ring,
      );
      // apply_sync_batch sets only the keys present.
      final merged = {...server, ...a, ...b};
      final back = await E2eeRows.decryptRow('invoice', merged, ring);
      expect(back['subject'], 'Recovery suit');
      expect(back['file_number'], 'F-77');
      expect(back['items'], [
        {'name': 'Drafting', 'amount': 5000},
      ]);
    });

    test('a payload without encrypted columns is sent as is', () async {
      final cloud = await E2eeRows.encryptPayload(
        table: 'invoice',
        id: 'inv-1',
        payload: {'id': 'inv-1', 'row_deleted': true, 'grand_total': 1},
        fullValues: null,
        keyring: ring,
      );
      expect(cloud, {'id': 'inv-1', 'row_deleted': true, 'grand_total': 1});
    });

    test(
      'a case field changing needs the full row for its search tokens',
      () async {
        await expectLater(
          E2eeRows.encryptPayload(
            table: 'cases',
            id: 'c1',
            payload: {'id': 'c1', 'case_number': 'OS 1/2025'},
            fullValues: null,
            keyring: ring,
          ),
          throwsStateError,
        );
        // A non-search field does not.
        final cloud = await E2eeRows.encryptPayload(
          table: 'cases',
          id: 'c1',
          payload: {'id': 'c1', 'judge': 'Hon. R. Sen'},
          fullValues: null,
          keyring: ring,
        );
        expect(cloud.containsKey('search_tokens'), isFalse);
      },
    );

    test(
      'a value moved to another column, row or firm does not decrypt',
      () async {
        final cloud = await E2eeRows.encryptPayload(
          table: 'invoice',
          id: 'inv-1',
          payload: invoiceRow(),
          fullValues: invoiceRow(),
          keyring: ring,
        );
        await expectLater(
          E2eeRows.decryptRow('invoice', {...cloud, 'id': 'inv-2'}, ring),
          throwsA(isA<E2eeDecryptException>()),
        );
        await expectLater(
          E2eeRows.decryptRow('invoice', {
            ...cloud,
            'file_number': cloud['subject'],
          }, ring),
          throwsA(isA<E2eeDecryptException>()),
        );
        await expectLater(
          E2eeRows.decryptRow('receipt_payment', {
            'id': 'inv-1',
            'summary': cloud['subject'],
          }, ring),
          throwsA(isA<E2eeDecryptException>()),
        );
        final otherFirm = await E2eeFirmKeyring.fromFirmKeys('firm-2', {
          1: firmKey,
        });
        await expectLater(
          E2eeRows.decryptRow('invoice', {...cloud}, otherFirm),
          throwsA(isA<E2eeDecryptException>()),
        );
      },
    );

    test('plaintext rows pass through; missing key is an error', () async {
      final row = invoiceRow();
      expect(await E2eeRows.decryptRow('invoice', row, ring), row);
      expect(await E2eeRows.decryptRow('clients', {'id': 'x'}, null), {
        'id': 'x',
      });
      final cloud = await E2eeRows.encryptPayload(
        table: 'invoice',
        id: 'inv-1',
        payload: row,
        fullValues: row,
        keyring: ring,
      );
      await expectLater(
        E2eeRows.decryptRow('invoice', cloud, null),
        throwsA(isA<E2eeDecryptException>()),
      );
    });

    test('ciphertext test matches the server rule', () {
      expect(E2eeRows.isCipher('e2.1.${'A' * 38}'), isTrue);
      expect(E2eeRows.isCipher('e2.12.${'a_-9' * 12}'), isTrue);
      expect(E2eeRows.isCipher('e2.1.short'), isFalse);
      expect(E2eeRows.isCipher('e1.1.${'A' * 40}'), isFalse);
      expect(E2eeRows.isCipher('e2.5 OS 1/2024'), isFalse);
      expect(E2eeRows.isCipher(42), isFalse);
      expect(E2eeRows.isCipher(null), isFalse);
    });

    test(
      'rotation: old versions still decrypt, new data uses newest',
      () async {
        final rotated = await E2eeFirmKeyring.fromFirmKeys('firm-1', {
          1: firmKey,
          2: E2eeCrypto.newKey(),
        });
        expect(rotated.currentVersion, 2);
        final c1 = await E2eeRows.encryptColumn(
          table: 'tasks',
          id: 't1',
          column: 'task_details',
          value: 'old',
          keyring: ring,
        );
        expect(
          await E2eeRows.decryptColumn(
            table: 'tasks',
            id: 't1',
            column: 'task_details',
            cipher: c1,
            keyring: rotated,
          ),
          'old',
        );
        final c2 = await E2eeRows.encryptColumn(
          table: 'tasks',
          id: 't1',
          column: 'task_details',
          value: 'new',
          keyring: rotated,
        );
        expect(E2eeRows.versionOf(c2), 2);
        await expectLater(
          E2eeRows.decryptColumn(
            table: 'tasks',
            id: 't1',
            column: 'task_details',
            cipher: c2,
            keyring: ring,
          ),
          throwsA(isA<E2eeDecryptException>()),
        );
        // Search tokens do not change with rotation.
        expect(rotated.searchKey, ring.searchKey);
      },
    );

    test('timestamps and json in cases', () async {
      final row = {
        'id': 'c1',
        'case_number': 'OS 123/2024',
        'case_filling_date': DateTime.utc(2024, 3, 5),
        'applicant_advocate_logs': [
          {'from': 'a', 'to': 'b'},
        ],
        'case_status': 'Ongoing',
      };
      final cloud = await E2eeRows.encryptPayload(
        table: 'cases',
        id: 'c1',
        payload: row,
        fullValues: row,
        keyring: ring,
      );
      expect(cloud['case_status'], 'Ongoing');
      expect(cloud['search_tokens'], isA<List<String>>());
      final back = await E2eeRows.decryptRow('cases', cloud, ring);
      expect(back['case_filling_date'], '2024-03-05T00:00:00.000Z');
      expect(back['applicant_advocate_logs'], [
        {'from': 'a', 'to': 'b'},
      ]);
      expect(back.containsKey('search_tokens'), isFalse);
    });
  });

  group('search', () {
    final key = E2eeCrypto.newKey();

    Future<bool> matches(List<String?> texts, String query) async {
      final row = (await E2eeSearch.rowTokens(key, texts)).toSet();
      final q = await E2eeSearch.queryTokens(key, query);
      return q.isNotEmpty && row.containsAll(q);
    }

    test('substring, case and punctuation', () async {
      final texts = ['OS 123/2024', 'DLCT010012342024', 'Ramesh Kumar'];
      expect(await matches(texts, 'ramesh'), isTrue);
      expect(await matches(texts, 'KUMAR'), isTrue);
      expect(await matches(texts, 'mesh'), isTrue);
      expect(await matches(texts, '123/2024'), isTrue);
      expect(await matches(texts, 'dlct0100'), isTrue);
      expect(await matches(texts, 'suresh'), isFalse);
      expect(await matches(texts, 'os'), isTrue);
      expect(await matches(texts, '   '), isFalse);
    });

    test('non-latin scripts', () async {
      expect(await matches(['रमेश कुमार'], 'कुमार'), isTrue);
      expect(await matches(['রমেশ'], 'রমেশ'), isTrue);
    });

    test('tokens hide the text and depend on the key', () async {
      final a = await E2eeSearch.rowTokens(key, ['Ramesh']);
      final b = await E2eeSearch.rowTokens(E2eeCrypto.newKey(), ['Ramesh']);
      expect(a.join(), isNot(contains('ram')));
      expect(a.toSet().intersection(b.toSet()), isEmpty);
      expect(a.every((t) => t.length == 12), isTrue);
    });
  });
}
