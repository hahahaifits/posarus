import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/kdf.dart';

import '_helpers.dart';

void main() {
  const defaultSalt = '0123456789abcdef';

  group('PBKDF2-HMAC-SHA256', () {
    test('iterasi 1 cocok dengan referensi Python hashlib', () async {
      final key = await deriveKeyFromPassword(
        password: 'password',
        salt: utf8.encode(defaultSalt),
        iterations: 1,
      );
      expect(
        toHex(key),
        'ef9d5f6add4a5d19f4a7fc92b48f2351ea95bb977642c0071ed4e4010a42cb6c',
      );
    });

    test('iterasi 1000 cocok dengan referensi Python hashlib', () async {
      final key = await deriveKeyFromPassword(
        password: 'password',
        salt: utf8.encode(defaultSalt),
        iterations: 1000,
      );
      expect(
        toHex(key),
        '8514638175a45bc45eb1f22f04ff7d27f4f8be480498c455ff4b494ce8d1e7d2',
      );
    });

    test('iterasi 4096 cocok dengan referensi Python hashlib', () async {
      final key = await deriveKeyFromPassword(
        password: 'password',
        salt: utf8.encode(defaultSalt),
        iterations: 4096,
      );
      expect(
        toHex(key),
        '615eeee652a9fe1cf9f427d6218526a937add018079854b2aa11875d759837ac',
      );
    });

    test('kontrak default 600000 iterasi', () async {
      expect(kPbkdf2DefaultIterations, 600000);
      final stopwatch = Stopwatch()..start();
      final key = await deriveKeyFromPassword(
        password: 'password',
        salt: utf8.encode(defaultSalt),
      );
      stopwatch.stop();
      // Hanya mengeluarkan durasi benchmark, tanpa material kriptografis.
      // ignore: avoid_print
      print(
        'PBKDF2-HMAC-SHA256 600000 iterasi: '
        '${stopwatch.elapsedMilliseconds} ms',
      );
      expect(
        toHex(key),
        '996d7c90f74a4a169cf7adef42b06848f7d1bac3e568d1cc94d4f79be1ee0263',
      );
    });

    test('salt berbeda menghasilkan kunci berbeda', () async {
      final first = await deriveKeyFromPassword(
        password: 'password',
        salt: utf8.encode(defaultSalt),
        iterations: 1,
      );
      final second = await deriveKeyFromPassword(
        password: 'password',
        salt: utf8.encode('fedcba9876543210'),
        iterations: 1,
      );
      expect(toHex(first), isNot(toHex(second)));
    });

    test('password berbeda menghasilkan kunci berbeda', () async {
      final first = await deriveKeyFromPassword(
        password: 'password',
        salt: utf8.encode(defaultSalt),
        iterations: 1,
      );
      final second = await deriveKeyFromPassword(
        password: 'password2',
        salt: utf8.encode(defaultSalt),
        iterations: 1,
      );
      expect(toHex(first), isNot(toHex(second)));
    });

    test('menolak password kosong', () async {
      await expectLater(
        deriveKeyFromPassword(password: '', salt: utf8.encode(defaultSalt)),
        throwsArgumentError,
      );
    });

    test('menolak salt kurang dari 16 byte', () async {
      await expectLater(
        deriveKeyFromPassword(password: 'password', salt: utf8.encode('short')),
        throwsArgumentError,
      );
    });

    test('menolak iterasi nol', () async {
      await expectLater(
        deriveKeyFromPassword(
          password: 'password',
          salt: utf8.encode(defaultSalt),
          iterations: 0,
        ),
        throwsArgumentError,
      );
    });

    test('menolak panjang output nol', () async {
      await expectLater(
        deriveKeyFromPassword(
          password: 'password',
          salt: utf8.encode(defaultSalt),
          outputLength: 0,
        ),
        throwsArgumentError,
      );
    });

    test('generateKdfSalt menghasilkan 16 byte acak berbeda', () {
      final first = generateKdfSalt();
      final second = generateKdfSalt();
      expect(first.length, kKdfSaltLengthBytes);
      expect(second.length, kKdfSaltLengthBytes);
      expect(toHex(first), isNot(toHex(second)));
    });

    test('varian background memakai kontrak yang sama', () async {
      final key = await deriveKeyFromPasswordInBackground(
        password: 'password',
        salt: utf8.encode(defaultSalt),
        iterations: 1,
      );
      expect(
        toHex(key),
        'ef9d5f6add4a5d19f4a7fc92b48f2351ea95bb977642c0071ed4e4010a42cb6c',
      );
    });
  });
}
