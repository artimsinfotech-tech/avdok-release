import 'package:avdok/services/e2ee/e2ee_crypto.dart';
import 'package:avdok/services/e2ee/e2ee_key_material.dart';
import 'package:avdok/services/e2ee/e2ee_login_kdf.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('login secrets: stable, per-email, case-insensitive email', () async {
    final a = await E2eeLoginKdf.derive('User@Example.com ', '12345678');
    final b = await E2eeLoginKdf.derive('user@example.com', '12345678');
    final c = await E2eeLoginKdf.derive('other@example.com', '12345678');
    final d = await E2eeLoginKdf.derive('user@example.com', '12345679');
    expect(a.loginSecret, b.loginSecret);
    expect(a.encKey, b.encKey);
    expect(a.loginSecret, startsWith('av1.'));
    expect(a.loginSecret.length, 68); // under bcrypt's 72 bytes
    expect(a.encKey.length, 32);
    expect(c.loginSecret, isNot(a.loginSecret));
    expect(d.loginSecret, isNot(a.loginSecret));
    // The auth secret and the encryption key are unrelated.
    expect(a.loginSecret.contains(E2eeCrypto.b64(a.encKey)), isFalse);
  });

  test('private key wrapped by the password key; another key fails', () async {
    final pair = await E2eeCrypto.newKeyPair();
    final s = await E2eeLoginKdf.derive('a@b.co', 'river stone 42');
    final wrong = await E2eeLoginKdf.derive('a@b.co', 'river stone 43');
    final w = await E2eeKeyMaterial.wrapPrivateKeyWithKey(
      userId: 'u1',
      privateKey: pair.privateKey,
      encKey: s.encKey,
    );
    expect(
      await E2eeKeyMaterial.unwrapPrivateKeyWithKey(
        userId: 'u1',
        wrapped: w,
        encKey: s.encKey,
      ),
      pair.privateKey,
    );
    await expectLater(
      E2eeKeyMaterial.unwrapPrivateKeyWithKey(
        userId: 'u1',
        wrapped: w,
        encKey: wrong.encKey,
      ),
      throwsA(isA<E2eeDecryptException>()),
    );
    await expectLater(
      E2eeKeyMaterial.unwrapPrivateKeyWithKey(
        userId: 'u2',
        wrapped: w,
        encKey: s.encKey,
      ),
      throwsA(isA<E2eeDecryptException>()),
    );
  });

  test('new password rules', () {
    expect(E2eeLoginKdf.newPasswordError('short', 'short'), isNotNull);
    expect(E2eeLoginKdf.newPasswordError('12345678', '12345678'), isNotNull);
    expect(E2eeLoginKdf.newPasswordError('abcdefgh', 'abcdefgi'), isNotNull);
    expect(E2eeLoginKdf.newPasswordError('abcdefgh', 'abcdefgh'), isNull);
  });
}
