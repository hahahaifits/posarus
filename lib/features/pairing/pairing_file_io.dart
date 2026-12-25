/// Baca/tulis berkas pasangan perangkat `PSRPAIR1`/`PSRPAIR2`.
///
/// Abstraksi [PairingFileIo] dipisahkan dari plugin `file_selector` supaya
/// widget test tidak memanggil channel platform asli. Batas ukuran berkas sama
/// dengan `lib/core/crypto/pairing_envelope.dart` (256 KiB).
///
/// Android menulis langsung ke folder `Download/posarus` lebih dulu supaya
/// berkas yang namanya sama diganti, bukan ditambah akhiran ` (1)` oleh dialog
/// SAF. Bila folder itu ditolak scoped storage, alur kembali ke dialog SAF.
library;

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_file_dialog/flutter_file_dialog.dart';

import '../../core/crypto/pairing_envelope.dart';

/// Ekstensi berkas pasangan perangkat.
const String kPairingFileExtension = '.pair';

/// Folder ekspor Android yang ditulis lebih dulu.
///
/// Nama berkas stabil per kode + jenis, jadi menulis ulang menimpa berkas lama
/// dan folder pengguna tidak menumpuk salinan.
const String kAndroidPairingExportPath = '/storage/emulated/0/Download/posarus';

/// Label folder ekspor Android yang aman ditampilkan ke pengguna.
const String kAndroidPairingExportLabel = 'Download/posarus';

/// Pesan penolakan berkas pasangan yang terlalu besar.
const String kPairingFileTooLargeMessage =
    'Ukuran berkas pasangan melebihi 256 KiB. Pilih berkas lain.';

/// Pesan kegagalan baca berkas pasangan.
const String kPairingFileReadFailedMessage =
    'Berkas pasangan tidak dapat dibaca. Coba lagi.';

/// Pesan kegagalan simpan berkas pasangan.
const String kPairingFileWriteFailedMessage =
    'Berkas pasangan tidak dapat disimpan. Coba lokasi lain.';

/// Kesalahan berkas pasangan dengan pesan ramah untuk UI.
class PairingFileIoException implements Exception {
  const PairingFileIoException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Berkas undangan yang sudah dibaca ke memori.
final class PickedPairingFile {
  const PickedPairingFile({required this.name, required this.bytes});

  /// Nama berkas untuk ditampilkan (bukan path sementara).
  final String name;

  /// Isi berkas; pemanggil wajib menyalin bila perlu.
  final Uint8List bytes;
}

/// Sumber berkas pasangan yang dapat diganti palsu di widget test.
abstract class PairingFileIo {
  /// Membuka dialog berkas untuk undangan/balasan.
  ///
  /// Mengembalikan `null` bila pengguna membatalkan dialog.
  Future<PickedPairingFile?> pickPairingFile();

  /// Menyimpan [bytes] ke lokasi ekspor.
  ///
  /// Android menulis langsung ke [kAndroidPairingExportPath]; bila folder itu
  /// ditolak, alur kembali ke dialog SAF. Desktop/Windows membuka dialog simpan.
  ///
  /// [extension] memilih akhiran berkas yang dipakai dialog simpan di
  /// Windows/desktop: `.pair` untuk berkas pasangan, `.enc` untuk paket data
  /// `PSREV01`. Android tidak memakai filter ini.
  ///
  /// Berkas dengan nama sama diganti, bukan ditambah salinan: Android menulis
  /// langsung ke [kAndroidPairingExportPath], Windows menimpa berkas hasil
  /// dialog simpan.
  ///
  /// Mengembalikan path yang ditampilkan ke pengguna, atau `null` bila batal.
  Future<String?> savePairingFile({
    required String suggestedName,
    required Uint8List bytes,
    String extension = kPairingFileExtension,
  });
}

/// Implementasi nyata memakai `file_selector` (SAF Android / dialog Windows).
class PlatformPairingFileIo implements PairingFileIo {
  PlatformPairingFileIo({
    this.platform,
    Future<XFile?> Function(List<XTypeGroup> acceptedTypeGroups)? openFile,
    Future<FileSaveLocation?> Function({
      String? suggestedName,
      String? confirmButtonText,
      List<XTypeGroup>? acceptedTypeGroups,
      String? initialDirectory,
    })?
    saveLocation,
    Future<String?> Function(SaveFileDialogParams params)? androidSaveFile,
    Future<String?> Function(String fileName, Uint8List bytes)? androidDirectSave,
  }) : _openFile = openFile ?? _openWithPlugin,
       _saveLocation = saveLocation ?? _saveWithPlugin,
       _androidSaveFile = androidSaveFile ?? _saveWithAndroidDialog,
       _androidDirectSave = androidDirectSave ?? _saveToAndroidExportFolder;

