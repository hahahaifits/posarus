/// Teks struk polos dan penyalinnya ke papan klip.
///
/// Teks ini dipakai tombol **Salin struk** sebagai cadangan saat gambar struk
/// tidak dapat dibagikan. Berbagi utama memakai PNG di `receipt_image.dart`.
library;

import 'package:flutter/services.dart';

import '../products/money_format.dart';
import 'pos_controller.dart';

/// Penyalin teks ke papan klip; dapat diganti pada tes.
typedef TextCopier = Future<void> Function(String text);

/// Menyalin [text] ke papan klip (cadangan tanpa aplikasi luar).
Future<void> copyTextToClipboard(String text) =>
    Clipboard.setData(ClipboardData(text: text));

/// Satu baris barang untuk teks struk.
///
/// Dipakai `O&A` maupun `C&W` supaya teks hasil **Salin Struk** sama persis
/// tanpa perlu membawa model transaksi lintas aplikasi.
final class ReceiptTextItem {
  const ReceiptTextItem({
    required this.productName,
    required this.unitName,
    required this.qty,
    required this.unitPrice,
    required this.lineTotal,
  });

  final String productName;
  final String unitName;
  final int qty;
  final int unitPrice;
  final int lineTotal;
}

/// Teks struk untuk disalin ke chat/aplikasi pesan.
///
/// Hanya memuat data yang tampil di struk pelanggan: nama toko, nomor invoice,
/// item, total, dibayar, dan kembalian. Peringatan stok minus (internal),
/// `value_applied`/`cost_known`, serta ID staf tidak pernah disertakan.
String buildReceiptText({
  required String storeName,
  required PosReceipt receipt,
}) {
  return buildReceiptTextFromItems(
    storeName: storeName,
    invoiceNumber: receipt.invoiceNumber,
    items: [
      for (final line in receipt.lines)
        ReceiptTextItem(
          productName: line.productName,
          unitName: line.unitName,
          qty: line.qty,
          unitPrice: line.unitPrice,
          lineTotal: line.lineTotal,
        ),
    ],
    totalAmount: receipt.totalAmount,
    paidAmount: receipt.paidAmount,
    changeAmount: receipt.changeAmount,
  );
}

/// Teks struk dari baris barang netral (dipakai `O&A` dan `C&W`).
String buildReceiptTextFromItems({
  required String storeName,
  required String invoiceNumber,
  required List<ReceiptTextItem> items,
  required int totalAmount,
  required int paidAmount,
  required int changeAmount,
}) {
  final name = storeName.trim();
  final lines = <String>[
    if (name.isNotEmpty) '*$name*',
    'Struk $invoiceNumber',
    '',
    for (final line in items) ...[
      '${line.productName} (${line.unitName})',
      '${line.qty} x ${formatRupiah(line.unitPrice)} = '
          '${formatRupiah(line.lineTotal)}',
    ],
    '',
    'Total: ${formatRupiah(totalAmount)}',
    'Dibayar: ${formatRupiah(paidAmount)}',
    'Kembalian: ${formatRupiah(changeAmount)}',
    '',
    'Terima kasih sudah berbelanja.',
  ];
  return lines.join('\n');
}
