/// Layanan backup konsisten: audit cache -> `VACUUM INTO` -> paket `.enc`.
library;

import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import '../../core/crypto/auth_meta.dart';
import '../../core/db/database.dart';
import '../../core/db/db_audit.dart';
import '../../core/errors.dart';
import '../../core/utils/clock.dart';
import 'backup_errors.dart';
import 'backup_io.dart';
import 'backup_manifest.dart';
import 'backup_package.dart';

/// Hasil pembuatan paket backup.
final class BackupResult {
  const BackupResult({
    required this.packagePath,
    required this.manifest,
    required this.packageBytes,
  });

  /// Path paket `.enc` yang ditulis.
  final String packagePath;

  /// Manifest yang ikut dibungkus.
  final BackupManifest manifest;

  /// Ukuran paket dalam byte.
  final int packageBytes;
}

/// Membuat paket backup dari koneksi DB yang sudah terbuka.
class BackupService {
  const BackupService({this.codec = const BackupPackageCodec(), this.clock});

  /// Codec kontainer `.enc`.
  final BackupPackageCodec codec;

  /// Jam yang bisa diinjeksi untuk tes.
  final Clock? clock;

  /// Menjalankan urutan backup lengkap.
  ///
  /// Prasyarat: [db] adalah koneksi aktif di luar transaksi. Snapshot memakai
  /// `VACUUM INTO ?` sehingga data WAL terbaru ikut, bukan salinan file mentah.
  Future<BackupResult> createBackup({
    required Database db,
    required String dekHex,
    required String authMetaPath,
    required String outputPath,
    required String appVersion,
    Directory? tempRoot,
  }) async {
    if (!isValidDekHex(dekHex)) {
      throw const BackupException('Kunci DEK backup tidak valid.');
    }
    if (appVersion.trim().isEmpty) {
      throw const BackupException('Versi aplikasi backup wajib diisi.');
    }
    if (!db.autocommit) {
      throw const BackupException(
        'Backup tidak bisa dijalankan di dalam transaksi yang aktif.',
      );
    }

    final dek = hexToBytes(dekHex);
    Directory? workspace;
    try {
      final mismatches = auditStockCache(db);
      if (mismatches.isNotEmpty) {
        throw BackupAuditException(mismatches);
      }

      final AuthMeta authMeta;
      try {
        authMeta = await loadAuthMeta(authMetaPath);
      } on CoreException {
        throw const BackupException('auth_meta.json tidak dapat dibaca.');
      }

      workspace = await createBackupWorkspace(tempRoot);
      final separator = Platform.pathSeparator;
      final snapshotPath =
          '${workspace.path}$separator'
          'snapshot-${randomToken()}.db';
      try {
        vacuumIntoFile(db, snapshotPath);
      } on BackupException {
        rethrow;
      } on Object {
        throw const BackupException('VACUUM INTO gagal membuat snapshot.');
      }

      final snapshotFile = File(snapshotPath);
      if (!await snapshotFile.exists()) {
        throw const BackupException('Snapshot backup tidak terbentuk.');
      }
      final snapshotBytes = await snapshotFile.readAsBytes();
      if (snapshotBytes.isEmpty) {
        throw const BackupException('Snapshot backup kosong.');
      }

      final manifest = BackupManifest(
        userVersion: readUserVersion(db),
        appVersion: appVersion.trim(),
        snapshotSha256: await sha256Hex(snapshotBytes),
        snapshotBytes: snapshotBytes.length,
        transactionCount: countTransactionRows(db),
        cipherVersion: readCipherVersion(db),
        createdAt: formatUtcIso8601((clock ?? Clock()).nowUtc()),
      );

      final packageBytes = await codec.encode(
        dek: dek,
        authMeta: authMeta,
        manifest: manifest,
        snapshotBytes: snapshotBytes,
      );
      await writeBytesAtomically(outputPath, packageBytes);

      return BackupResult(
        packagePath: outputPath,
        manifest: manifest,
        packageBytes: packageBytes.length,
      );
    } finally {
      zeroBytes(dek);
      if (workspace != null) {
        await deleteBackupWorkspace(workspace);
      }
    }
  }
}