  final TargetPlatform? platform;

  final Future<XFile?> Function(List<XTypeGroup> acceptedTypeGroups) _openFile;

  final Future<FileSaveLocation?> Function({
    String? suggestedName,
    String? confirmButtonText,
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
  })
  _saveLocation;

  /// Android memakai `flutter_file_dialog` karena `getSaveLocation`
  /// mengembalikan URI `content://` yang tidak bisa ditulis `dart:io`.
  final Future<String?> Function(SaveFileDialogParams params) _androidSaveFile;

  /// Penulis langsung folder ekspor Android; `null` berarti folder ditolak dan
  /// alur kembali ke dialog SAF. Tes menginjeksi versi tiruan.
  final Future<String?> Function(String fileName, Uint8List bytes)
  _androidDirectSave;

  static Future<XFile?> _openWithPlugin(List<XTypeGroup> groups) =>
      openFile(acceptedTypeGroups: groups);

  static Future<FileSaveLocation?> _saveWithPlugin({
    String? suggestedName,
    String? confirmButtonText,
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
  }) => getSaveLocation(
    suggestedName: suggestedName,
    confirmButtonText: confirmButtonText,
    acceptedTypeGroups: acceptedTypeGroups ?? const <XTypeGroup>[],
    initialDirectory: initialDirectory,
  );

  static Future<String?> _saveWithAndroidDialog(
    SaveFileDialogParams params,
  ) => FlutterFileDialog.saveFile(params: params);

  /// Menulis [bytes] ke [kAndroidPairingExportPath], mengganti berkas lama.
  ///
  /// `File.writeAsBytes` memotong berkas yang sudah ada, jadi nama berkas yang
  /// stabil cukup: tidak ada salinan ` (1)`. Bila folder tidak dapat dibuat
  /// atau ditulis (scoped storage ketat), berkas parsial dibuang dan
  /// pemanggil memakai dialog SAF.
  static Future<String?> _saveToAndroidExportFolder(
    String fileName,
    Uint8List bytes,
  ) async {
    final directory = Directory(kAndroidPairingExportPath);
    final file = File(
      '${directory.path}${Platform.pathSeparator}$fileName',
    );
    try {
      await directory.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
      return '$kAndroidPairingExportLabel/$fileName';
    } on Object {
      try {
        if (await file.exists()) {
          await file.delete();
        }
      } on Object {
        // Berkas parsial yang gagal dihapus tidak boleh menutupi kegagalan.
      }
      return null;
    }
  }

  @override
  Future<PickedPairingFile?> pickPairingFile() async {
    final XFile? selected;
    try {
      selected = await _openFile(<XTypeGroup>[
        pairingFileTypeGroup(platform ?? defaultTargetPlatform),
      ]);
    } on Object {
      throw const PairingFileIoException(kPairingFileReadFailedMessage);
    }
    if (selected == null) {
      return null;
    }
    final Uint8List bytes;
    try {
      bytes = await selected.readAsBytes();
    } on Object {
      throw const PairingFileIoException(kPairingFileReadFailedMessage);
    }
    if (bytes.length > kPairingMaxFileBytes) {
      throw const PairingFileIoException(kPairingFileTooLargeMessage);
    }
    if (bytes.isEmpty) {
      throw const PairingFileIoException(kPairingFileReadFailedMessage);
    }
    return PickedPairingFile(
      name: pairingPickedDisplayName(selected.name, fallback: selected.path),
      bytes: bytes,
    );
  }

