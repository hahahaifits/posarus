/// Operasi I/O dan SQL rendah-level untuk backup/restore.
///
/// SQL sengaja dikumpulkan di file ini. `docs/architecture.md` §8.1-8.2
/// menugaskan snapshot `VACUUM INTO ?`, `PRAGMA integrity_check`, checkpoint,
/// dan hitung transaksi ke lapisan `domain/backup`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:sqlite3/sqlite3.dart';

import 'backup_errors.dart';

/// Prefix direktori kerja sementara backup/restore.
const String kBackupWorkspacePrefix = 'posarus_backup_';

/// Membuat direktori kerja unik di [parent] atau sistem temp.
Future<Directory> createBackupWorkspace(Directory? parent) async {
  final base = parent ?? Directory.systemTemp;
  await base.create(recursive: true);
  return base.createTemp(kBackupWorkspacePrefix);
}

/// Menghapus direktori kerja beserta isinya tanpa melempar error pembersihan.
Future<void> deleteBackupWorkspace(Directory directory) async {
  try {
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  } on FileSystemException {
    // Pembersihan bersifat best-effort; error asli operasi tetap dilempar.
  }
}

/// Menulis [bytes] ke [path] melalui file temp, flush, lalu rename.
Future<void> writeBytesAtomically(String path, List<int> bytes) async {
  final target = File(path);
  await target.parent.create(recursive: true);
  final temp = File('${target.path}.tmp-${randomToken()}');
  var moved = false;
  try {
    await temp.writeAsBytes(bytes, flush: true);
    await replaceFile(temp, target);
    moved = true;
  } on FileSystemException {
    throw const BackupWriteException(
      'Gagal menulis file backup secara atomik ke tujuan.',
    );
  } finally {
    if (!moved) {
      await _deleteQuietly(temp);
    }
  }
}

/// Fungsi rename yang dipakai [replaceFile].
///
/// Dipisah agar tes dapat mensimulasikan kegagalan rename pada platform yang
/// menolak mengganti nama file terkunci.
typedef FileRenamer = Future<File> Function(File source, String newPath);

/// Rename bawaan untuk [replaceFile].
Future<File> defaultFileRenamer(File source, String newPath) =>
    source.rename(newPath);

/// Mengganti [target] dengan [source] memakai rename dan rollback sederhana.
///
/// Pada Windows rename ke target yang sudah ada bisa gagal; target lama
/// dipindahkan dulu ke file rollback dan dikembalikan bila rename kedua gagal.
///
/// File rollback hanya dihapus setelah swap baru sukses atau setelah file lama
/// berhasil dikembalikan ke [target]. Bila pemulihan gagal, file rollback
/// sengaja dibiarkan di disk agar data lama tidak hilang, dan exception yang
/// dilempar hanya memuat nama berkas rollback (tanpa path lengkap, DEK, atau
/// isi data).
Future<void> replaceFile(
  File source,
  File target, {
  FileRenamer renamer = defaultFileRenamer,
}) async {
  final rollback = File('${target.path}.old-${randomToken()}');
  var movedOld = false;
  var swapped = false;
  var restored = false;
  try {
    if (await target.exists()) {
      await renamer(target, rollback.path);
      movedOld = true;
    }
    await renamer(source, target.path);
    swapped = true;
  } on Object {
    if (movedOld && !await target.exists() && await rollback.exists()) {
      try {
        await renamer(rollback, target.path);
        restored = true;
      } on Object {
        // Pemulihan gagal: file rollback dibiarkan di disk.
      }
    }
    if (swapped || restored) {
      await _deleteQuietly(rollback);
    }
    if (movedOld && !swapped && !restored) {
      throw BackupException(
        'Gagal mengganti file tujuan dan file lama tidak dapat dikembalikan '
        'otomatis; salinan lama dipertahankan sebagai '
        '"${rollback.uri.pathSegments.last}".',
      );
    }
    rethrow;
  }
  if (swapped) {
    await _deleteQuietly(rollback);
  }
}

/// Menghapus file bila ada tanpa melempar error.
Future<void> _deleteQuietly(File file) async {
  try {
    if (await file.exists()) {
      await file.delete();
    }
  } on FileSystemException {
    // Best-effort.
  }
}

/// Menghapus file DB beserta sidecar WAL/SHM/journal.
void removeDbSidecars(String databasePath) {
  for (final suffix in const ['-wal', '-shm', '-journal']) {
    final sidecar = File('$databasePath$suffix');
    try {
      if (sidecar.existsSync()) {
        sidecar.deleteSync();
      }
    } on FileSystemException {
      // Sidecar yang terkunci akan membuat swap gagal secara aman.
    }
  }
}

/// Memindahkan sidecar `-wal`/`-shm`/`-journal` ke basis rollback unik.
///
/// Dipakai saat swap: WAL lama tidak boleh tertinggal di path DB aktif dan
/// ter-replay di atas snapshot yang baru. Setiap suffix yang berhasil dipindah
/// langsung dicatat ke [movedSidecars] milik pemanggil, sehingga pemanggil
/// tetap dapat memulihkannya bila pemindahan gagal di tengah jalan.
void moveDbSidecars(
  String databasePath,
  String destinationBasePath,
  List<String> movedSidecars,
) {
  for (final suffix in const ['-wal', '-shm', '-journal']) {
    final source = File('$databasePath$suffix');
    if (!source.existsSync()) continue;
    final destination = File('$destinationBasePath$suffix');
    if (destination.existsSync()) {
      throw const BackupException('File rollback sidecar sudah ada.');
    }
    try {
      source.renameSync(destination.path);
      movedSidecars.add(suffix);
    } on FileSystemException {
      throw const BackupException('Sidecar DB tidak dapat dipindahkan.');
    }
  }
}

