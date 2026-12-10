import 'dart:convert';
import 'dart:typed_data';

import 'package:avdok/services/e2ee/e2ee.dart';
import 'package:avdok/services/e2ee/e2ee_crypto.dart';
import 'package:avdok/services/e2ee/e2ee_files.dart';
import 'package:avdok/services/e2ee/e2ee_rows.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late E2eeFirmKeyring ring;
  setUp(() async {
    ring = await E2eeFirmKeyring.fromFirmKeys('firm-1', {
      1: E2eeCrypto.newKey(),
    });
  });

  test('round trip; ciphertext hides the content', () async {
    final pdf = Uint8List.fromList('%PDF-1.7 secret judgement'.codeUnits);
    final enc = await E2eeFiles.encrypt(pdf, ring);
    expect(E2eeFiles.isEncrypted(enc), isTrue);
    expect(String.fromCharCodes(enc).contains('secret'), isFalse);
    expect(await E2eeFiles.decrypt(enc, ring), pdf);
  });

  test('plain (older) files pass through untouched', () async {
    final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);
    expect(E2eeFiles.isEncrypted(png), isFalse);
    expect(await E2eeFiles.decrypt(png, null), png);
  });

  test('another firm, a tampered byte or no key: refused', () async {
    final enc = await E2eeFiles.encrypt(
      Uint8List.fromList(List.filled(1000, 7)),
      ring,
    );
    final other = await E2eeFirmKeyring.fromFirmKeys('firm-2', {
      1: E2eeCrypto.newKey(),
    });
    await expectLater(
      E2eeFiles.decrypt(enc, other),
      throwsA(isA<E2eeDecryptException>()),
    );
    final bad = Uint8List.fromList(enc)..[enc.length - 1] ^= 1;
    await expectLater(
      E2eeFiles.decrypt(bad, ring),
      throwsA(isA<E2eeDecryptException>()),
    );
    await expectLater(
      E2eeFiles.decrypt(enc, null),
      throwsA(isA<E2eeDecryptException>()),
    );
  });

  test('old key versions still open after rotation', () async {
    final k1 = E2eeCrypto.newKey();
    final v1 = await E2eeFirmKeyring.fromFirmKeys('firm-1', {1: k1});
    final enc = await E2eeFiles.encrypt(Uint8List.fromList([1, 2, 3]), v1);
    final v2 = await E2eeFirmKeyring.fromFirmKeys('firm-1', {
      1: k1,
      2: E2eeCrypto.newKey(),
    });
    expect(await E2eeFiles.decrypt(enc, v2), [1, 2, 3]);
    final enc2 = await E2eeFiles.encrypt(Uint8List.fromList([4]), v2);
    expect(enc2.sublist(6, 10), [0, 0, 0, 2]);
  });

  test('firm not encrypted: uploads go out unchanged', () async {
    final bytes = Uint8List.fromList([1, 2, 3]);
    expect(identical(await E2eeFiles.forUpload(bytes), bytes), isTrue);
    expect(identical(await E2eeFiles.afterDownload(bytes), bytes), isTrue);
  });

  test('locked device: a download waits for the key, then decrypts', () async {
    final ring = await E2eeFirmKeyring.fromFirmKeys('firm-1', {
      1: E2eeCrypto.newKey(),
    });
    final plain = Uint8List.fromList(utf8.encode('logo bytes'));
    final stored = await E2eeFiles.encrypt(plain, ring);
    E2ee.keyring = null;
    var done = false;
    final pending = E2eeFiles.afterDownload(stored).then((b) {
      done = true;
      return b;
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(done, isFalse, reason: 'must wait while locked, not fail');
    // Unlocking sets the key and moves the gate.
    E2ee.keyring = ring;
    E2ee.gate.value = E2eeGate.ready;
    expect(await pending, plain);
    E2ee.keyring = null;
    E2ee.gate.value = E2eeGate.none;
  });

  test('speed: a 5 MB file', () async {
    final big = Uint8List(5 * 1024 * 1024);
    final sw = Stopwatch()..start();
    final enc = await E2eeFiles.encrypt(big, ring);
    final encMs = sw.elapsedMilliseconds;
    sw.reset();
    final back = await E2eeFiles.decrypt(enc, ring);
    // ignore: avoid_print
    print('5 MB: encrypt $encMs ms, decrypt ${sw.elapsedMilliseconds} ms');
    expect(back.length, big.length);
  });
}
