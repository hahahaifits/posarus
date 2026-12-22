/// Menyimpan (mengekspor) satu berkas cadangan `.enc` ke lokasi pilihan
/// pengguna.
///
/// Berkas sumber hanya dibaca, tidak pernah diubah. Android memakai dialog
/// simpan SAF (`ACTION_CREATE_DOCUMENT`) yang menyalin langsung dari path
/// sumber, sehingga paket 128 MiB tidak dimuat ke RAM. Windows memakai dialog
/// simpan `file_selector` lalu menyalin lewat stream dengan aturan yang sama.
///
/// Abstraksi [BackupExportSaver] dipisahkan dari plugin UI supaya widget test
/// dan unit test tidak memanggil channel platform asli. Seperti
/// `BackupFilePicker`, tidak ada impor plugin di `lib/domain/`.
library;

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_file_dialog/flutter_file_dialog.dart';

import '../../domain/backup/backup_package.dart' show kBackupMaxHeaderBytes;
import '../../domain/services/store_backup_service.dart'
    show StoreBackupService, kMaxBackupFileBytes;

/// Ekstensi berkas cadangan yang boleh diekspor.
const String kBackupExportExtension = '.enc';

/// Label filter dialog simpan di Windows.
const String kBackupExportDialogLabel = 'Cadangan Posarus';

/// Nama cadangan bila nama sumber tidak layak (tidak berakhiran `.enc`).
const String kBackupExportFallbackName = 'posarus_cadangan.enc';

/// Teks status singkat selama berkas disiapkan untuk disimpan.
const String kBackupExportBusyText =
    'Menyiapkan berkas cadangan untuk disimpan...';

/// Pesan saat berkas sumber tidak ditemukan.
const String kBackupExportMissingMessage =
    'Berkas cadangan tidak ditemukan. Buat cadangan baru lalu coba lagi.';

/// Pesan saat berkas sumber melebihi batas paket cadangan.
const String kBackupExportTooLargeMessage =
    'Ukuran berkas cadangan melebihi batas 128 MiB. Buat cadangan baru.';

/// Pesan saat berkas sumber bukan paket cadangan Posarus.
const String kBackupExportNotBackupMessage =
    'Berkas ini bukan paket cadangan Posarus yang sah. Pilih berkas lain.';

/// Pesan saat berkas sumber tidak dapat dibaca.
const String kBackupExportReadFailedMessage =
    'Berkas cadangan tidak dapat dibaca. Coba lagi.';

/// Pesan umum saat penyalinan/penyimpanan gagal.
const String kBackupExportSaveFailedMessage =
    'Berkas cadangan gagal disimpan. Coba lagi.';

/// Pesan saat folder tujuan tidak diizinkan platform.
const String kBackupExportSecurityMessage =
    'Aplikasi tidak diizinkan menyimpan ke folder itu. Pilih folder lain.';

/// Pesan saat dialog simpan tidak tersedia di perangkat.
const String kBackupExportActivityMessage =
    'Dialog simpan tidak dapat dibuka di perangkat ini. Coba lagi.';

/// Pesan saat dialog simpan sebelumnya masih terbuka.
const String kBackupExportBusyDialogMessage =
    'Dialog simpan masih terbuka. Tunggu sebentar lalu coba lagi.';

/// Pesan saat lokasi tujuan sama dengan berkas cadangan internal.
const String kBackupExportSamePathMessage =
    'Berkas tujuan sama dengan berkas cadangan di aplikasi. '
    'Pilih folder lain supaya cadangan tidak tertimpa.';

/// Kesalahan ekspor dengan pesan Indonesia ramah untuk UI.
///
/// Pesan tidak pernah memuat path internal, teks exception mentah, atau stack
/// trace; plugin Android menulis `Log.d` berisi path, jadi nama berkas pun
/// hanya yang aman ditampilkan.
class BackupExportException implements Exception {
  const BackupExportException(this.message);

