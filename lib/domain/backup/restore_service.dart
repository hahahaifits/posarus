/// Layanan restore aman: dekripsi -> verifikasi -> backup DB lama -> swap.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import '../../core/crypto/auth_meta.dart';
import '../../core/db/database.dart';
import '../../core/db/db_audit.dart';
import '../../core/db/migrations/migrator.dart';
import '../../core/db/migrations/rebuild.dart';
import '../../core/errors.dart';
import '../../core/utils/clock.dart';
import 'backup_errors.dart';
import 'backup_io.dart';
import 'backup_manifest.dart';
import 'backup_package.dart';

/// Hasil restore yang sukses.
final class RestoreResult {
  const RestoreResult({
    required this.databasePath,
    required this.authMetaPath,
    required this.userVersion,
    required this.transactionCount,
    required this.cipherVersion,
    required this.autoBackupPath,
  });

  /// Path DB aktif setelah swap.
  final String databasePath;

  /// Path `auth_meta.json` setelah swap.
  final String authMetaPath;

  /// `PRAGMA user_version` DB hasil restore.
  final int userVersion;

  /// Jumlah transaksi DB hasil restore.
  final int transactionCount;

  /// `PRAGMA cipher_version` DB hasil restore.
  final String cipherVersion;

  /// Path backup otomatis DB lama, atau null bila belum ada DB aktif.
  final String? autoBackupPath;
}

/// Melakukan restore paket `.enc` ke lokasi DB aktif secara aman.
class RestoreService {
  const RestoreService({
    this.codec = const BackupPackageCodec(),
    this.authMetaService = const AuthMetaService(),
    this.clock,
  });

  /// Codec kontainer `.enc`.
  final BackupPackageCodec codec;

  /// Layanan unwrap DEK dari `auth_meta` paket.
  final AuthMetaService authMetaService;

  /// Jam yang bisa diinjeksi untuk tes.
  final Clock? clock;

