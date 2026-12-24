/// Pemilih satu berkas cadangan `.enc` untuk alur restore.
///
/// Abstraksi [BackupFilePicker] dipisahkan dari plugin `file_selector` supaya
/// widget test tidak memanggil channel platform asli. Berkas hasil pilihan
/// disalin lewat stream ke berkas sementara lokal bernama
/// [kStagedBackupFileName]; berkas sementara itu wajib dihapus pemanggil
/// setelah alur restore selesai (sukses, gagal, atau batal).
///
/// Catatan Android SAF: `file_selector_android` mengembalikan
/// `XFile.fromData` dengan path berupa URI `content://...`, dan `XFile.name`
/// mengambil segmen terakhir URI itu (`msf%3A1234`) — bukan nama berkas yang
/// dilihat pengguna. Nama/path itu karena itu tidak dipakai menolak pilihan;
/// validasi isi/header `.enc` di `prepareRestore()` yang menentukan.
library;

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/services/store_backup_service.dart'
    show kMaxBackupFileBytes;

/// Ekstensi berkas cadangan yang diterima pemilih berkas.
const String kBackupEncExtension = '.enc';

/// Batas ukuran berkas yang boleh disalin, sama dengan batas restore.
const int kMaxPickedBackupBytes = kMaxBackupFileBytes;

/// Nama berkas salinan sementara yang selalu berakhiran `.enc`.
///
/// Salinan sementara tidak boleh memakai nama mentah dari pemilih berkas:
/// di Android SAF nama itu berasal dari URI `content://...`
/// (mis. `msf%3A1234`) yang tidak berakhiran `.enc`.
const String kStagedBackupFileName = 'picked_backup.enc';

/// Pesan penolakan ukuran, sama dengan validasi restore yang sudah ada.
const String kBackupFileTooLargeMessage =
    'Ukuran berkas cadangan melebihi batas 128 MiB. Pilih berkas lain.';

/// Pesan penolakan bila berkas pilihan bukan paket cadangan.
const String kBackupFileWrongExtensionMessage =
    'Berkas yang dipilih bukan berkas cadangan `.enc`. Pilih berkas lain.';

/// Pesan kegagalan baca berkas pilihan.
const String kBackupFileReadFailedMessage =
    'Berkas cadangan tidak dapat dibaca. Coba lagi.';

/// Kesalahan pemilih berkas dengan pesan ramah untuk UI.
class BackupFilePickerException implements Exception {
  const BackupFilePickerException(this.message);

  /// Pesan Indonesia sederhana tanpa path/isi berkas.
  final String message;

  @override
  String toString() => message;
}

/// Berkas sementara hasil pilihan pengguna.
///
/// [path] boleh diberikan ke alur restore yang sudah ada. Panggil [delete]
/// pada blok `finally` setelah alur selesai agar tidak ada salinan `.enc`
/// tertinggal di folder sementara.
final class StagedBackupFile {
  StagedBackupFile({
    required this.path,
    required this.fileName,
    required this.sizeBytes,
    this.onDelete,
  });

  /// Path berkas sementara lokal.
  final String path;

  /// Nama berkas yang ditampilkan (nama asli pilihan, atau
  /// [kStagedBackupFileName] bila pemilih tidak memberi nama yang bisa dipakai,
  /// mis. pilihan Android SAF `content://`).
  final String fileName;

  /// Jumlah byte yang sudah disalin.
  final int sizeBytes;

  /// Pembersih khusus (dipakai tes); default menghapus [path].
  final Future<void> Function()? onDelete;
  bool _deleted = false;

  /// True setelah [delete] dipanggil (dipakai tes untuk memastikan cleanup).
  @visibleForTesting
  bool get isDeleted => _deleted;

  /// Menghapus berkas sementara; aman dipanggil lebih dari sekali.
  Future<void> delete() async {
    if (_deleted) {
      return;
    }
    _deleted = true;
    final callback = onDelete;
    if (callback != null) {
      await callback();
      return;
    }
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } on FileSystemException {
      // Berkas sementara yang gagal dihapus tidak boleh menggagalkan alur.
    }
  }
}

/// Sumber berkas cadangan yang dapat diganti palsu di widget test.
abstract class BackupFilePicker {
  /// Membuka dialog pemilih berkas.
  ///
  /// Mengembalikan `null` bila pengguna membatalkan dialog. Kesalahan ramah
  /// dilempar sebagai [BackupFilePickerException].
  Future<StagedBackupFile?> pickBackupFile();
}

