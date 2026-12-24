import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/aead.dart';
import 'package:kasir_app/core/crypto/auth_meta.dart';
import 'package:kasir_app/core/crypto/kdf.dart';

import '_helpers.dart';

/// Iterasi kecil khusus tes perilaku pembungkusan kunci.
///
/// Kontrak produksi 600.000 iterasi diuji terpisah di `kdf_test.dart`.
/// Dengan nilai ini tes tidak melewati batas waktu 30 detik saat seluruh suite
/// berjalan paralel dan CPU sedang sibuk.
const int _testIterations = 1000;

AuthMeta _sampleMeta({int saltByte = 0x11}) {
  return AuthMeta(
    kdfParams: KdfParams(
      algo: kPbkdf2HmacSha256,
      iterations: kPbkdf2DefaultIterations,
      salt: filled(kKdfSaltLengthBytes, saltByte),
    ),
    keySlots: <String, KeySlot>{
      kSlotAdmin: KeySlot(
        slot: kSlotAdmin,
        nonce: filled(kAeadNonceLengthBytes, 0x21),
        ciphertext: filled(kDerivedKeyLengthBytes, 0x22),
        tag: filled(kAeadTagLengthBytes, 0x23),
      ),
      kSlotRecovery: KeySlot(
        slot: kSlotRecovery,
        nonce: filled(kAeadNonceLengthBytes, 0x31),
        ciphertext: filled(kDerivedKeyLengthBytes, 0x32),
        tag: filled(kAeadTagLengthBytes, 0x33),
      ),
    },
  );
}

