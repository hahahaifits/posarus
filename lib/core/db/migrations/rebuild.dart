/// Helper migrasi pola "buat tabel baru -> salin -> ganti nama".
///
/// Lihat `docs/rules.md` §14: `foreign_keys = OFF` -> buat/salin -> ganti nama
/// -> `foreign_keys = ON` -> `PRAGMA foreign_key_check`. Pelanggaran FK harus
/// membatalkan seluruh rebuild (rollback), bukan meninggalkan data setengah jadi.
library;

import 'package:sqlite3/sqlite3.dart';

import '../../errors.dart';

/// Membaca seluruh baris `PRAGMA foreign_key_check`.
List<ForeignKeyViolation> foreignKeyViolations(Database db) {
  final rows = db.select('PRAGMA foreign_key_check');
  return [
    for (final row in rows)
      ForeignKeyViolation(
        table: '${row['table']}',
        rowId: row['rowid'] is int ? row['rowid'] as int : null,
        parentTable: '${row['parent']}',
        constraintIndex: row['fkid'] is int ? row['fkid'] as int : 0,
      ),
  ];
}

/// Rebuild [table] dengan [createTableSql] yang membuat tabel sementara
/// `"<table>__rebuild"`, lalu [copyDataSql] mengisi tabel sementara itu.
///
/// [statementsAfterRename] dipakai untuk membuat ulang indeks/trigger setelah
/// nama tabel sementara diganti menjadi [table].
///
/// [beforeCopy] dijalankan di dalam transaksi, setelah tabel sementara dibuat
/// dan sebelum data disalin (mis. normalisasi nilai lama).
///
/// [setUserVersion] menulis `PRAGMA user_version` di dalam transaksi yang sama
/// sehingga versi skema tidak pernah tertinggal dari DDL yang sudah diterapkan.
///
/// Wajib dipanggil di luar transaksi. `foreign_keys` selalu dipulihkan ke ON.
void rebuildTable(
  Database db, {
  required String table,
  required String createTableSql,
  required String copyDataSql,
  List<String> statementsAfterRename = const [],
  void Function(Database db)? beforeCopy,
  int? setUserVersion,
}) {
  if (!db.autocommit) {
    throw StateError('rebuildTable harus dipanggil di luar transaksi.');
  }

  final tempTable = '${table}__rebuild';
  db.execute('PRAGMA foreign_keys = OFF');
  if (_foreignKeys(db) != 0) {
    db.execute('PRAGMA foreign_keys = ON');
    throw StateError(
      'Gagal mematikan foreign_keys; pastikan tidak ada transaksi aktif.',
    );
  }

  try {
    db.execute('BEGIN IMMEDIATE');
    try {
      db.execute('DROP TABLE IF EXISTS "$tempTable"');
      db.execute(createTableSql);
      beforeCopy?.call(db);
      db.execute(copyDataSql);
      db.execute('DROP TABLE "$table"');
      db.execute('ALTER TABLE "$tempTable" RENAME TO "$table"');
      for (final statement in statementsAfterRename) {
        db.execute(statement);
      }
      if (setUserVersion != null) {
        db.userVersion = setUserVersion;
      }

      final violations = foreignKeyViolations(db);
      if (violations.isNotEmpty) {
        throw ForeignKeyViolationException(violations);
      }

      db.execute('COMMIT');
    } catch (_) {
      if (!db.autocommit) {
        try {
          db.execute('ROLLBACK');
        } catch (_) {
          // Error asli tetap dilempar ulang.
        }
      }
      rethrow;
    }
  } finally {
    db.execute('PRAGMA foreign_keys = ON');
  }

  if (_foreignKeys(db) != 1) {
    throw StateError('foreign_keys gagal dipulihkan ke ON setelah rebuild.');
  }
  final violations = foreignKeyViolations(db);
  if (violations.isNotEmpty) {
    throw ForeignKeyViolationException(violations);
  }
}

int _foreignKeys(Database db) {
  final rows = db.select('PRAGMA foreign_keys');
  if (rows.isEmpty) return -1;
  final value = rows.first.columnAt(0);
  return value is int ? value : int.tryParse('$value') ?? -1;
}