/// Implementasi nyata memakai `file_selector` (SAF Android / dialog Windows).
class PlatformBackupFilePicker implements BackupFilePicker {
  PlatformBackupFilePicker({
    this.maxBytes = kMaxBackupFileBytes,
    this.platform,
    this.tooLargeMessage = kBackupFileTooLargeMessage,
    Future<XFile?> Function(List<XTypeGroup> acceptedTypeGroups)? openFile,
    Future<Directory> Function()? temporaryDirectory,
  }) : _openFile = openFile ?? _openWithPlugin,
       _temporaryDirectory = temporaryDirectory ?? getTemporaryDirectory;

  /// Batas byte yang boleh disalin (default 128 MiB).
  final int maxBytes;

  /// Pesan penolakan ukuran; pemilih paket sync memakai batas 64 MiB.
  final String tooLargeMessage;

  /// Platform yang dipakai untuk memilih filter berkas; default platform nyata.
  final TargetPlatform? platform;

  final Future<XFile?> Function(List<XTypeGroup> acceptedTypeGroups) _openFile;
  final Future<Directory> Function() _temporaryDirectory;

  static Future<XFile?> _openWithPlugin(List<XTypeGroup> acceptedTypeGroups) =>
      openFile(acceptedTypeGroups: acceptedTypeGroups);

  @override
  Future<StagedBackupFile?> pickBackupFile() async {
    final XFile? selected;
    try {
      selected = await _openFile(<XTypeGroup>[
        backupFileTypeGroup(platform ?? defaultTargetPlatform),
      ]);
    } on Object {
      throw const BackupFilePickerException(kBackupFileReadFailedMessage);
    }
    if (selected == null) {
      return null;
    }
    final pickedName = backupPickedName(selected);
    if (!isLoosePickedSelection(
          platform ?? defaultTargetPlatform,
          selected.path,
        ) &&
        !pickedName.toLowerCase().endsWith(kBackupEncExtension)) {
      throw const BackupFilePickerException(kBackupFileWrongExtensionMessage);
    }
    final Directory directory;
    try {
      final base = await _temporaryDirectory();
      directory = Directory(
        '${base.path}${Platform.pathSeparator}posarus_restore',
      );
      await directory.create(recursive: true);
    } on FileSystemException {
      throw const BackupFilePickerException(kBackupFileReadFailedMessage);
    }
    return stageBackupStream(
      source: selected.openRead(),
      directory: directory,
      fileName: backupPickedDisplayName(pickedName),
      maxBytes: maxBytes,
      tooLargeMessage: tooLargeMessage,
    );
  }
}

/// Pola URI/handle platform (mis. `content://`, `file://`) + skema mirip.
///
/// Huruf drive Windows (`C:`) tidak cocok karena membutuhkan minimal dua
/// karakter sebelum tanda titik dua.
final RegExp _uriSchemePattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]+:');

/// True bila nama berkas pilihan tidak bisa dipakai untuk memeriksa ekstensi.
///
/// Android SAF memberi `XFile.path` berupa URI `content://...` (atau path
/// cache tanpa akhiran `.enc`), dan `XFile.name` hanya segmen terakhir URI itu
/// (`msf%3A1234`), bukan nama yang dilihat pengguna. Karena itu ekstensi tidak
/// dipakai untuk menolak pilihan tersebut; validasi isi/header `.enc` di
/// `prepareRestore()` yang memutuskan berkas itu cadangan Posarus atau bukan.
@visibleForTesting
bool isLoosePickedSelection(TargetPlatform platform, String path) {
  if (platform == TargetPlatform.android) {
    return true;
  }
  final trimmed = path.trim();
  if (trimmed.isEmpty) {
    return false;
  }
  return _uriSchemePattern.hasMatch(trimmed);
}

/// Nama berkas yang layak ditampilkan dan dipakai sebagai nama salinan.
///
/// Nama dari pemilih di-decode (mis. `posarus%5Fbackup%2Eenc`) dan dipakai
/// hanya bila memang berakhiran `.enc`; selebihnya dipakai
/// [kStagedBackupFileName] supaya tidak ada nama URI mentah yang tampil.
@visibleForTesting
String backupPickedDisplayName(String pickedName) {
  final trimmed = pickedName.trim();
  if (trimmed.toLowerCase().endsWith(kBackupEncExtension)) {
    return trimmed;
  }
  return kStagedBackupFileName;
}