  /// Pesan Indonesia sederhana tanpa data sensitif.
  final String message;

  @override
  String toString() => message;
}

/// Hasil ekspor yang berhasil.
final class BackupExportResult {
  const BackupExportResult({required this.fileName});

  /// Nama berkas tujuan yang aman ditampilkan (bukan path/URI mentah).
  final String fileName;
}

/// Penyimpan berkas cadangan `.enc` ke lokasi pilihan pengguna.
abstract class BackupExportSaver {
  /// Menyimpan [sourcePath] ke lokasi pilihan pengguna.
  ///
  /// Mengembalikan `null` bila pengguna membatalkan dialog. Kesalahan ramah
  /// dilempar sebagai [BackupExportException]; validasi sumber dilakukan
  /// sebelum dialog dibuka.
  Future<BackupExportResult?> saveEncryptedBackup({required String sourcePath});
}

/// Implementasi nyata: SAF Android lewat `flutter_file_dialog`, Windows lewat
/// `file_selector`.
class PlatformBackupExportSaver implements BackupExportSaver {
  PlatformBackupExportSaver({
    this.platform,
    this.maxBytes = kMaxBackupFileBytes,
    Future<String?> Function(SaveFileDialogParams params)? androidSaveFile,
    Future<String?> Function(String suggestedName)? chooseSaveLocation,
  }) : _androidSaveFile = androidSaveFile ?? _saveWithAndroidDialog,
       _chooseSaveLocation = chooseSaveLocation ?? _chooseWithFileSelector;

  /// Platform tujuan dialog; default platform nyata.
  final TargetPlatform? platform;

  /// Batas byte yang boleh diekspor (default 128 MiB).
  final int maxBytes;

  final Future<String?> Function(SaveFileDialogParams params) _androidSaveFile;
  final Future<String?> Function(String suggestedName) _chooseSaveLocation;

  static Future<String?> _saveWithAndroidDialog(SaveFileDialogParams params) =>
      FlutterFileDialog.saveFile(params: params);

  static Future<String?> _chooseWithFileSelector(String suggestedName) async {
    final location = await getSaveLocation(
      suggestedName: suggestedName,
      acceptedTypeGroups: const <XTypeGroup>[
        XTypeGroup(
          label: kBackupExportDialogLabel,
          extensions: <String>['enc'],
        ),
      ],
    );
    return location?.path;
  }

  @override
  Future<BackupExportResult?> saveEncryptedBackup({
    required String sourcePath,
  }) async {
    final source = File(sourcePath);
    await validateBackupExportSource(source, maxBytes: maxBytes);
    final suggestedName = backupExportSuggestedName(sourcePath);
    if ((platform ?? defaultTargetPlatform) == TargetPlatform.android) {
      return _saveWithSaf(sourcePath: sourcePath, suggestedName: suggestedName);
    }
    return _saveWithDialog(
      sourcePath: sourcePath,
      suggestedName: suggestedName,
    );
  }

  /// Jalur Android: plugin menyalin dari [sourcePath] ke URI pilihan pengguna.
  Future<BackupExportResult?> _saveWithSaf({
    required String sourcePath,
    required String suggestedName,
  }) async {
    final String? saved;
    try {
      saved = await _androidSaveFile(
        SaveFileDialogParams(
          sourceFilePath: sourcePath,
          fileName: suggestedName,
        ),
      );
    } on Object catch (error) {
      throw BackupExportException(backupExportDialogErrorMessage(error));
    }
    if (saved == null) {
      return null;
    }
    return BackupExportResult(
      fileName: backupExportResultName(saved, suggestedName),
    );
  }

