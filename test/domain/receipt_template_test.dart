import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/receipt_template.dart';

void main() {
  group('warna aksen', () {
    test('nilai baku dipakai saat key belum ada atau tidak valid', () {
      expect(parseReceiptAccentColor(null), kReceiptDefaultAccentColor);
      expect(parseReceiptAccentColor('  '), kReceiptDefaultAccentColor);
      expect(parseReceiptAccentColor('#XYZ123'), kReceiptDefaultAccentColor);
      expect(parseReceiptAccentColor('#12345'), kReceiptDefaultAccentColor);
    });

    test('membaca #RRGGBB dan #AARRGGBB', () {
      expect(parseReceiptAccentColor('#2E7D32'), 0xFF2E7D32);
      expect(parseReceiptAccentColor('2e7d32'), 0xFF2E7D32);
      expect(parseReceiptAccentColor('#802E7D32'), 0x802E7D32);
      const template = ReceiptTemplate(accentColor: 0xFF1565C0);
      expect(template.accentColorValue, '#1565C0');
    });
  });

  group('ReceiptTemplate.fromValues', () {
    test('tanpa nilai memakai baku lengkap', () {
      const fallback = ReceiptTemplate();
      final parsed = ReceiptTemplate.fromValues();
      expect(parsed.accentColor, fallback.accentColor);
      expect(parsed.title, kReceiptDefaultTitle);
      expect(parsed.headerFields, kReceiptDefaultHeaderFields);
      expect(parsed.metaOrder, ReceiptMetaOrder.invoiceFirst);
      expect(parsed.footerFields, kReceiptDefaultFooterFields);
    });

    test('membaca urutan baris dan membuang nilai tak dikenal/duplikat', () {
      final parsed = ReceiptTemplate.fromValues(
        accentColor: '#C62828',
        title: '  NOTA  ',
        headerFields:
            'transaction_date,unknown,store_phone,store_phone,store_name',
        metaOrder: 'cashier_first',
        footerFields: 'store_link,note,bogus',
      );

      expect(parsed.accentColor, 0xFFC62828);
      expect(parsed.title, 'NOTA');
      expect(parsed.headerFields, [
        ReceiptHeaderField.transactionDate,
        ReceiptHeaderField.storePhone,
        ReceiptHeaderField.storeName,
      ]);
      expect(parsed.metaOrder, ReceiptMetaOrder.cashierFirst);
      expect(parsed.footerFields, [
        ReceiptFooterField.storeLink,
        ReceiptFooterField.note,
      ]);
      expect(parsed.headerFieldsValue, 'transaction_date,store_phone,store_name');
      expect(parsed.footerFieldsValue, 'store_link,note');
    });

    test('string kosong berarti pemilik memilih tanpa baris', () {
      final parsed = ReceiptTemplate.fromValues(
        headerFields: '',
        footerFields: '',
      );
      expect(parsed.headerFields, isEmpty);
      expect(parsed.footerFields, isEmpty);
    });

    test('judul kosong kembali ke judul baku', () {
      final parsed = ReceiptTemplate.fromValues(title: '   ');
      expect(parsed.title, kReceiptDefaultTitle);
      expect(parsed.effectiveTitle, kReceiptDefaultTitle);
    });
  });

  test('tampilan lanjutan: baku tidak aktif, nilai sah dibaca, nilai liar '
      'dijepit', () {
    expect(const ReceiptTemplate().isAdvancedCustomized, isFalse);

    final parsed = ReceiptTemplate.fromValues(
      logoBase64: '  QUJD  ',
      blockOrder: 'items,header,meta,totals,footer,totals',
      fontFamily: 'mono',
      fontSize: '99',
      bold: '1',
      italic: '1',
      alignment: 'center',
      dividerStyle: 'dashed',
      sectionSpacing: '999',
    );
    expect(parsed.logoBase64, 'QUJD');
    expect(parsed.isAdvancedCustomized, isTrue);
    expect(parsed.blockOrder, [
      ReceiptBlock.items,
      ReceiptBlock.header,
      ReceiptBlock.meta,
      ReceiptBlock.totals,
      ReceiptBlock.footer,
    ]);
    expect(parsed.fontFamily, ReceiptFontFamily.mono);
    expect(parsed.fontSize, kReceiptMaxFontSize);
    expect(parsed.bold, isTrue);
    expect(parsed.italic, isTrue);
    expect(parsed.alignment, ReceiptAlignment.center);
    expect(parsed.dividerStyle, ReceiptDividerStyle.dashed);
    expect(parsed.sectionSpacing, kReceiptMaxSectionSpacing);

    final fallback = ReceiptTemplate.fromValues(
      blockOrder: '',
      fontFamily: 'tinggi',
      fontSize: 'abc',
      alignment: 'bawah',
      dividerStyle: 'zigzag',
      sectionSpacing: 'x',
    );
    expect(fallback.isAdvancedCustomized, isFalse);
    expect(fallback.blockOrder, kReceiptDefaultBlockOrder);
    expect(fallback.fontFamily, ReceiptFontFamily.sans);
    expect(fallback.fontSize, 15);
    expect(fallback.alignment, ReceiptAlignment.left);
    expect(fallback.dividerStyle, ReceiptDividerStyle.line);
    expect(fallback.sectionSpacing, 12);
  });

  test('urutan meta hanya dua pilihan dan nilai lama jatuh ke baku', () {
    expect(ReceiptMetaOrder.fromValue(null), ReceiptMetaOrder.invoiceFirst);
    expect(ReceiptMetaOrder.fromValue('lain'), ReceiptMetaOrder.invoiceFirst);
    expect(
      ReceiptMetaOrder.fromValue('cashier_first'),
      ReceiptMetaOrder.cashierFirst,
    );
  });

  test('StoreReceiptIdentity.copyWith mengganti sebagian nilai saja', () {
    const identity = StoreReceiptIdentity(
      address: 'Jl. Mawar 1',
      phone: '6281234567890',
      email: 'toko@contoh.com',
      link: 'https://contoh.com',
      footer: 'Terima kasih',
    );
    final updated = identity.copyWith(email: 'baru@contoh.com');
    expect(updated.email, 'baru@contoh.com');
    expect(updated.address, 'Jl. Mawar 1');
    expect(updated.phone, '6281234567890');
    expect(updated.link, 'https://contoh.com');
    expect(updated.footer, 'Terima kasih');
    expect(identity.hasContact, isTrue);
  });
}
