import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/hkdf.dart';

import '_helpers.dart';

void main() {
  group('HKDF-SHA256 RFC 5869', () {
    test('Test Case 1: extract menghasilkan PRK sesuai RFC', () async {
      final prk = await hkdfExtract(
        ikm: hex('0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b'),
        salt: hex('000102030405060708090a0b0c'),
      );
      expect(
        toHex(prk),
        '077709362c2e32df0ddc3f0dc47bba6390b6c73bb50f9c3122ec844ad7c2b3e5',
      );
    });

    test('Test Case 1: expand menghasilkan OKM sesuai RFC', () async {
      final okm = await hkdfExpand(
        prk: hex(
          '077709362c2e32df0ddc3f0dc47bba6390b6c73bb50f9c3122ec844ad7c2b3e5',
        ),
        info: hex('f0f1f2f3f4f5f6f7f8f9'),
        outputLength: 42,
      );
      expect(
        toHex(okm),
        '3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf'
        '34007208d5b887185865',
      );
    });

    test('Test Case 1: hkdfSha256 menghasilkan OKM sesuai RFC', () async {
      final okm = await hkdfSha256(
        ikm: hex('0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b'),
        salt: hex('000102030405060708090a0b0c'),
        info: hex('f0f1f2f3f4f5f6f7f8f9'),
        outputLength: 42,
      );
      expect(
        toHex(okm),
        '3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf'
        '34007208d5b887185865',
      );
    });

    test('Test Case 3: salt dan info kosong sesuai RFC', () async {
      final okm = await hkdfSha256(
        ikm: hex('0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b'),
        outputLength: 42,
      );
      expect(
        toHex(okm),
        '8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d'
        '9d201395faa4b61a96c8',
      );
    });

    test('KEK dan Auth Key berbeda untuk master key yang sama', () async {
      final keys = await deriveKekAndAuthKey(
        masterKey: hex('00112233445566778899aabbccddeeff'),
        salt: hex('000102030405060708090a0b0c0d0e0f'),
      );
      expect(keys.kek.length, kHkdfKeyLengthBytes);
      expect(keys.authKey.length, kHkdfKeyLengthBytes);
      expect(toHex(keys.kek), isNot(toHex(keys.authKey)));
    });

    test('penurunan deterministik untuk input yang sama', () async {
      final first = await deriveKekAndAuthKey(
        masterKey: hex('00112233445566778899aabbccddeeff'),
        salt: hex('000102030405060708090a0b0c0d0e0f'),
      );
      final second = await deriveKekAndAuthKey(
        masterKey: hex('00112233445566778899aabbccddeeff'),
        salt: hex('000102030405060708090a0b0c0d0e0f'),
      );
      expect(toHex(first.kek), toHex(second.kek));
      expect(toHex(first.authKey), toHex(second.authKey));
    });

    test('label KEK dan Auth Key tidak sama', () {
      expect(kKekInfoLabel, isNot(kAuthInfoLabel));
      expect(toHex(kekInfoBytes), isNot(toHex(authInfoBytes)));
    });

    test('menolak IKM kosong', () async {
      await expectLater(hkdfSha256(ikm: const []), throwsArgumentError);
    });

    test('menolak panjang output tidak valid', () async {
      await expectLater(
        hkdfSha256(ikm: hex('00'), outputLength: 0),
        throwsArgumentError,
      );
      await expectLater(
        hkdfSha256(ikm: hex('00'), outputLength: 255 * 32 + 1),
        throwsArgumentError,
      );
    });

    test('menolak PRK terlalu pendek', () async {
      await expectLater(hkdfExpand(prk: hex('00')), throwsArgumentError);
    });
  });
}
