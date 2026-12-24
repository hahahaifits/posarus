/// Membuka database SQLCipher dan helper transaksi.
///
/// Urutan PRAGMA per koneksi wajib: `key` (raw hex 32 byte) ->
/// `foreign_keys = ON` -> `journal_mode = WAL`. Lihat `docs/rules.md` §15.
library;

import 'package:sqlite3/sqlite3.dart';

import '../errors.dart';

/// Pola kunci DEK: tepat 64 karakter hex (32 byte).
final RegExp _dekHexPattern = RegExp(r'^[0-9a-fA-F]{64}$');

/// True bila [dekHex] berbentuk tepat 64 karakter hex.
bool isValidDekHex(String dekHex) => _dekHexPattern.hasMatch(dekHex);

void _requireValidDekHex(String dekHex) {
  if (!isValidDekHex(dekHex)) {
    throw const InvalidDatabaseKeyException();
  }
}

/// Membuka [path] dengan kunci DEK [dekHex] (64 karakter hex).
///
/// Langkah:
/// 1. validasi format kunci (tanpa mencetak kunci di pesan error),
/// 2. `PRAGMA key = "x'<64 hex>'"`,
/// 3. verifikasi `PRAGMA cipher_version` non-kosong (anti-fallback),
/// 4. `PRAGMA foreign_keys = ON`,
/// 5. `PRAGMA journal_mode = WAL`,
/// 6. verifikasi kunci dengan membaca `sqlite_master` (kunci salah ->
///    `SQLITE_NOTADB`).
///
/// Bila salah satu langkah gagal, koneksi ditutup lagi sebelum exception
/// dilempar. Tidak ada fallback ke SQLite biasa.
Database openDb(String path, {required String dekHex}) {
  _requireValidDekHex(dekHex);

  final db = sqlite3.open(path);
  var keepOpen = false;
  try {
    // 2. key harus lebih dulu, sebelum pragma lain yang menyentuh file.
    try {
      db.execute('PRAGMA key = "x\'$dekHex\'"');
    } catch (_) {
      // Jangan teruskan exception asli: pesan SQL dapat memuat DEK.
      throw const DatabaseException('Gagal menerapkan kunci database.');
    }

    // cipher_version sengaja dicek antara key dan WAL agar file DB tidak
    // disentuh jika SQLCipher tidak aktif.
    final String cipherVersion;
    try {
      cipherVersion = readCipherVersion(db);
    } catch (_) {
      throw const SqlCipherUnavailableException();
    }
    if (cipherVersion.isEmpty) {
      throw const SqlCipherUnavailableException();
    }

    // 3. foreign key per koneksi.
    db.execute('PRAGMA foreign_keys = ON');
    if (_pragmaInt(db, 'foreign_keys') != 1) {
      throw const DatabaseException('PRAGMA foreign_keys = ON tidak berlaku.');
    }

    // 4. WAL setelah key + foreign key.
    final journalMode = _pragmaText(db, 'journal_mode = WAL').toLowerCase();
    if (journalMode != 'wal') {
      throw DatabaseException(
        'PRAGMA journal_mode = WAL gagal (hasil: "$journalMode").',
      );
    }

    // 6. Sentuh file untuk memvalidasi kunci. Kunci salah -> SQLITE_NOTADB.
    db.select('SELECT count(*) FROM sqlite_master');

    keepOpen = true;
    return db;
  } finally {
    if (!keepOpen) {
      db.close();
    }
  }
}

/// Helper atomisitas: jalankan [action] dalam satu transaksi tulis.
///
/// - Sukses -> `COMMIT`, hasil [action] dikembalikan.
/// - Error -> `ROLLBACK` lalu error asli dilempar ulang.
/// - Tidak boleh dipanggil saat sudah berada di dalam transaksi.
extension DatabaseTransactions on Database {
  T inTransaction<T>(T Function() action) {
    if (!autocommit) {
      throw StateError('inTransaction dipanggil saat transaksi lain aktif.');
    }
    execute('BEGIN IMMEDIATE');
    try {
      final result = action();
      execute('COMMIT');
      return result;
    } catch (_) {
      if (!autocommit) {
        try {
          execute('ROLLBACK');
        } catch (_) {
          // ROLLBACK gagal (mis. transaksi sudah dibatalkan SQLite). Error asli
          // tetap yang dilempar ulang di bawah.
        }
      }
      rethrow;
    }
  }

  /// Sama seperti [inTransaction], tetapi untuk badan transaksi `async`
  /// (mis. perhitungan hash payload di tengah transaksi).
  ///
  /// - Sukses -> `COMMIT`, hasil [action] dikembalikan.
  /// - Error -> `ROLLBACK` lalu error asli dilempar ulang.
  /// - Tidak boleh dipanggil saat sudah berada di dalam transaksi.
  Future<T> inAsyncTransaction<T>(Future<T> Function() action) async {
    if (!autocommit) {
      throw StateError('inAsyncTransaction dipanggil saat transaksi aktif.');
    }
    execute('BEGIN IMMEDIATE');
    try {
      final result = await action();
      execute('COMMIT');
      return result;
    } catch (_) {
      if (!autocommit) {
        try {
          execute('ROLLBACK');
        } catch (_) {
          // ROLLBACK gagal (mis. transaksi sudah dibatalkan SQLite). Error asli
          // tetap yang dilempar ulang di bawah.
        }
      }
      rethrow;
    }
  }
}

/// Membaca `PRAGMA cipher_version` pada koneksi [db]; string kosong bila kosong.
String readCipherVersion(Database db) {
  final rows = db.select('PRAGMA cipher_version');
  if (rows.isEmpty) return '';
  final value = rows.first.columnAt(0);
  return value == null ? '' : '$value'.trim();
}

/// Membaca `PRAGMA user_version` pada koneksi [db].
int readUserVersion(Database db) => db.userVersion;

int _pragmaInt(Database db, String pragma) {
  final rows = db.select('PRAGMA $pragma');
  if (rows.isEmpty) return -1;
  final value = rows.first.columnAt(0);
  return value is int ? value : int.tryParse('$value') ?? -1;
}

String _pragmaText(Database db, String pragma) {
  final rows = db.select('PRAGMA $pragma');
  if (rows.isEmpty) return '';
  final value = rows.first.columnAt(0);
  return value == null ? '' : '$value';
}
