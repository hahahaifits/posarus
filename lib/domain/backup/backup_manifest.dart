/// Manifest backup yang ikut dibungkus di dalam paket `.enc`.
///
/// Manifest hanya memuat metadata non-rahasia: versi skema, versi aplikasi,
/// hash snapshot, jumlah transaksi, `cipher_version`, dan waktu pembuatan.
library;

import 'dart:convert';

import 'backup_errors.dart';

/// Penanda format manifest.
const String kBackupManifestFormat = 'posarus.backup.manifest';

/// Versi format manifest yang didukung.
const int kBackupManifestFormatVersion = 1;

/// Metadata backup yang diverifikasi saat restore.
final class BackupManifest {
  const BackupManifest({
    required this.userVersion,
    required this.appVersion,
    required this.snapshotSha256,
    required this.snapshotBytes,
    required this.transactionCount,
    required this.cipherVersion,
    required this.createdAt,
    this.formatVersion = kBackupManifestFormatVersion,
  });

  /// Versi format manifest.
  final int formatVersion;

  /// Nilai `PRAGMA user_version` snapshot.
  final int userVersion;

  /// Versi aplikasi yang membuat backup.
  final String appVersion;

  /// SHA-256 file snapshot dalam hex huruf kecil.
  final String snapshotSha256;

  /// Ukuran snapshot dalam byte.
  final int snapshotBytes;

  /// Jumlah baris `transactions` di snapshot.
  final int transactionCount;

  /// Nilai `PRAGMA cipher_version` saat backup dibuat.
  final String cipherVersion;

  /// Waktu pembuatan backup, UTC ISO-8601 berakhiran `Z`.
  final String createdAt;

  /// Membaca manifest dari map JSON, memvalidasi seluruh field wajib.
  factory BackupManifest.fromJson(Map<String, Object?> json) {
    final format = json['format'];
    final formatVersion = json['format_version'];
    final userVersion = json['user_version'];
    final appVersion = json['app_version'];
    final snapshotSha256 = json['snapshot_sha256'];
    final snapshotBytes = json['snapshot_bytes'];
    final transactionCount = json['transaction_count'];
    final cipherVersion = json['cipher_version'];
    final createdAt = json['created_at'];

    if (format != kBackupManifestFormat) {
      throw const BackupFormatException('Format manifest tidak dikenal.');
    }
    if (formatVersion is! int ||
        formatVersion != kBackupManifestFormatVersion) {
      throw const BackupFormatException(
        'Versi format manifest tidak didukung.',
      );
    }
    if (userVersion is! int || userVersion < 0) {
      throw const BackupFormatException('Field user_version tidak valid.');
    }
    if (appVersion is! String || appVersion.trim().isEmpty) {
      throw const BackupFormatException('Field app_version tidak valid.');
    }
    if (snapshotSha256 is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(snapshotSha256)) {
      throw const BackupFormatException('Field snapshot_sha256 tidak valid.');
    }
    if (snapshotBytes is! int || snapshotBytes < 0) {
      throw const BackupFormatException('Field snapshot_bytes tidak valid.');
    }
    if (transactionCount is! int || transactionCount < 0) {
      throw const BackupFormatException('Field transaction_count tidak valid.');
    }
    if (cipherVersion is! String || cipherVersion.trim().isEmpty) {
      throw const BackupFormatException('Field cipher_version tidak valid.');
    }
    if (createdAt is! String || !_isUtcIso8601(createdAt)) {
      throw const BackupFormatException('Field created_at tidak valid.');
    }

    return BackupManifest(
      formatVersion: formatVersion,
      userVersion: userVersion,
      appVersion: appVersion,
      snapshotSha256: snapshotSha256,
      snapshotBytes: snapshotBytes,
      transactionCount: transactionCount,
      cipherVersion: cipherVersion,
      createdAt: createdAt,
    );
  }

  /// Membaca manifest dari string JSON.
  factory BackupManifest.fromJsonString(String source) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      throw const BackupFormatException('Manifest bukan JSON yang valid.');
    }
    if (decoded is! Map) {
      throw const BackupFormatException('Manifest harus berupa objek JSON.');
    }
    return BackupManifest.fromJson(Map<String, Object?>.from(decoded));
  }

  /// Mengubah manifest menjadi map JSON.
  Map<String, Object?> toJson() => <String, Object?>{
    'format': kBackupManifestFormat,
    'format_version': formatVersion,
    'user_version': userVersion,
    'app_version': appVersion,
    'snapshot_sha256': snapshotSha256,
    'snapshot_bytes': snapshotBytes,
    'transaction_count': transactionCount,
    'cipher_version': cipherVersion,
    'created_at': createdAt,
  };

  /// Mengubah manifest menjadi string JSON ringkas.
  String toJsonString() => jsonEncode(toJson());

  /// Salinan manifest dengan sebagian field diganti (dipakai tes/koreksi).
  BackupManifest copyWith({
    int? formatVersion,
    int? userVersion,
    String? appVersion,
    String? snapshotSha256,
    int? snapshotBytes,
    int? transactionCount,
    String? cipherVersion,
    String? createdAt,
  }) => BackupManifest(
    formatVersion: formatVersion ?? this.formatVersion,
    userVersion: userVersion ?? this.userVersion,
    appVersion: appVersion ?? this.appVersion,
    snapshotSha256: snapshotSha256 ?? this.snapshotSha256,
    snapshotBytes: snapshotBytes ?? this.snapshotBytes,
    transactionCount: transactionCount ?? this.transactionCount,
    cipherVersion: cipherVersion ?? this.cipherVersion,
    createdAt: createdAt ?? this.createdAt,
  );
}

final RegExp _utcIso8601Pattern = RegExp(
  r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?Z$',
);

bool _isUtcIso8601(String value) {
  if (!_utcIso8601Pattern.hasMatch(value)) return false;
  return DateTime.tryParse(value) != null;
}
