import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/receipt_template.dart';
import 'package:kasir_app/features/pos/receipt_image.dart';

int _pngHeight(Uint8List bytes) => ByteData.sublistView(bytes).getUint32(20);

ReceiptImageData _data({
  int lineCount = 2,
  String footer = 'Barang yang sudah dibeli tidak dapat ditukar.',
  List<ReceiptFooterField> footerFields = kReceiptDefaultFooterFields,
}) => ReceiptImageData(
  storeName: 'Warung Ari',
  invoiceNumber: 'AB12-261222-0001',
  cashierName: 'Siti',
  printedAtLabel: '23 Des 2026 11:32',
  footer: footer,
  footerFields: footerFields,
  lines: [
    for (var i = 0; i < lineCount; i++)
      ReceiptImageLine(
        productName: 'Produk ${i + 1}',
        unitName: 'pcs',
        qty: 2,
        unitPrice: 5000,
        lineTotal: 10000,
      ),
  ],
  totalAmount: lineCount * 10000,
  paidAmount: lineCount * 10000 + 5000,
  changeAmount: 5000,
);

void main() {
  test('nama berkas memuat invoice dan waktu yang aman', () {
    final name = receiptPngFileName(
      'KSR1/261223 0001',
      now: DateTime.utc(2026, 12, 23, 4, 5, 6),
    );

    expect(name, 'struk-KSR1-261223-0001-20261223040506.png');
    expect(
      receiptPngFileName('  ', now: DateTime.utc(2026)),
      startsWith('struk-posarus-'),
    );
  });

  testWidgets('render PNG dengan lebar tetap dan tinggi mengikuti item', (
    WidgetTester tester,
  ) async {
    final short = await tester.runAsync(
      () => renderReceiptPng(_data(lineCount: 1)),
    );
    final long = await tester.runAsync(
      () => renderReceiptPng(_data(lineCount: 20)),
    );

    expect(short, isNotNull);
    expect(long, isNotNull);

    const pngSignature = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
    expect(short!.sublist(0, 8), pngSignature);
    expect(long!.sublist(0, 8), pngSignature);

    final shortHeader = ByteData.sublistView(short);
    final longHeader = ByteData.sublistView(long);
    expect(shortHeader.getUint32(16), 1200);
    expect(longHeader.getUint32(16), 1200);
    expect(longHeader.getUint32(20), greaterThan(shortHeader.getUint32(20)));
  });

  testWidgets('catatan kaki kosong tidak menambah baris apa pun', (
    WidgetTester tester,
  ) async {
    final blankNote = await tester.runAsync(
      () => renderReceiptPng(
        _data(lineCount: 1, footer: ''),
      ),
    );
    final noFooterFields = await tester.runAsync(
      () => renderReceiptPng(
        _data(
          lineCount: 1,
          footer: 'Barang yang sudah dibeli tidak dapat ditukar.',
          footerFields: const [],
        ),
      ),
    );
    final withFooter = await tester.runAsync(() => renderReceiptPng(_data()));

    expect(blankNote, isNotNull);
    expect(noFooterFields, isNotNull);
    expect(withFooter, isNotNull);
    expect(_pngHeight(noFooterFields!), _pngHeight(blankNote!));
    expect(_pngHeight(withFooter!), greaterThan(_pngHeight(blankNote)));
  });

  testWidgets('template tampilan lanjutan tetap menghasilkan PNG', (
    WidgetTester tester,
  ) async {
    final advanced = await tester.runAsync(
      () => renderReceiptPng(
        ReceiptImageData(
          storeName: 'Warung Ari',
          invoiceNumber: 'AB12-261222-0002',
          cashierName: 'Siti',
          printedAtLabel: '23 Des 2026 11:32',
          footer: 'Terima kasih',
          lines: const [
            ReceiptImageLine(
              productName: 'Produk 1',
              unitName: 'pcs',
              qty: 2,
              unitPrice: 5000,
              lineTotal: 10000,
            ),
          ],
          totalAmount: 10000,
          paidAmount: 20000,
          changeAmount: 10000,
          blockOrder: const [
            ReceiptBlock.items,
            ReceiptBlock.header,
            ReceiptBlock.meta,
            ReceiptBlock.totals,
            ReceiptBlock.footer,
          ],
          fontFamily: ReceiptFontFamily.mono,
          fontSize: 22,
          bold: true,
          italic: true,
          alignment: ReceiptAlignment.center,
          dividerStyle: ReceiptDividerStyle.double_,
          sectionSpacing: 20,
        ),
      ),
    );

    expect(advanced, isNotNull);
    expect(_pngHeight(advanced!), greaterThan(0));
    expect(ByteData.sublistView(advanced).getUint32(16), 1200);
  });
}