  /// Jalur desktop: pilih lokasi, lalu salin stream ke berkas tujuan.
  Future<BackupExportResult?> _saveWithDialog({
    required String sourcePath,
    required String suggestedName,
  }) async {
    final String? targetPath;
    try {
      targetPath = await _chooseSaveLocation(suggestedName);
    } on Object catch (error) {
      throw BackupExportException(backupExportDialogErrorMessage(error));
    }
    if (targetPath == null) {
      return null;
    }
    if (await isSameBackupFile(sourcePath, targetPath)) {
      throw const BackupExportException(kBackupExportSamePathMessage);
    }
    await copyBackupStream(
      sourcePath: sourcePath,
      targetPath: targetPath,
      maxBytes: maxBytes,
    );
    return BackupExportResult(
      fileName: backupExportResultName(targetPath, suggestedName),
    );
  }
}

/// Memvalidasi berkas sumber sebelum dialog simpan dibuka.
///
/// Urutan: ada, ukuran <= [maxBytes], lalu header paket `.enc` yang sudah
/// dipakai alur pemulihan ([StoreBackupService.readBackupHeaderAuthMeta]).
/// Yang dibaca hanya awalan header (maks 1 MiB + nonce), bukan seluruh isi.
Future<void> validateBackupExportSource(
  File source, {
  int maxBytes = kMaxBackupFileBytes,
}) async {
  final bool exists;
  try {
    exists = await source.exists();
  } on FileSystemException {
    throw const BackupExportException(kBackupExportReadFailedMessage);
  }
  if (!exists) {
    throw const BackupExportException(kBackupExportMissingMessage);
  }
  final int length;
  try {
    length = await source.length();
  } on FileSystemException {
    throw const BackupExportException(kBackupExportReadFailedMessage);
  }
  if (length > maxBytes) {
    throw const BackupExportException(kBackupExportTooLargeMessage);
  }
  final List<int> headerPrefix;
  try {
    headerPrefix = await _readPackageHeaderPrefix(source, length);
  } on FileSystemException {
    throw const BackupExportException(kBackupExportReadFailedMessage);
  }
  try {
    StoreBackupService.readBackupHeaderAuthMeta(headerPrefix);
  } on Object {
    throw const BackupExportException(kBackupExportNotBackupMessage);
  }
}

/// Membaca magic + versi + panjang header + header JSON + nonce body saja.
Future<List<int>> _readPackageHeaderPrefix(File file, int length) async {
  const magicLength = 8;
  const fixedHeaderLength = magicLength + 1 + 4;
  const nonceLength = 12;
  final handle = await file.open();
  try {
    if (length <= fixedHeaderLength) {
      return const <int>[];
    }
    final head = await handle.read(fixedHeaderLength);
    if (head.length < fixedHeaderLength) {
      return head;
    }
    final headerLength =
        (head[magicLength + 1] << 24) |
        (head[magicLength + 2] << 16) |
        (head[magicLength + 3] << 8) |
        head[magicLength + 4];
    if (headerLength < 2 || headerLength > kBackupMaxHeaderBytes) {
      return head;
    }
    final needed = fixedHeaderLength + headerLength + nonceLength;
    final end = needed > length ? length : needed;
    final rest = await handle.read(end - fixedHeaderLength);
    return <int>[...head, ...rest];
  } finally {
    await handle.close();
  }
}

/// Menyalin [sourcePath] ke [targetPath] lewat stream (bukan `readAsBytes`).
///
/// Berkas tujuan parsial dihapus bila penulisan gagal, dan berkas sumber
/// tidak pernah diubah. Berkas sumber yang tumbuh melewati [maxBytes] setelah
/// validasi awal tetap ditolak.
Future<void> copyBackupStream({
  required String sourcePath,
  required String targetPath,
  int maxBytes = kMaxBackupFileBytes,
}) async {
  final source = File(sourcePath);
  final target = File(targetPath);
  RandomAccessFile? sink;
  var written = 0;
  var kept = false;
  try {
    sink = await target.open(mode: FileMode.write);
    await for (final chunk in source.openRead()) {
      written += chunk.length;
      if (written > maxBytes) {
        throw const BackupExportException(kBackupExportTooLargeMessage);
      }
      await sink.writeFrom(chunk);
    }
    await sink.flush();
    kept = true;
  } on BackupExportException {
    rethrow;
  } on Object {
    throw const BackupExportException(kBackupExportSaveFailedMessage);
  } finally {
    try {
      await sink?.close();
    } on Object {
      // Penutupan berkas gagal tidak boleh menutupi exception asli.
    }
    if (!kept) {
      await _deleteQuietly(target);
    }
  }
}

