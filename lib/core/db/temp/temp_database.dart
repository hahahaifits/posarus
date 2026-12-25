/// Membuka/menyiapkan berkas DB temp `C&W` dengan SQLCipher.
///
/// Kunci berasal dari pemanggil: berkas temp punya DEK lokal sendiri dan
/// **tidak pernah** memakai DEK DB Utama. Manajemen kunci (Keystore/password
/// perangkat) berada di `lib/domain/`; lapisan ini murni DB.
library;

import 'package:sqlite3/sqlite3.dart';

import '../database.dart';
import '../migrations/rebuild.dart' show foreignKeyViolations;
import '../../errors.dart';
import 'temp_schema.dart';

/// Membuka berkas temp [path] dengan DEK [dekHex] lalu memigrasikan skema.
///
/// Bila berkas baru, skema temp v1 dibuat dan `user_version` di-set. Bila berkas
/// lebih baru dari aplikasi, migrasi ditolak (jangan turunkan versi).
Database openTemporaryDb(String path, {required String dekHex}) {
  final db = openDb(path, dekHex: dekHex);
  var keepOpen = false;
  try {
    migrateTemporaryDb(db);
    keepOpen = true;
    return db;
  } finally {
    if (!keepOpen) {
      db.close();
    }
  }
}

/// Menaikkan `PRAGMA user_version` berkas temp ke [kTemporarySchemaVersion].
///
/// Idempoten. Hanya versi 0 (berkas baru) yang diterima saat ini; berkas temp
/// belum punya migrasi bertahap karena belum dirilis.
void migrateTemporaryDb(Database db) {
  final from = db.userVersion;
  if (from > kTemporarySchemaVersion) {
    throw MigrationException(
      'user_version berkas temp $from lebih baru dari versi aplikasi '
      '$kTemporarySchemaVersion; tolak downgrade.',
    );
  }
  if (from == kTemporarySchemaVersion) {
    return;
  }
  if (from != 0 && from != 1) {
    throw MigrationException('Versi berkas temp tidak dikenal: $from.');
  }

  db.inTransaction(() {
    if (from == 0) {
      for (final statement in temporarySchemaV1Statements) {
        db.execute(statement);
      }
    }
    for (final statement in temporarySchemaV2Statements) {
      db.execute(statement);
    }
    db.userVersion = kTemporarySchemaVersion;

    final violations = foreignKeyViolations(db);
    if (violations.isNotEmpty) {
      throw ForeignKeyViolationException(violations);
    }
  });

  if (db.userVersion != kTemporarySchemaVersion) {
    throw MigrationException(
      'Skema temp selesai tetapi user_version = ${db.userVersion} '
      '(diharapkan $kTemporarySchemaVersion).',
    );
  }
}

/// Membaca satu nilai `local_settings`; `null` bila belum ada.
String? readTemporarySetting(Database db, String key) {
  final rows = db.select(
    'SELECT value FROM local_settings WHERE "key" = ?',
    [key],
  );
  return rows.isEmpty ? null : rows.first['value'] as String;
}

/// Menulis satu nilai `local_settings` (upsert).
void writeTemporarySetting(
  Database db, {
  required String key,
  required String value,
  required String updatedAt,
}) {
  db.execute(
    'INSERT INTO local_settings (id, "key", value, updated_at) '
    'VALUES (?, ?, ?, ?) ON CONFLICT ("key") DO UPDATE SET '
    'value = excluded.value, updated_at = excluded.updated_at',
    ['local-setting-$key', key, value, updatedAt],
  );
}

/// Menghapus satu nilai `local_settings` bila ada.
void deleteTemporarySetting(Database db, {required String key}) {
  db.execute('DELETE FROM local_settings WHERE "key" = ?', [key]);
}

/// Satu staf resmi dari undangan pairing untuk disemai ke `local_staff`.
final class TemporaryStaffSeed {
  const TemporaryStaffSeed({
    required this.id,
    required this.name,
    required this.role,
  });

  final String id;
  final String name;
  final String role;
}

/// Menyemai roster staf resmi `O&A` ke `local_staff` tanpa PIN pribadi.
///
/// Staf yang sudah ada **tidak** kehilangan PIN pribadinya; hanya nama/peran
/// yang disegarkan dan baris diaktifkan kembali. PIN pribadi dibuat staf di
/// perangkat lewat alur "buat PIN pribadi" (ADR `0006` §10).
void seedTemporaryStaff(
  Database db, {
  required List<TemporaryStaffSeed> staff,
  required String updatedAt,
}) {
  for (final member in staff) {
    db.execute(
      'INSERT INTO local_staff (id, name, role, pin_hash, pin_salt, '
      'kdf_iterations, failed_attempts, locked_until, is_active, '
      'created_at, updated_at) '
      "VALUES (?, ?, ?, '', '', 25000, 0, NULL, 1, ?, ?) "
      'ON CONFLICT (id) DO UPDATE SET name = excluded.name, '
      'role = excluded.role, is_active = 1, updated_at = excluded.updated_at',
      [member.id, member.name, member.role, updatedAt, updatedAt],
    );
  }
}