/// Mengembalikan sidecar yang dipindah oleh [moveDbSidecars].
///
/// Mengembalikan `true` bila seluruh sidecar di [suffixes] sudah kembali ke
/// [databasePath] (atau tidak lagi ada di basis rollback).
bool restoreDbSidecars(
  List<String> suffixes,
  String rollbackBasePath,
  String databasePath,
) {
  var restored = true;
  for (final suffix in suffixes) {
    final source = File('$rollbackBasePath$suffix');
    if (!source.existsSync()) continue;
    final destination = File('$databasePath$suffix');
    try {
      if (destination.existsSync()) {
        destination.deleteSync();
      }
      source.renameSync(destination.path);
    } on FileSystemException {
      restored = false;
    }
  }
  return restored;
}

/// Menghapus sidecar yang dipindah ke basis rollback setelah swap sukses.
void deleteDbSidecarsAt(String basePath) {
  for (final suffix in const ['-wal', '-shm', '-journal']) {
    final sidecar = File('$basePath$suffix');
    try {
      if (sidecar.existsSync()) {
        sidecar.deleteSync();
      }
    } on FileSystemException {
      // Best-effort.
    }
  }
}

/// Menjalankan `PRAGMA wal_checkpoint(TRUNCATE)` sebelum backup DB lama.
void checkpointWal(Database db) {
  db.select('PRAGMA wal_checkpoint(TRUNCATE)');
}

/// Membuat snapshot konsisten ke [path] yang belum ada.
void vacuumIntoFile(Database db, String path) {
  if (!db.autocommit) {
    throw const BackupException(
      'Snapshot tidak bisa dibuat di dalam transaksi yang aktif.',
    );
  }
  if (File(path).existsSync()) {
    throw const BackupException('File tujuan snapshot sudah ada.');
  }
  db.execute('VACUUM INTO ?', [path]);
}

/// Menghitung jumlah baris `transactions`.
int countTransactionRows(Database db) {
  final rows = db.select(
    'SELECT COUNT(*) AS transaction_count FROM transactions',
  );
  return rows.first['transaction_count'] as int;
}

/// Membaca seluruh hasil `PRAGMA integrity_check`.
List<String> integrityCheckResults(Database db) {
  final rows = db.select('PRAGMA integrity_check');
  return [for (final row in rows) '${row.columnAt(0)}'];
}

/// True bila `PRAGMA integrity_check` menghasilkan tepat satu nilai `ok`.
bool isIntegrityCheckOk(Database db) {
  final results = integrityCheckResults(db);
  return results.length == 1 && results.first.trim().toLowerCase() == 'ok';
}

/// Menghitung SHA-256 [bytes] sebagai hex huruf kecil.
Future<String> sha256Hex(List<int> bytes) async {
  final hash = await Sha256().hash(bytes);
  return bytesToHex(hash.bytes);
}

/// Mengubah byte menjadi hex huruf kecil.
String bytesToHex(List<int> bytes) {
  final buffer = StringBuffer();
  for (final byte in bytes) {
    buffer.write(byte.toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

/// Mengubah hex menjadi byte; melempar [FormatException] bila ganjil/bukan hex.
Uint8List hexToBytes(String hex) {
  if (hex.length.isOdd) {
    throw const FormatException('Hex harus berjumlah genap.');
  }
  final result = Uint8List(hex.length ~/ 2);
  for (var index = 0; index < result.length; index++) {
    final value = int.tryParse(
      hex.substring(index * 2, index * 2 + 2),
      radix: 16,
    );
    if (value == null) {
      throw const FormatException('Hex memuat karakter tidak valid.');
    }
    result[index] = value;
  }
  return result;
}

/// Perbandingan constant-time untuk dua string hex/byte.
bool constantTimeEqualsHex(String left, String right) {
  final leftBytes = ascii.encode(left.toLowerCase());
  final rightBytes = ascii.encode(right.toLowerCase());
  var difference = leftBytes.length ^ rightBytes.length;
  final maxLength = leftBytes.length > rightBytes.length
      ? leftBytes.length
      : rightBytes.length;
  for (var index = 0; index < maxLength; index++) {
    final leftByte = index < leftBytes.length ? leftBytes[index] : 0;
    final rightByte = index < rightBytes.length ? rightBytes[index] : 0;
    difference |= leftByte ^ rightByte;
  }
  return difference == 0;
}

/// Membandingkan dua buffer byte secara constant-time.
bool constantTimeEqualsBytes(List<int> left, List<int> right) {
  var difference = left.length ^ right.length;
  final maxLength = left.length > right.length ? left.length : right.length;
  for (var index = 0; index < maxLength; index++) {
    final leftByte = index < left.length ? left[index] : 0;
    final rightByte = index < right.length ? right[index] : 0;
    difference |= leftByte ^ rightByte;
  }
  return difference == 0;
}

/// Token acak 8 byte hex untuk nama file temp/rollback.
String randomToken() {
  final random = Random.secure();
  return bytesToHex(List<int>.generate(8, (_) => random.nextInt(256)));
}

/// Mengosongkan buffer rahasia bila tersedia.
void zeroBytes(Uint8List? bytes) {
  bytes?.fillRange(0, bytes.length, 0);
}

/// Nama file unik untuk backup otomatis DB lama.
String uniqueAutoBackupPath(String databasePath, DateTime nowUtc) {
  final stamp = nowUtc
      .toUtc()
      .toIso8601String()
      .replaceAll(RegExp(r'[^0-9]'), '')
      .padRight(17, '0')
      .substring(0, 17);
  var candidate = '$databasePath.pre-restore-$stamp.db';
  var counter = 1;
  while (File(candidate).existsSync()) {
    candidate = '$databasePath.pre-restore-$stamp-${counter++}.db';
  }
  return candidate;
}