  /// Restore [packagePath] ke [databasePath] + [authMetaPath].
  ///
  /// [packagePassword] atau [packageDekHex] wajib diisi. [activeDbDekHex]
  /// dipakai untuk membuat backup otomatis DB lama bila kuncinya berbeda dari
  /// paket. Pemanggil wajib menutup koneksi DB aktif sebelum memanggil ini.
  Future<RestoreResult> restore({
    required String packagePath,
    required String databasePath,
    required String authMetaPath,
    String? packagePassword,
    String? packageDekHex,
    String? activeDbDekHex,
    String? autoBackupPath,
    Directory? tempRoot,
  }) async {
    if (packagePassword == null && packageDekHex == null) {
      throw const RestoreException(
        'Password atau kunci DEK paket wajib diisi untuk restore.',
      );
    }
    if (packageDekHex != null && !isValidDekHex(packageDekHex)) {
      throw const RestoreException('Kunci DEK paket tidak valid.');
    }
    if (activeDbDekHex != null && !isValidDekHex(activeDbDekHex)) {
      throw const RestoreException('Kunci DEK DB aktif tidak valid.');
    }
    if (packagePassword != null && packagePassword.isEmpty) {
      throw const RestoreException('Password paket tidak boleh kosong.');
    }

    final packageFile = File(packagePath);
    if (!await packageFile.exists()) {
      throw const RestoreException('Paket backup tidak ditemukan.');
    }
    final List<int> packageBytes;
    try {
      packageBytes = await packageFile.readAsBytes();
    } on FileSystemException {
      throw const RestoreException('Paket backup tidak dapat dibaca.');
    }

    final stagedFiles = <File>[];
    Directory? workspace;
    Uint8List? packageDek;
    Uint8List? activeDek;
    late BackupManifest manifest;
    String? autoBackup;
    try {
      final BackupPackageContents opened;
      try {
        opened = await codec.open(
          packageBytes: packageBytes,
          packagePassword: packagePassword,
          packageDekHex: packageDekHex,
          authMetaService: authMetaService,
        );
      } on RestoreException {
        rethrow;
      } on BackupKeyRequiredException {
        throw const RestoreException(
          'Password atau kunci DEK paket wajib diisi untuk restore.',
        );
      } on BackupException catch (error) {
        throw RestoreFormatException(error.message);
      }
      packageDek = opened.dek;
      manifest = opened.manifest;
      if (manifest.userVersion > currentSchemaVersion) {
        throw RestoreException(
          'Restore dibatalkan: versi skema backup (${manifest.userVersion}) '
          'lebih baru dari versi aplikasi ($currentSchemaVersion).',
        );
      }
      final snapshotBytes = opened.snapshotBytes;
      final packageDekHexValue = bytesToHex(packageDek);

      if (snapshotBytes.length != manifest.snapshotBytes) {
        throw const ManifestMismatchException('snapshot_bytes');
      }
      final actualHash = await sha256Hex(snapshotBytes);
      if (!constantTimeEqualsHex(actualHash, manifest.snapshotSha256)) {
        throw const ManifestMismatchException('snapshot_sha256');
      }

      workspace = await createBackupWorkspace(tempRoot);
      final separator = Platform.pathSeparator;
      final snapshotPath =
          '${workspace.path}$separator'
          'snapshot-${randomToken()}.db';
      await File(snapshotPath).writeAsBytes(snapshotBytes, flush: true);
      await _verifySnapshot(
        snapshotPath: snapshotPath,
        manifest: manifest,
        dekHex: packageDekHexValue,
      );

      final activeExists =
          await File(databasePath).exists() &&
          await File(databasePath).length() > 0;
      if (activeExists) {
        activeDek = await _resolveActiveDek(
          databasePath: databasePath,
          authMetaPath: authMetaPath,
          packageDek: packageDek,
          packageDekHex: packageDekHex,
          packagePassword: packagePassword,
          activeDbDekHex: activeDbDekHex,
        );
        final targetAutoBackup =
            autoBackupPath ??
            uniqueAutoBackupPath(databasePath, (clock ?? Clock()).nowUtc());
        if (File(targetAutoBackup).existsSync()) {
          throw const RestoreException(
            'File backup otomatis DB lama sudah ada.',
          );
        }
        await _backupActiveDatabase(
          databasePath: databasePath,
          dekHex: bytesToHex(activeDek),
          targetPath: targetAutoBackup,
        );
        autoBackup = targetAutoBackup;
      }

      final stagedDb = File('$databasePath.restore-new-${randomToken()}');
      stagedFiles.add(stagedDb);
      await stagedDb.parent.create(recursive: true);
      await stagedDb.writeAsBytes(snapshotBytes, flush: true);

      final stagedAuth = File('$authMetaPath.restore-new-${randomToken()}');
      stagedFiles.add(stagedAuth);
      await stagedAuth.parent.create(recursive: true);
      await stagedAuth.writeAsString(
        opened.header.authMeta.toJsonString(),
        flush: true,
      );

      await _commitSwap(
        databasePath: databasePath,
        authMetaPath: authMetaPath,
        stagedDb: stagedDb,
        stagedAuth: stagedAuth,
        manifest: manifest,
        dekHex: packageDekHexValue,
      );

      return RestoreResult(
        databasePath: databasePath,
        authMetaPath: authMetaPath,
        userVersion: manifest.userVersion,
        transactionCount: manifest.transactionCount,
        cipherVersion: manifest.cipherVersion,
        autoBackupPath: autoBackup,
      );
    } finally {
      zeroBytes(packageDek);
      zeroBytes(activeDek);
      for (final staged in stagedFiles) {
        try {
          if (await staged.exists()) {
            await staged.delete();
          }
        } on FileSystemException {
          // Pembersihan best-effort.
        }
      }
      if (workspace != null) {
        await deleteBackupWorkspace(workspace);
      }
    }
  }