  @override
  Future<String?> savePairingFile({
    required String suggestedName,
    required Uint8List bytes,
    String extension = kPairingFileExtension,
  }) async {
    if ((platform ?? defaultTargetPlatform) == TargetPlatform.android) {
      String? direct;
      try {
        direct = await _androidDirectSave(suggestedName, bytes);
      } on Object {
        direct = null;
      }
      if (direct != null) {
        return direct;
      }
      final String? saved;
      try {
        saved = await _androidSaveFile(
          SaveFileDialogParams(
            data: bytes,
            fileName: suggestedName,
            mimeTypesFilter: const <String>['application/octet-stream'],
          ),
        );
      } on Object {
        throw const PairingFileIoException(kPairingFileWriteFailedMessage);
      }
      if (saved == null) {
        return null;
      }
      return pairingSavedLocation(saved, fallback: suggestedName);
    }
    final FileSaveLocation? location;
    try {
      location = await _saveLocation(
        suggestedName: suggestedName,
        confirmButtonText: 'Simpan berkas',
        acceptedTypeGroups: <XTypeGroup>[
          pairingFileTypeGroup(
            platform ?? defaultTargetPlatform,
            extension: extension,
          ),
        ],
      );
    } on Object {
      throw const PairingFileIoException(kPairingFileWriteFailedMessage);
    }
    if (location == null) {
      return null;
    }
    try {
      // Ditulis dengan `FileMode.write` bawaan: berkas lama dipotong, jadi
      // memilih nama yang sudah ada mengganti berkas, bukan menambah salinan.
      final file = File(location.path);
      await file.writeAsBytes(bytes, flush: true);
      return location.path;
    } on FileSystemException {
      throw const PairingFileIoException(kPairingFileWriteFailedMessage);
    } on Object {
      throw const PairingFileIoException(kPairingFileWriteFailedMessage);
    }
  }
}

/// Filter berkas pasangan/paket sesuai platform.
///
/// [extension] tanpa titik (`pair`, `enc`). Android selalu memakai `*/*`
/// karena SAF menolak filter ekstensi.
@visibleForTesting
XTypeGroup pairingFileTypeGroup(
  TargetPlatform platform, {
  String extension = kPairingFileExtension,
}) {
  final bare = extension.startsWith('.') ? extension.substring(1) : extension;
  final label = bare == 'pair'
      ? 'Berkas pasangan Posarus'
      : 'Paket data Posarus';
  if (platform == TargetPlatform.android) {
    return const XTypeGroup(
      label: 'Berkas pasangan Posarus',
      mimeTypes: <String>['*/*'],
    );
  }
  return XTypeGroup(label: label, extensions: <String>[bare]);
}

/// Nama berkas yang layak ditampilkan; Android SAF memberi URI, bukan nama.
@visibleForTesting
String pairingPickedDisplayName(String name, {String fallback = ''}) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) {
    return fallback;
  }
  return trimmed.split(RegExp(r'[\\/]')).last;
}

/// Lokasi ramah dari hasil dialog simpan Android.
///
/// `flutter_file_dialog` mengembalikan URI seperti
/// `/document/primary:Download/posarus-balasan-TEST.pair`; yang ditampilkan
/// cukup bagian setelah `primary:`. Bila bentuknya tidak dikenal, nama berkas
/// saran dipakai supaya UI tidak menampilkan URI mentah.
@visibleForTesting
String pairingSavedLocation(String returned, {required String fallback}) {
  final trimmed = returned.trim();
  if (trimmed.isEmpty) {
    return fallback;
  }
  var value = trimmed;
  final cut = value.indexOf(RegExp(r'[?#]'));
  if (cut >= 0) {
    value = value.substring(0, cut);
  }
  final primary = value.indexOf('primary:');
  if (primary >= 0) {
    value = value.substring(primary + 'primary:'.length);
  } else if (value.contains('://')) {
    return fallback;
  }
  if (value.contains('%')) {
    try {
      value = Uri.decodeComponent(value);
    } on Object {
      // Biarkan teks apa adanya bila bukan percent-encoding yang sah.
    }
  }
  final segments = value.split(RegExp(r'[\\/]'));
  final name = segments.isEmpty ? '' : segments.last.trim();
  if (name.isEmpty || name.contains(':')) {
    return fallback;
  }
  final folder = segments.length > 1
      ? segments[segments.length - 2].trim()
      : '';
  return folder.isEmpty || folder.contains(':') ? name : '$folder/$name';
}
