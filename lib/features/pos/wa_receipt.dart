/// Teks struk WhatsApp dan pembuka tautan `wa.me`.
///
/// Semua fungsi di sini murni kecuali [openExternalUrl]/[copyTextToClipboard],
/// sehingga teks struk dan URI bisa diuji tanpa membuka aplikasi luar.
library;

import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../products/money_format.dart';
import 'pos_controller.dart';

/// Pembuka tautan eksternal; dapat diganti pada tes.
typedef ExternalUrlOpener = Future<bool> Function(Uri uri);

/// Penyalin teks ke papan klip; dapat diganti pada tes.
typedef TextCopier = Future<void> Function(String text);

/// Membuka [uri] di aplikasi luar memakai `url_launcher`.
///
/// `canLaunchUrl` sengaja tidak dipakai: di Android 11+ hasilnya butuh
/// `<queries>` di manifest, sedangkan `launchUrl` tetap boleh dicoba dan
/// kegagalannya ditangani pemanggil (fallback "Salin struk").
Future<bool> openExternalUrl(Uri uri) async {
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// Menyalin [text] ke papan klip (fallback tanpa aplikasi luar).
Future<void> copyTextToClipboard(String text) =>
    Clipboard.setData(ClipboardData(text: text));

/// Teks struk untuk dikirim lewat WhatsApp.
///
/// Hanya memuat data yang tampil di struk pelanggan: nama toko, nomor invoice,
/// item, total, dibayar, dan kembalian. Peringatan stok minus (internal),
/// `value_applied`/`cost_known`, serta ID staf tidak pernah disertakan.
String buildWhatsAppReceipt({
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

/// URI `https://wa.me/<nomor>?text=<teks>` untuk [phone] baku `628...`.
Uri buildWhatsAppUri({required String phone, required String text}) =>
    Uri.https('wa.me', '/$phone', {'text': text});

/// Batas aman panjang tautan `wa.me` (WhatsApp menolak tautan ~2.000+ karakter).
///
/// Nilai dijaga di bawah 2.000 karakter agar teks struk yang sudah di-encode
/// tetap muat. Bila terlampaui, dialog mengarahkan kasir memakai tombol
/// **Salin struk** alih-alih membuka tautan yang pasti gagal.
const int kMaxWhatsAppUrlLength = 1900;

/// True bila [uri] masih muat dikirim sebagai tautan `wa.me`.
bool isWhatsAppLinkWithinLimit(Uri uri) =>
    uri.toString().length <= kMaxWhatsAppUrlLength;
