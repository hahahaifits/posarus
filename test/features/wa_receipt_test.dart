import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/features/pos/pos_controller.dart';
import 'package:kasir_app/features/pos/receipt_dialog.dart';
import 'package:kasir_app/features/pos/wa_receipt.dart';
import 'package:material_ui/material_ui.dart';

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

/// Struk banyak item yang tautannya melewati batas aman `wa.me`.
PosReceipt _longReceipt() => PosReceipt(
  transactionId: '01900000-0000-7000-8000-000000000099',
  invoiceNumber: 'AB12-261222-0099',
  lines: [
    for (var i = 0; i < 120; i++)
      PosReceiptLine(
        productName: 'Produk Dengan Nama Cukup Panjang Nomor $i',
        unitName: 'pcs',
        qty: 1,
        unitPrice: 10000,
        lineTotal: 10000,
      ),
  ],
  totalAmount: 1200000,
  paidAmount: 1200000,
  changeAmount: 0,
  stockShortage: false,
);

void main() {
  group('buildWhatsAppReceipt', () {
    test('memuat toko, invoice, item, dan total dalam rupiah', () {
      final text = buildWhatsAppReceipt(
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
      final text = buildWhatsAppReceipt(
        storeName: 'Warung Ari',
        receipt: _receipt(stockShortage: true),
      );

      expect(text, isNot(contains('minus')));
      expect(text, isNot(contains('value_applied')));
      expect(text, isNot(contains('cost_known')));
      expect(text, isNot(contains('01900000-0000-7000-8000-000000000002')));
    });

    test('nama toko kosong tidak menyisakan judul bintang kosong', () {
      final text = buildWhatsAppReceipt(storeName: '   ', receipt: _receipt());

      expect(text, startsWith('Struk AB12-261222-0001'));
      expect(text, isNot(contains('**')));
    });
  });

  group('buildWhatsAppUri', () {
    test('membentuk tautan wa.me dengan teks ter-encode', () {
      const text = 'Total: Rp 14.000 & terima kasih';
      final uri = buildWhatsAppUri(phone: '6281234567890', text: text);

      expect(uri.scheme, 'https');
      expect(uri.host, 'wa.me');
      expect(uri.path, '/6281234567890');
      expect(uri.queryParameters['text'], text);
      expect(uri.toString(), isNot(contains(' ')));
    });

    test('menjaga batas panjang tautan agar tidak ditolak WhatsApp', () {
      final short = buildWhatsAppUri(
        phone: '6281234567890',
        text: 'Total: Rp 14.000',
      );
      final overLimit = buildWhatsAppUri(
        phone: '6281234567890',
        text: 'a' * 3000,
      );

      expect(short.toString().length, lessThan(kMaxWhatsAppUrlLength));
      expect(isWhatsAppLinkWithinLimit(short), isTrue);
      expect(overLimit.toString().length, greaterThan(kMaxWhatsAppUrlLength));
      expect(isWhatsAppLinkWithinLimit(overLimit), isFalse);
    });
  });

  testWidgets('struk terlalu panjang diarahkan memakai Salin struk', (
    WidgetTester tester,
  ) async {
    var launches = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReceiptDialog(
            storeName: 'Warung Ari',
            receipt: _longReceipt(),
            openUrl: (uri) async {
              launches++;
              return true;
            },
          ),
        ),
      ),
    );

    await tester.enterText(find.byKey(const Key('wa-phone')), '081234567890');
    await tester.tap(find.byKey(const Key('receipt-wa')));
    await tester.pumpAndSettle();

    expect(launches, 0);
    expect(
      find.textContaining('terlalu panjang untuk tautan WhatsApp'),
      findsOneWidget,
    );
  });
}
