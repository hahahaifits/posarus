/// Baca/tulis berkas pasangan perangkat `PSRPAIR1`/`PSRPAIR2`.
///
/// Abstraksi [PairingFileIo] dipisahkan dari plugin `file_selector` supaya
/// widget test tidak memanggil channel platform asli. Batas ukuran berkas sama
/// dengan `lib/core/crypto/pairing_envelope.dart` (256 KiB).
library;

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';

import '../../core/crypto/pairing_envelope.dart';

/// Ekstensi berkas pasangan perangkat.
const String kPairingFileExtension = '.pair';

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

  /// Membuka dialog simpan dan menulis [bytes] ke lokasi pilihan pengguna.
  ///
  /// Mengembalikan path yang ditampilkan ke pengguna, atau `null` bila batal.
  Future<String?> savePairingFile({
    required String suggestedName,
    required Uint8List bytes,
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
  }) : _openFile = openFile ?? _openWithPlugin,
       _saveLocation = saveLocation ?? _saveWithPlugin;

  final TargetPlatform? platform;

  final Future<XFile?> Function(List<XTypeGroup> acceptedTypeGroups) _openFile;

  final Future<FileSaveLocation?> Function({
    String? suggestedName,
    String? confirmButtonText,
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
  })
  _saveLocation;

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
  }) async {
    final FileSaveLocation? location;
    try {
      location = await _saveLocation(
        suggestedName: suggestedName,
        confirmButtonText: 'Simpan berkas',
        acceptedTypeGroups: <XTypeGroup>[
          pairingFileTypeGroup(platform ?? defaultTargetPlatform),
        ],
      );
    } on Object {
      throw const PairingFileIoException(kPairingFileWriteFailedMessage);
    }
    if (location == null) {
      return null;
    }
    try {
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

/// Filter berkas pasangan sesuai platform.
@visibleForTesting
XTypeGroup pairingFileTypeGroup(TargetPlatform platform) {
  if (platform == TargetPlatform.android) {
    return const XTypeGroup(
      label: 'Berkas pasangan Posarus',
      mimeTypes: <String>['*/*'],
    );
  }
  return const XTypeGroup(
    label: 'Berkas pasangan Posarus',
    extensions: <String>['pair'],
  );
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
