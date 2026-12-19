import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/utils/invoice_gen.dart';

void main() {
  group('invoiceDateYYMMDD', () {
    test('memakai zona toko, bukan UTC', () {
      final utc = DateTime.utc(2026, 12, 19, 18, 0);
      expect(invoiceDateYYMMDD(utc, StoreOffset.wib), '261220');
      expect(invoiceDateYYMMDD(utc, StoreOffset.utc), '261219');
      expect(invoiceDateYYMMDD(utc, StoreOffset.wita), '261220');
    });

    test('pergantian hari tepat pada batas offset', () {
      expect(
        invoiceDateYYMMDD(DateTime.utc(2026, 12, 19, 16, 59), StoreOffset.wib),
        '261219',
      );
      expect(
        invoiceDateYYMMDD(DateTime.utc(2026, 12, 19, 17, 0), StoreOffset.wib),
        '261220',
      );
      expect(
        invoiceDateYYMMDD(
          DateTime.utc(2026, 12, 20, 2, 0),
          const StoreOffset(-300),
        ),
        '261219',
      );
    });
  });

  group('formatInvoiceNumber', () {
    test('format baku 4 karakter-yymmdd-urutan', () {
      expect(
        formatInvoiceNumber(
          deviceCode: 'AB12',
          utc: DateTime.utc(2026, 12, 19, 3, 4, 5),
          storeOffset: StoreOffset.wib,
          sequence: 1,
        ),
        'AB12-261219-0001',
      );
      expect(
        formatInvoiceNumber(
          deviceCode: 'z9y8',
          utc: DateTime.utc(2026, 12, 19, 18, 0),
          storeOffset: StoreOffset.wib,
          sequence: 42,
        ),
        'z9y8-261220-0042',
      );
    });

    test('menolak kode perangkat dan urutan tidak valid', () {
      expect(
        () => formatInvoiceNumber(
          deviceCode: 'AB1',
          utc: DateTime.utc(2026),
          storeOffset: StoreOffset.wib,
          sequence: 1,
        ),
        throwsArgumentError,
      );
      expect(
        () => formatInvoiceNumber(
          deviceCode: 'AB-1',
          utc: DateTime.utc(2026),
          storeOffset: StoreOffset.wib,
          sequence: 1,
        ),
        throwsArgumentError,
      );
      expect(
        () => formatInvoiceNumber(
          deviceCode: 'AB12',
          utc: DateTime.utc(2026),
          storeOffset: StoreOffset.wib,
          sequence: 0,
        ),
        throwsArgumentError,
      );
    });
  });

  group('StoreOffset.parse', () {
    test('nama Indonesia dan offset numerik', () {
      expect(StoreOffset.parse('Asia/Jakarta').minutes, 420);
      expect(StoreOffset.parse('Asia/Makassar').minutes, 480);
      expect(StoreOffset.parse('Asia/Jayapura').minutes, 540);
      expect(StoreOffset.parse('WIB').minutes, 420);
      expect(StoreOffset.parse('+07:00').minutes, 420);
      expect(StoreOffset.parse('-0330').minutes, -210);
      expect(StoreOffset.parse('UTC+8').minutes, 480);
      expect(StoreOffset.parse('GMT-3').minutes, -180);
      expect(StoreOffset.parse('utc').minutes, 0);
    });

    test('menolak nilai kosong/tidak dikenal', () {
      expect(() => StoreOffset.parse(''), throwsArgumentError);
      expect(() => StoreOffset.parse('Mars/Olympus'), throwsArgumentError);
      expect(() => StoreOffset.parse('+07:99'), throwsArgumentError);
    });
  });
}