  Future<Uint8List> _resolveActiveDek({
    required String databasePath,
    required String authMetaPath,
    required Uint8List packageDek,
    required String? packageDekHex,
    required String? packagePassword,
    required String? activeDbDekHex,
  }) async {
    if (activeDbDekHex != null) {
      return hexToBytes(activeDbDekHex);
    }
    if (packageDekHex != null) {
      return Uint8List.fromList(packageDek);
    }
    if (!await File(authMetaPath).exists()) {
      throw const RestoreException(
        'Kunci DB aktif diperlukan untuk backup otomatis DB lama.',
      );
    }
    try {
      final currentMeta = await loadAuthMeta(authMetaPath);
      return await authMetaService.unwrapDek(
        meta: currentMeta,
        slot: kSlotAdmin,
        secret: packagePassword!,
      );
    } on Object {
      throw const RestoreException(
        'Kunci DB aktif diperlukan untuk backup otomatis DB lama.',
      );
    }
  }

  Future<void> _verifySnapshot({
    required String snapshotPath,
    required BackupManifest manifest,
    required String dekHex,
  }) async {
    final Database db;
    try {
      db = openDb(snapshotPath, dekHex: dekHex);
    } on CoreException {
      throw const RestoreIntegrityException(
        'Snapshot tidak dapat dibuka dengan kunci paket.',
      );
    }
    try {
      _verifyOpenDatabase(db, manifest);
    } on RestoreException {
      rethrow;
    } on Object {
      throw const RestoreIntegrityException(
        'Verifikasi snapshot backup gagal.',
      );
    } finally {
      db.close();
    }
  }

  Future<void> _verifyActiveDatabase({
    required String databasePath,
    required BackupManifest manifest,
    required String dekHex,
  }) async {
    final Database db;
    try {
      db = openDb(databasePath, dekHex: dekHex);
    } on CoreException {
      throw const RestoreIntegrityException(
        'DB hasil restore tidak dapat dibuka kembali.',
      );
    }
    try {
      _verifyOpenDatabase(db, manifest);
    } on RestoreException {
      rethrow;
    } on Object {
      throw const RestoreIntegrityException(
        'Verifikasi DB hasil restore gagal.',
      );
    } finally {
      db.close();
    }
  }

  void _verifyOpenDatabase(Database db, BackupManifest manifest) {
    if (!isIntegrityCheckOk(db)) {
      throw const RestoreIntegrityException(
        'PRAGMA integrity_check tidak menghasilkan ok.',
      );
    }
    if (readUserVersion(db) != manifest.userVersion) {
      throw const ManifestMismatchException('user_version');
    }
    if (countTransactionRows(db) != manifest.transactionCount) {
      throw const ManifestMismatchException('transaction_count');
    }
    final cipherVersion = readCipherVersion(db);
    if (cipherVersion.isEmpty || cipherVersion != manifest.cipherVersion) {
      throw const ManifestMismatchException('cipher_version');
    }
    if (!isStockCacheConsistent(db)) {
      throw const RestoreIntegrityException(
        'Audit cache stok DB hasil restore tidak konsisten.',
      );
    }
    if (foreignKeyViolations(db).isNotEmpty) {
      throw const RestoreIntegrityException(
        'PRAGMA foreign_key_check DB hasil restore tidak kosong.',
      );
    }
  }

  Future<void> _backupActiveDatabase({
    required String databasePath,
    required String dekHex,
    required String targetPath,
  }) async {
    final Database db;
    try {
      db = openDb(databasePath, dekHex: dekHex);
    } on CoreException {
      throw const RestoreException(
        'DB aktif tidak dapat dibuka untuk backup otomatis.',
      );
    }
    try {
      try {
        checkpointWal(db);
        vacuumIntoFile(db, targetPath);
      } on Object {
        throw const RestoreException('Backup otomatis DB lama gagal dibuat.');
      }
    } finally {
      db.close();
    }

    final Database check;
    try {
      check = openDb(targetPath, dekHex: dekHex);
    } on CoreException {
      throw const RestoreException(
        'Backup otomatis DB lama tidak dapat diverifikasi.',
      );
    }
    try {
      if (!isIntegrityCheckOk(check)) {
        throw const RestoreException(
          'Backup otomatis DB lama rusak (integrity_check gagal).',
        );
      }
    } finally {
      check.close();
    }

    removeDbSidecars(targetPath);
  }

