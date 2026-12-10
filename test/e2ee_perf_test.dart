import 'package:avdok/services/e2ee/e2ee_crypto.dart';
import 'package:avdok/services/e2ee/e2ee_rows.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bulk row encrypt/decrypt speed', () async {
    final ring = await E2eeFirmKeyring.fromFirmKeys('f', {
      1: E2eeCrypto.newKey(),
    });
    const n = 3000;
    final rows = [
      for (var i = 0; i < n; i++)
        {
          'id': 'case-$i',
          'case_number': 'OS $i/2024',
          'cnr_number': 'DLCT0100${i}2024',
          'applicant_name': 'Applicant name number $i',
          'respondent_name': 'Respondent name number $i',
          'applicant_address': '221B Baker Street, New Delhi 1100$i',
          'court': 'District Court',
          'judge': 'Hon. Judge $i',
          'case_status': 'Ongoing',
        },
    ];
    final sw = Stopwatch()..start();
    final enc = <Map<String, dynamic>>[];
    for (final r in rows) {
      enc.add(
        await E2eeRows.encryptPayload(
          table: 'cases',
          id: r['id']!,
          payload: r,
          fullValues: r,
          keyring: ring,
        ),
      );
    }
    final tEnc = sw.elapsedMilliseconds;
    sw.reset();
    for (final r in enc) {
      await E2eeRows.decryptRow('cases', r, ring);
    }
    // ignore: avoid_print
    print(
      '$n cases: encrypt+tokens ${tEnc}ms, decrypt ${sw.elapsedMilliseconds}ms',
    );
  });
}
