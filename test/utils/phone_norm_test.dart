import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/utils/phone_norm.dart';

void main() {
  group('normalizePhoneNumber', () {
    test('menerima format umum nomor seluler Indonesia', () {
      expect(normalizePhoneNumber('081234567890'), '6281234567890');
      expect(normalizePhoneNumber('81234567890'), '6281234567890');
      expect(normalizePhoneNumber('+62 812-3456-7890'), '6281234567890');
      expect(normalizePhoneNumber('(0812) 3456.7890'), '6281234567890');
      expect(normalizePhoneNumber('6281234567890'), '6281234567890');
    });

    test('menolak kosong, nomor rumah, dan panjang tidak wajar', () {
      expect(normalizePhoneNumber(null), isNull);
      expect(normalizePhoneNumber(''), isNull);
      expect(normalizePhoneNumber('   '), isNull);
      expect(normalizePhoneNumber('021-555-0000'), isNull);
      expect(normalizePhoneNumber('0812'), isNull);
      expect(normalizePhoneNumber('0812345678901234567'), isNull);
      expect(normalizePhoneNumber('telepon toko'), isNull);
    });
  });
}
