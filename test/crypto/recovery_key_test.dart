import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/recovery_key.dart';

void main() {
  group('recovery key', () {
    test('generator menghasilkan 25 karakter setelah normalisasi', () {
      final key = generateRecoveryKey();
      expect(normalizeRecoveryKey(key).length, kRecoveryKeyLength);
      expect(
        formatRecoveryKey(key),
        matches(RegExp(r'^[A-Z2-9]{5}(-[A-Z2-9]{5}){4}$')),
      );
    });

    test('generator tidak memakai karakter ambigu', () {
      final key = generateRecoveryKey();
      expect(containsAmbiguousRecoveryKeyCharacters(key), isFalse);
      expect(key, isNot(contains('0')));
      expect(key, isNot(contains('O')));
      expect(key, isNot(contains('1')));
      expect(key, isNot(contains('I')));
    });

    test('dua recovery key yang dibuat selalu berbeda', () {
      expect(generateRecoveryKey(), isNot(generateRecoveryKey()));
    });

    test('normalisasi menerima huruf kecil, spasi, dan tanda hubung', () {
      final normalized = normalizeRecoveryKey(
        ' abcde fghjk-lmnpq rstuv wxyzt ',
      );
      expect(normalized, 'ABCDEFGHJKLMNPQRSTUVWXYZT');
    });

    test('format mengelompokkan lima karakter per grup', () {
      expect(
        formatRecoveryKey('abcdefghjklmnpqrstuvwxyzt'),
        'ABCDE-FGHJK-LMNPQ-RSTUV-WXYZT',
      );
    });

    test('menolak panjang yang salah', () {
      expect(
        () => normalizeRecoveryKey('ABCDE'),
        throwsA(isA<RecoveryKeyFormatException>()),
      );
    });

    test('menolak karakter ambigu', () {
      expect(
        () => normalizeRecoveryKey('ABCDEFGHJKLMNPQRSTUVWXYO2'),
        throwsA(isA<RecoveryKeyFormatException>()),
      );
    });

    test('isRecoveryKeyFormatValid membedakan format valid dan invalid', () {
      expect(isRecoveryKeyFormatValid('ABCDE-FGHJK-LMNPQ-RSTUV-WXYZT'), isTrue);
      expect(isRecoveryKeyFormatValid('ABCDE-FGHJK'), isFalse);
      expect(isRecoveryKeyFormatValid('ABCDEFGHJKLMNPQRSTUVWXYO2'), isFalse);
    });

    test('containsAmbiguousRecoveryKeyCharacters mendeteksi 0/O/1/I', () {
      expect(containsAmbiguousRecoveryKeyCharacters('ABC0'), isTrue);
      expect(containsAmbiguousRecoveryKeyCharacters('abco'), isTrue);
      expect(containsAmbiguousRecoveryKeyCharacters('ABC1'), isTrue);
      expect(containsAmbiguousRecoveryKeyCharacters('abci'), isTrue);
      expect(containsAmbiguousRecoveryKeyCharacters('ABCDE'), isFalse);
    });

    test('checksum payload sesuai vektor SHA-256', () {
      expect(computeRecoveryKeyChecksum('ABCDEFGHJKLMNPQRSTUVWXYZ'), 'T');
    });

    test('salah ketik satu karakter terdeteksi checksum', () {
      expect(isRecoveryKeyValid('ABCDEFGHJKLMNPQRSTUVWXYZT'), isTrue);
      expect(isRecoveryKeyValid('ABCDEFGHJKLMNPQRSTUVWXYZU'), isFalse);
    });
  });
}
