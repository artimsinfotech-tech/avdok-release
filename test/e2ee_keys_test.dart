import 'package:avdok/services/e2ee/e2ee_crypto.dart';
import 'package:avdok/services/e2ee/e2ee_key_material.dart';
import 'package:avdok/services/e2ee/e2ee_rows.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const firm = 'firm-1';
  const admin = 'user-admin';
  const member = 'user-member';

  test('admin shares the firm key; member reads admin data', () async {
    final adminPair = await E2eeCrypto.newKeyPair();
    final memberPair = await E2eeCrypto.newKeyPair();
    final firmKey = E2eeCrypto.newKey();

    // Admin encrypts a row.
    final adminRing = await E2eeFirmKeyring.fromFirmKeys(firm, {1: firmKey});
    final enc = await E2eeRows.encryptColumn(
      table: 'tasks',
      id: 't1',
      column: 'task_details',
      value: 'File reply by Friday',
      keyring: adminRing,
    );

    // Admin approves the member.
    final sealed = await E2eeKeyMaterial.sealShare(
      firmId: firm,
      version: 1,
      userId: member,
      publicKey: memberPair.publicKey,
      firmKey: firmKey,
    );
    final opened = await E2eeKeyMaterial.openShare(
      firmId: firm,
      version: 1,
      userId: member,
      privateKey: memberPair.privateKey,
      publicKey: memberPair.publicKey,
      sealed: sealed,
    );
    final memberRing = await E2eeFirmKeyring.fromFirmKeys(firm, {1: opened});
    expect(
      await E2eeRows.decryptColumn(
        table: 'tasks',
        id: 't1',
        column: 'task_details',
        cipher: enc,
        keyring: memberRing,
      ),
      'File reply by Friday',
    );

    // A share copied to another user, version or firm does not open.
    for (final (f, v, u) in [
      (firm, 1, admin),
      (firm, 2, member),
      ('firm-2', 1, member),
    ]) {
      await expectLater(
        E2eeKeyMaterial.openShare(
          firmId: f,
          version: v,
          userId: u,
          privateKey: memberPair.privateKey,
          publicKey: memberPair.publicKey,
          sealed: sealed,
        ),
        throwsA(isA<E2eeDecryptException>()),
      );
    }
    // The admin's own key pair cannot open the member's share.
    await expectLater(
      E2eeKeyMaterial.openShare(
        firmId: firm,
        version: 1,
        userId: member,
        privateKey: adminPair.privateKey,
        publicKey: adminPair.publicKey,
        sealed: sealed,
      ),
      throwsA(isA<E2eeDecryptException>()),
    );
  });

  test('recovery key restores the firm key; wrong key fails', () async {
    final firmKey = E2eeCrypto.newKey();
    final recovery = E2eeKeyMaterial.newRecoveryKey();
    final text = E2eeKeyMaterial.formatRecoveryKey(recovery);
    expect(RegExp(r'^([A-Z2-7]{4}-){6}[A-Z2-7]{2}$').hasMatch(text), isTrue);

    final wrapped = await E2eeKeyMaterial.wrapWithRecovery(
      firmId: firm,
      version: 1,
      recoveryKey: recovery,
      firmKey: firmKey,
    );
    // Typed back by a human: lower case, spaces instead of dashes.
    final typed = text.toLowerCase().replaceAll('-', ' ');
    final parsed = E2eeKeyMaterial.parseRecoveryKey(typed);
    expect(parsed, recovery);
    expect(
      await E2eeKeyMaterial.unwrapWithRecovery(
        firmId: firm,
        version: 1,
        recoveryKey: parsed!,
        wrapped: wrapped,
      ),
      firmKey,
    );
    await expectLater(
      E2eeKeyMaterial.unwrapWithRecovery(
        firmId: firm,
        version: 1,
        recoveryKey: E2eeKeyMaterial.newRecoveryKey(),
        wrapped: wrapped,
      ),
      throwsA(isA<E2eeDecryptException>()),
    );
    expect(E2eeKeyMaterial.parseRecoveryKey('not a key'), isNull);
    expect(E2eeKeyMaterial.parseRecoveryKey('ABCD'), isNull);
  });
}