void main() {
  const service = AuthMetaService();
  final dek = filled(kDerivedKeyLengthBytes, 0x44);

  group('auth_meta.json', () {
    test('membungkus DEK yang sama di slot admin dan recovery', () async {
      final meta = await service.create(
        adminPassword: 'admin-password',
        recoveryKey: 'RECOVERY-KEY-DEMO-1234567890',
        dek: dek,
        iterations: _testIterations,
      );
      expect(meta.hasAdmin, isTrue);
      expect(meta.hasRecovery, isTrue);

      final adminDek = await service.unwrapDek(
        meta: meta,
        slot: kSlotAdmin,
        secret: 'admin-password',
      );
      final recoveryDek = await service.unwrapDek(
        meta: meta,
        slot: kSlotRecovery,
        secret: 'RECOVERY-KEY-DEMO-1234567890',
      );
      expect(toHex(adminDek), toHex(dek));
      expect(toHex(recoveryDek), toHex(dek));
    });

    test('ganti password hanya membungkus ulang DEK yang sama', () async {
      final meta = await service.create(
        adminPassword: 'old-password',
        recoveryKey: 'RECOVERY-KEY-DEMO-1234567890',
        dek: dek,
        iterations: _testIterations,
      );
      final changed = await service.changePassword(
        meta: meta,
        oldPassword: 'old-password',
        newPassword: 'new-password',
      );
      final unwrapped = await service.unwrapDek(
        meta: changed,
        slot: kSlotAdmin,
        secret: 'new-password',
      );
      expect(toHex(unwrapped), toHex(dek));
    });

    test(
      'slot recovery tetap berlaku setelah password admin diganti',
      () async {
        final meta = await service.create(
          adminPassword: 'old-password',
          recoveryKey: 'RECOVERY-KEY-DEMO-1234567890',
          dek: dek,
          iterations: _testIterations,
        );
        final changed = await service.changePassword(
          meta: meta,
          oldPassword: 'old-password',
          newPassword: 'new-password',
        );
        final unwrapped = await service.unwrapDek(
          meta: changed,
          slot: kSlotRecovery,
          secret: 'RECOVERY-KEY-DEMO-1234567890',
        );
        expect(toHex(unwrapped), toHex(dek));
      },
    );

    test('password lama gagal setelah password diganti', () async {
      final meta = await service.create(
        adminPassword: 'old-password',
        recoveryKey: 'RECOVERY-KEY-DEMO-1234567890',
        dek: dek,
        iterations: _testIterations,
      );
      final changed = await service.changePassword(
        meta: meta,
        oldPassword: 'old-password',
        newPassword: 'new-password',
      );
      await expectLater(
        service.unwrapDek(
          meta: changed,
          slot: kSlotAdmin,
          secret: 'old-password',
        ),
        throwsA(isA<AuthenticationFailedException>()),
      );
    });

    test('rotasi DEK menghasilkan DEK baru', () async {
      final meta = await service.create(
        adminPassword: 'admin-password',
        recoveryKey: 'RECOVERY-KEY-DEMO-1234567890',
        dek: dek,
        iterations: _testIterations,
      );
      final newDek = filled(kDerivedKeyLengthBytes, 0x55);
      final rotated = await service.rotateDek(
        meta: meta,
        adminPassword: 'admin-password',
        recoveryKey: 'RECOVERY-KEY-DEMO-1234567890',
        newDek: newDek,
      );
      final unwrapped = await service.unwrapDek(
        meta: rotated,
        slot: kSlotAdmin,
        secret: 'admin-password',
      );
      expect(toHex(unwrapped), toHex(newDek));
      expect(toHex(unwrapped), isNot(toHex(dek)));
    });

    test('password salah gagal tanpa membocorkan password atau DEK', () async {
      final meta = await service.create(
        adminPassword: 'admin-password',
        recoveryKey: 'RECOVERY-KEY-DEMO-1234567890',
        dek: dek,
        iterations: _testIterations,
      );
      await expectLater(
        service.unwrapDek(
          meta: meta,
          slot: kSlotAdmin,
          secret: 'wrong-password',
        ),
        throwsA(
          isA<AuthenticationFailedException>().having(
            (error) => error.toString(),
            'message',
            allOf(
              isNot(contains('wrong-password')),
              isNot(contains(toHex(dek))),
            ),
          ),
        ),
      );
    });

    test('serialisasi JSON bolak-balik mempertahankan seluruh field', () {
      final meta = _sampleMeta();
      final restored = AuthMeta.fromJsonString(meta.toJsonString());

      expect(restored.schemaVersion, kAuthMetaSchemaVersion);
      expect(restored.kdfAlgo, kPbkdf2HmacSha256);
      expect(restored.kdfIterations, kPbkdf2DefaultIterations);
      expect(toHex(restored.kdfSalt), toHex(meta.kdfSalt));
      expect(restored.hasAdmin, isTrue);
      expect(restored.hasRecovery, isTrue);
      expect(
        toHex(restored.slot(kSlotAdmin).nonce),
        toHex(meta.slot(kSlotAdmin).nonce),
      );
      expect(
        toHex(restored.slot(kSlotRecovery).tag),
        toHex(meta.slot(kSlotRecovery).tag),
      );
    });

    test('JSON tidak memuat password_hash atau password', () {
      final json = _sampleMeta().toJsonString();
      expect(json, isNot(contains('password_hash')));
      expect(json, isNot(contains('password')));
    });

    test('menolak slot admin atau recovery yang hilang', () {
      expect(
        () => AuthMeta(
          kdfParams: KdfParams(
            algo: kPbkdf2HmacSha256,
            iterations: kPbkdf2DefaultIterations,
            salt: filled(kKdfSaltLengthBytes, 0),
          ),
          keySlots: <String, KeySlot>{
            kSlotAdmin: KeySlot(
              slot: kSlotAdmin,
              nonce: filled(kAeadNonceLengthBytes, 0),
              ciphertext: filled(kDerivedKeyLengthBytes, 0),
              tag: filled(kAeadTagLengthBytes, 0),
            ),
          },
        ),
        throwsA(isA<AuthMetaException>()),
      );
    });

    test('menolak JSON yang bukan objek', () {
      expect(
        () => AuthMeta.fromJsonString('[]'),
        throwsA(isA<AuthMetaException>()),
      );
    });

    test('simpan atomik lalu muat kembali', () async {
      final dir = await Directory.systemTemp.createTemp('posarus_auth_meta_');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/auth_meta.json';
      final meta = _sampleMeta();

      await saveAuthMetaAtomically(path, meta);
      final loaded = await loadAuthMeta(path);

      expect(toHex(loaded.kdfSalt), toHex(meta.kdfSalt));
      expect(
        toHex(loaded.slot(kSlotAdmin).ciphertext),
        toHex(meta.slot(kSlotAdmin).ciphertext),
      );
      expect(File('$path.tmp').existsSync(), isFalse);
    });

    test('simpan atomik menimpa file lama', () async {
      final dir = await Directory.systemTemp.createTemp('posarus_auth_meta_');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/auth_meta.json';

      await saveAuthMetaAtomically(path, _sampleMeta(saltByte: 0x01));
      await saveAuthMetaAtomically(path, _sampleMeta(saltByte: 0x02));
      final loaded = await loadAuthMeta(path);

      expect(toHex(loaded.kdfSalt), toHex(filled(kKdfSaltLengthBytes, 0x02)));
    });

    test('evaluasi password lemah mengembalikan masalah', () {
      final result = evaluatePasswordStrength('abc');
      expect(result.score, lessThan(3));
      expect(result.issues, isNotEmpty);
      expect(result.isAcceptable, isFalse);
    });

    test('evaluasi password kuat dapat diterima', () {
      final result = evaluatePasswordStrength('CorrectHorse2!');
      expect(result.score, 4);
      expect(result.issues, isEmpty);
      expect(result.isAcceptable, isTrue);
    });
  });
}