  Future<void> _commitSwap({
    required String databasePath,
    required String authMetaPath,
    required File stagedDb,
    required File stagedAuth,
    required BackupManifest manifest,
    required String dekHex,
  }) async {
    final dbTarget = File(databasePath);
    final authTarget = File(authMetaPath);
    final dbExisted = await dbTarget.exists();
    final authExisted = await authTarget.exists();
    final dbRollback = File('$databasePath.restore-old-${randomToken()}');
    final authRollback = File('$authMetaPath.restore-old-${randomToken()}');
    final movedSidecars = <String>[];
    var dbSwapped = false;
    var authSwapped = false;
    var committed = false;
    var dbRestored = true;
    var authRestored = true;
    var sidecarsRestored = true;

    try {
      if (dbExisted) {
        moveDbSidecars(databasePath, dbRollback.path, movedSidecars);
        removeDbSidecars(databasePath);
        await dbTarget.rename(dbRollback.path);
      }
      if (await File(databasePath).exists()) {
        throw const RestoreException('Target DB masih ada sebelum swap.');
      }
      await stagedDb.rename(databasePath);
      dbSwapped = true;

      if (authExisted) {
        await authTarget.rename(authRollback.path);
      }
      if (await File(authMetaPath).exists()) {
        throw const RestoreException(
          'Target auth_meta masih ada sebelum swap.',
        );
      }
      await stagedAuth.rename(authMetaPath);
      authSwapped = true;

      await _verifyActiveDatabase(
        databasePath: databasePath,
        manifest: manifest,
        dekHex: dekHex,
      );
      committed = true;
    } on Object catch (error) {
      if (authSwapped) {
        try {
          if (await authTarget.exists()) {
            await authTarget.delete();
          }
        } on FileSystemException {
          authRestored = false;
        }
      }
      if (authExisted) {
        try {
          if (await authRollback.exists()) {
            if (await authTarget.exists()) {
              await authTarget.delete();
            }
            await authRollback.rename(authMetaPath);
          }
        } on FileSystemException {
          authRestored = false;
        }
      }

      if (dbSwapped) {
        removeDbSidecars(databasePath);
        try {
          if (await dbTarget.exists()) {
            await dbTarget.delete();
          }
        } on FileSystemException {
          dbRestored = false;
        }
      }
      if (dbExisted) {
        try {
          if (await dbRollback.exists()) {
            if (await dbTarget.exists()) {
              await dbTarget.delete();
            }
            await dbRollback.rename(databasePath);
          }
        } on FileSystemException {
          dbRestored = false;
        }
      }
      // Sidecar hanya dipulihkan bila DB lama sudah berada lagi di path asli;
      // bila rename-balik DB gagal, sidecar dibiarkan bersama basis rollback
      // agar DB lama tetap lengkap.
      if (dbRestored && movedSidecars.isNotEmpty) {
        sidecarsRestored = restoreDbSidecars(
          movedSidecars,
          dbRollback.path,
          databasePath,
        );
      }

      if (!dbRestored || !authRestored || !sidecarsRestored) {
        throw const RestoreException(
          'Swap gagal dan berkas lama tidak dapat dikembalikan seluruhnya; '
          'salinan rollback dipertahankan di disk.',
        );
      }
      if (error is RestoreException) {
        rethrow;
      }
      throw const RestoreException(
        'Swap DB gagal; DB lama dikembalikan dan restore dibatalkan.',
      );
    } finally {
      // Hapus sisa rollback hanya bila swap sukses atau seluruh pemulihan
      // berhasil. Jika ada yang gagal, berkas rollback sengaja dipertahankan
      // agar data lama tidak hilang.
      if (committed || (dbRestored && authRestored && sidecarsRestored)) {
        try {
          if (await dbRollback.exists()) {
            await dbRollback.delete();
          }
        } on FileSystemException {
          // File rollback yang tersisa tidak memengaruhi DB aktif.
        }
        deleteDbSidecarsAt(dbRollback.path);
        try {
          if (await authRollback.exists()) {
            await authRollback.delete();
          }
        } on FileSystemException {
          // Sama seperti di atas.
        }
      }
    }
  }
}
