/// Aksi **Bagikan struk**: render PNG lalu buka lembar berbagi sistem.
///
/// Dipakai dialog struk `O&A` (`receipt_dialog.dart`) dan `C&W`
/// (`cw_receipt_dialog.dart`) agar alur berbagi hanya ada di satu tempat.
library;

import 'dart:typed_data';

import 'receipt_image.dart';
import 'receipt_image_share.dart';

/// Merender [data] menjadi PNG lalu membagikannya lewat lembar berbagi.
///
/// Kegagalan render/bagi dikembalikan sebagai pesan ramah (bukan exception)
/// supaya dialog struk cukup menampilkan teks umpan balik.
Future<ReceiptImageShareResult> shareReceiptData({
  required ReceiptImageData data,
  required String caption,
  ReceiptImageRenderer renderImage = renderReceiptPng,
  ReceiptImageSharer shareImage = shareReceiptImage,
  String? fileName,
}) async {
  final Uint8List png;
  try {
    png = await renderImage(data);
  } on Exception {
    return const ReceiptImageShareResult(
      shared: false,
      message: 'Gambar struk gagal dibuat. Coba lagi.',
    );
  }
  try {
    return await shareImage(
      pngBytes: png,
      fileName: fileName ?? receiptPngFileName(data.invoiceNumber),
      caption: caption,
    );
  } on Exception {
    return const ReceiptImageShareResult(
      shared: false,
      message: 'Gambar struk gagal dibagikan.',
    );
  }
}
