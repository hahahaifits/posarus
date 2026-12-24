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

/// Teks struk untuk disalin ke chat/aplikasi pesan.
///
/// Hanya memuat data yang tampil di struk pelanggan: nama toko, nomor invoice,
/// item, total, dibayar, dan kembalian. Peringatan stok minus (internal),
/// `value_applied`/`cost_known`, serta ID staf tidak pernah disertakan.
String buildReceiptText({
  required String storeName,
  required PosReceipt receipt,
}) {
  final name = storeName.trim();
  final lines = <String>[
    if (name.isNotEmpty) '*$name*',
    'Struk ${receipt.invoiceNumber}',
    '',
    for (final line in receipt.lines) ...[
      '${line.productName} (${line.unitName})',
      '${line.qty} x ${formatRupiah(line.unitPrice)} = '
          '${formatRupiah(line.lineTotal)}',
    ],
    '',
    'Total: ${formatRupiah(receipt.totalAmount)}',
    'Dibayar: ${formatRupiah(receipt.paidAmount)}',
    'Kembalian: ${formatRupiah(receipt.changeAmount)}',
    '',
    'Terima kasih sudah berbelanja.',
  ];
  return lines.join('\n');
}