/// Segmen nama terakhir dari berkas pilihan, setelah persen di-decode.
///
/// Contoh Android SAF: `.../document/primary%3ADownload%2Fposarus.enc`
/// menjadi `posarus.enc`, sedangkan `.../document/msf%3A1234` menjadi
/// `msf:1234` (bukan nama berkas sebenarnya).
@visibleForTesting
String backupPickedName(XFile file) {
  final decoded = _percentDecode(_fileNameOf(file));
  return decoded.split(RegExp(r'[\\/]')).last.trim();
}

/// Filter berkas sesuai platform.
///
/// Android tidak memakai filter ekstensi karena banyak pengelola berkas tidak
/// mengenal MIME `.enc`, sehingga berkas menjadi abu-abu dan tidak bisa
/// dipilih. Untuk pilihan Android SAF, nama dari plugin hanya segmen terakhir
/// URI (`msf%3A1234`) sehingga ekstensi tidak dipakai menolak pilihan;
/// validasi isi/header `.enc` di `prepareRestore()` yang memutuskan.
@visibleForTesting
XTypeGroup backupFileTypeGroup(TargetPlatform platform) {
  if (platform == TargetPlatform.android) {
    return const XTypeGroup(
      label: 'Cadangan Posarus',
      mimeTypes: <String>['*/*'],
    );
  }
  return const XTypeGroup(
    label: 'Cadangan Posarus',
    extensions: <String>['enc'],
  );
}

/// Menyalin [source] ke berkas sementara di [directory] sambil menghitung byte.
///
/// Stream dihentikan begitu total byte melebihi [maxBytes]; berkas sementara
/// yang sudah terlanjur dibuat dihapus lagi sebelum exception dilempar.
Future<StagedBackupFile> stageBackupStream({
  required Stream<List<int>> source,
  required Directory directory,
  required String fileName,
  int maxBytes = kMaxBackupFileBytes,
  String tooLargeMessage = kBackupFileTooLargeMessage,
}) async {
  final suffix = DateTime.now().microsecondsSinceEpoch;
  final stagingDirectory = Directory(
    '${directory.path}${Platform.pathSeparator}stage_$suffix',
  );
  // Nama salinan sengaja tetap dan selalu berakhiran `.enc`; keunikannya
  // dijamin folder staging unik di atas, bukan nama mentah dari pemilih.
  final tempFile = File(
    '${stagingDirectory.path}${Platform.pathSeparator}$kStagedBackupFileName',
  );
  IOSink? sink;
  var total = 0;
  var keep = false;
  try {
    await stagingDirectory.create(recursive: true);
    sink = tempFile.openWrite();
    await for (final chunk in source) {
      total += chunk.length;
      if (total > maxBytes) {
        throw BackupFilePickerException(tooLargeMessage);
      }
      sink.add(chunk);
    }
    await sink.flush();
    keep = true;
    return StagedBackupFile(
      path: tempFile.path,
      fileName: fileName,
      sizeBytes: total,
      onDelete: () => _removeStaging(stagingDirectory, tempFile),
    );
  } on BackupFilePickerException {
    rethrow;
  } on Object {
    throw const BackupFilePickerException(kBackupFileReadFailedMessage);
  } finally {
    try {
      await sink?.close();
    } on Object {
      // Penutupan sink gagal tidak boleh menutupi exception asli.
    }
    if (!keep) {
      await _removeStaging(stagingDirectory, tempFile);
    }
  }
}

/// Menghapus berkas sementara dan folder staging khususnya.
Future<void> _removeStaging(Directory stagingDirectory, File tempFile) async {
  await _deleteQuietly(tempFile);
  try {
    if (await stagingDirectory.exists()) {
      await stagingDirectory.delete();
    }
  } on FileSystemException {
    // Folder staging yang masih dipakai berkas lain dibiarkan apa adanya.
  }
}

String _fileNameOf(XFile file) {
  for (final candidate in <String>[file.name.trim(), file.path.trim()]) {
    if (candidate.isEmpty) {
      continue;
    }
    final segments = candidate.split(RegExp(r'[\\/]'));
    final last = segments.isEmpty ? '' : segments.last;
    if (last.isNotEmpty) {
      return last;
    }
  }
  return '';
}

/// Decode persen (`%3A`, `%2E`) pada nama berkas dari pemilih berkas.
///
/// Nama URI Android SAF sering ter-encode. Nama yang gagal di-decode
/// dikembalikan apa adanya supaya pemilihan berkas tidak berhenti karena nama.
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
    // Sisa berkas sementara akan dibersihkan OS; jangan gagalkan alur.
  }
}
