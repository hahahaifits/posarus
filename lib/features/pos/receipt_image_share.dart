/// Berbagi gambar struk PNG lewat lembar berbagi sistem (WhatsApp, Telegram,
/// email, dan seterusnya) di Android maupun Windows.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Hasil satu percobaan berbagi gambar struk.
final class ReceiptImageShareResult {
  const ReceiptImageShareResult({
    required this.shared,
    required this.message,
    this.cancelled = false,
  });

  /// True bila lembar berbagi terbuka tanpa dibatalkan.
  final bool shared;

  /// True bila pengguna menutup lembar berbagi tanpa memilih aplikasi.
  ///
  /// Bukan kegagalan, jadi dialog tidak perlu mewarnai pesannya merah.
  final bool cancelled;

  /// Pesan ramah untuk ditampilkan di dialog.
  final String message;
}

/// Pembagi gambar struk; dapat diganti pada tes.
typedef ReceiptImageSharer = Future<ReceiptImageShareResult> Function({
  required Uint8List pngBytes,
  required String fileName,
  required String caption,
});

/// Menyimpan [pngBytes] ke berkas sementara lalu membuka lembar berbagi.
///
/// Berkas sementara diperlukan karena WhatsApp dan aplikasi lain membaca isi
/// berkas setelah lembar berbagi ditutup. Berkas lama di folder yang sama
/// dibersihkan agar ruang penyimpanan tidak menumpuk.
Future<ReceiptImageShareResult> shareReceiptImage({
  required Uint8List pngBytes,
  required String fileName,
  required String caption,
}) async {
  final File file;
  try {
    final directory = await getTemporaryDirectory();
    final shareDirectory = Directory(
      '${directory.path}${Platform.pathSeparator}posarus-struk',
    );
    if (await shareDirectory.exists()) {
      await for (final entity in shareDirectory.list()) {
        if (entity is File && entity.path.endsWith('.png')) {
          try {
            await entity.delete();
          } on FileSystemException {
            // Berkas mungkin masih dipakai aplikasi lain; abaikan.
          }
        }
      }
    } else {
      await shareDirectory.create(recursive: true);
    }
    file = File(
      '${shareDirectory.path}${Platform.pathSeparator}${_safeFileName(fileName)}',
    );
    await file.writeAsBytes(pngBytes, flush: true);
  } on FileSystemException {
    return const ReceiptImageShareResult(
      shared: false,
      message: 'Gambar struk gagal disimpan sementara.',
    );
  } on MissingPluginException {
    return const ReceiptImageShareResult(
      shared: false,
      message: 'Penyimpanan sementara tidak tersedia di perangkat ini.',
    );
  }

  try {
    final result = await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'image/png')],
        text: caption.trim().isEmpty ? null : caption.trim(),
        subject: caption.trim().isEmpty ? null : caption.trim(),
        title: 'Bagikan struk',
      ),
    );
    if (result.status == ShareResultStatus.dismissed) {
      return const ReceiptImageShareResult(
        shared: false,
        cancelled: true,
        message: 'Berbagi struk dibatalkan.',
      );
    }
    return const ReceiptImageShareResult(
      shared: true,
      message: 'Gambar struk siap dibagikan lewat aplikasi pilihan.',
    );
  } on PlatformException {
    return const ReceiptImageShareResult(
      shared: false,
      message: 'Aplikasi berbagi tidak dapat dibuka di perangkat ini.',
    );
  } on MissingPluginException {
    return const ReceiptImageShareResult(
      shared: false,
      message: 'Berbagi gambar belum tersedia di perangkat ini.',
    );
  }
}

String _safeFileName(String name) {
  final cleaned = name
      .trim()
      .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '-')
      .replaceAll(RegExp(r'^\.+'), '');
  return cleaned.isEmpty ? 'struk.png' : cleaned;
}
