import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/features/pos/pos_controller.dart';
import 'package:kasir_app/features/pos/receipt_text.dart';

PosReceipt _receipt({bool stockShortage = false}) => PosReceipt(
  transactionId: '01900000-0000-7000-8000-000000000002',
  invoiceNumber: 'AB12-261222-0001',
  lines: const [
    PosReceiptLine(
      productName: 'Kopi Sachet',
      unitName: 'pcs',
      qty: 2,
      unitPrice: 5000,
      lineTotal: 10000,
    ),
    PosReceiptLine(
      productName: 'Teh Botol',
      unitName: 'botol',
      qty: 1,
      unitPrice: 4000,
      lineTotal: 4000,
    ),
  ],
  totalAmount: 14000,
  paidAmount: 20000,
  changeAmount: 6000,
  stockShortage: stockShortage,
);

void main() {
  group('buildReceiptText', () {
    test('memuat toko, invoice, item, dan total dalam rupiah', () {
      final text = buildReceiptText(
        storeName: ' Warung Ari ',
        receipt: _receipt(),
      );

      expect(text, startsWith('*Warung Ari*'));
      expect(text, contains('Struk AB12-261222-0001'));
      expect(text, contains('Kopi Sachet (pcs)'));
      expect(text, contains('2 x Rp 5.000 = Rp 10.000'));
      expect(text, contains('Teh Botol (botol)'));
      expect(text, contains('Total: Rp 14.000'));
      expect(text, contains('Dibayar: Rp 20.000'));
      expect(text, contains('Kembalian: Rp 6.000'));
    });

    test('tidak membocorkan peringatan stok, biaya, atau data internal', () {
      final text = buildReceiptText(
        storeName: 'Warung Ari',
        receipt: _receipt(stockShortage: true),
      );

      expect(text, isNot(contains('minus')));
      expect(text, isNot(contains('value_applied')));
      expect(text, isNot(contains('cost_known')));
      expect(text, isNot(contains('01900000-0000-7000-8000-000000000002')));
    });

    test('nama toko kosong tidak menyisakan judul bintang kosong', () {
      final text = buildReceiptText(storeName: '   ', receipt: _receipt());

      expect(text, startsWith('Struk AB12-261222-0001'));
      expect(text, isNot(contains('**')));
    });
  });
}