/// True bila [first] dan [second] menunjuk berkas yang sama.
///
/// Path diresolusi (symlink/`..`) lebih dulu; di Windows perbandingan tidak
/// peka huruf. Berkas yang belum ada dibandingkan lewat path absolut.
Future<bool> isSameBackupFile(String first, String second) async {
  final a = await _canonicalPath(first);
  final b = await _canonicalPath(second);
  if (Platform.isWindows) {
    return a.toLowerCase() == b.toLowerCase();
  }
  return a == b;
}

Future<String> _canonicalPath(String path) async {
  final file = File(path);
  try {
    return await file.resolveSymbolicLinks();
  } on FileSystemException {
    return file.absolute.path;
  }
}

/// Nama berkas saran yang selalu berakhiran `.enc`, tanpa nama toko.
String backupExportSuggestedName(String sourcePath) {
  final trimmed = sourcePath.trim();
  if (trimmed.isEmpty) {
    return kBackupExportFallbackName;
  }
  final segments = trimmed.split(RegExp(r'[\\/]'));
  final name = segments.isEmpty ? '' : segments.last.trim();
  if (name.isEmpty || !name.toLowerCase().endsWith(kBackupExportExtension)) {
    return kBackupExportFallbackName;
  }
  return name;
}

/// Nama tujuan yang aman ditampilkan dari hasil dialog simpan.
///
/// Android mengembalikan URI seperti
/// `/document/primary:Download/posarus.enc`, jadi hanya segmen terakhir yang
/// dipakai. Nama tanpa akhiran `.enc` (mis. `msf%3A1234`) jatuh ke
/// [fallback].
String backupExportResultName(String returned, String fallback) {
  final trimmed = returned.trim();
  if (trimmed.isEmpty) {
    return fallback;
  }
  var value = _percentDecode(trimmed);
  final cut = value.indexOf(RegExp(r'[?#]'));
  if (cut >= 0) {
    value = value.substring(0, cut);
  }
  final segments = value.split(RegExp(r'[\\/]'));
  final name = segments.isEmpty ? '' : segments.last.trim();
  if (name.isEmpty ||
      name.contains(':') ||
      !name.toLowerCase().endsWith(kBackupExportExtension)) {
    return fallback;
  }
  return name;
}

/// Memetakan kesalahan dialog simpan ke pesan Indonesia tanpa detail mentah.
String backupExportDialogErrorMessage(Object error) {
  if (error is PlatformException) {
    switch (error.code) {
      case 'security_exception':
        return kBackupExportSecurityMessage;
      case 'save_file_failed':
        return kBackupExportSaveFailedMessage;
      case 'activity_not_found':
        return kBackupExportActivityMessage;
      case 'already_active':
        return kBackupExportBusyDialogMessage;
      case 'file_not_found':
        return kBackupExportMissingMessage;
    }
  }
  return kBackupExportSaveFailedMessage;
}

String _percentDecode(String value) {
  if (!value.contains('%')) {
    return value;
  }
  try {
    return Uri.decodeComponent(value);
  } on Object {
    return value;
  }
}

Future<void> _deleteQuietly(File file) async {
  try {
    if (await file.exists()) {
      await file.delete();
    }
  } on FileSystemException {
    // Berkas parsial yang gagal dihapus tidak boleh menutupi kegagalan asli.
  }
}
