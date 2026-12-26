/// Migrasi skema bernomor berbasis `PRAGMA user_version`.
library;

import 'package:sqlite3/sqlite3.dart';

import '../../errors.dart';
import '../database.dart';
import 'rebuild.dart';
import 'v001_init.dart';
import 'v002_product_price.dart';
import 'v003_customer_phone.dart';
import 'v004_staff_roles.dart';
import 'v005_sync_staging.dart';
import 'v006_soft_delete.dart';
import 'v007_purchases.dart';
import 'v008_buy_price_and_draft.dart';

/// Versi skema terbaru yang dikenal aplikasi ini.
const int currentSchemaVersion = v008Version;

/// Menaikkan `PRAGMA user_version` dari versi saat ini ke
/// [currentSchemaVersion].
///
/// Idempoten: memanggil ulang saat versi sudah terbaru tidak melakukan apa pun.
/// Bila DB lebih baru dari aplikasi, migrasi ditolak (jangan menurunkan versi).
void migrate(Database db) {
  final from = db.userVersion;
  if (from > currentSchemaVersion) {
    throw MigrationException(
      'user_version $from lebih baru dari versi aplikasi '
      '$currentSchemaVersion; tolak downgrade.',
    );
  }
  if (from == currentSchemaVersion) {
    return;
  }
  if (from < 0) {
    throw MigrationException('user_version tidak valid: $from.');
  }

  if (from < v001Version) {
    _apply(db, v001Version, v001Statements);
  }
  if (from < v002Version) {
    _apply(db, v002Version, v002Statements);
  }
  if (from < v003Version) {
    // Rebuild butuh `PRAGMA foreign_keys = OFF` di luar transaksi, jadi tidak
    // memakai `_apply`. `setUserVersion` menjaga versi dan DDL tetap atomik.
    rebuildTable(
      db,
      table: 'customers',
      createTableSql: v003CreateCustomersSql,
      copyDataSql: v003CopyCustomersSql,
      statementsAfterRename: const [v003IndexSql],
      beforeCopy: normalizeLegacyCustomerPhones,
      setUserVersion: v003Version,
    );
  }
  if (from < v004Version) {
    // `staff_users` direferensikan lima FK; pola rebuild yang sama dipakai agar
    // `PRAGMA foreign_key_check` membatalkan seluruh migrasi bila data rusak.
    rebuildTable(
      db,
      table: 'staff_users',
      createTableSql: v004CreateStaffUsersSql,
      copyDataSql: v004CopyStaffUsersSql,
      setUserVersion: v004Version,
    );
  }
  if (from < v005Version) {
    // Lapisan karantina: tabel baru tanpa menyentuh data lama.
    _apply(db, v005Version, v005Statements);
  }
  if (from < v006Version) {
    // Hapus permanen staf/perangkat: tambah `deleted_at` lewat rebuild karena
    // `staff_users.name` harus menjadi indeks unik parsial.
    rebuildTable(
      db,
      table: 'staff_users',
      createTableSql: v006CreateStaffUsersSql,
      copyDataSql: v006CopyStaffUsersSql,
      statementsAfterRename: const [
        v006CreateStaffUsersLiveNameIndexSql,
        v006CreateStaffUsersRejectDeleteSql,
        v006CreateStaffUsersDeletedAtOnceSql,
      ],
      setUserVersion: v006Version,
    );
    rebuildTable(
      db,
      table: 'paired_devices',
      createTableSql: v006CreatePairedDevicesSql,
      copyDataSql: v006CopyPairedDevicesSql,
      statementsAfterRename: const [
        v006CreatePairedDevicesRestrictUpdateSql,
        v006CreatePairedDevicesRejectDeleteSql,
      ],
    );
  }

  if (from < v007Version) {
    // Batch pembelian + snapshot pemasok di karantina. `staging_events`
    // dibangun ulang agar kolom `supplier_name` ikut; tabel baru dibuat di
    // transaksi yang sama supaya versi skema tidak tertinggal dari DDL.
    rebuildTable(
      db,
      table: 'staging_events',
      createTableSql: v007CreateStagingEventsSql,
      copyDataSql: v007CopyStagingEventsSql,
      beforeCopy: (db) {
        for (final statement in v007Statements.take(10)) {
          db.execute(statement);
        }
      },
      statementsAfterRename: const [
        v007CreateStagingEventsIndexSql,
        v007CreateStagingEventsRejectDeleteSql,
      ],
      setUserVersion: v007Version,
    );
  }

  if (from < v008Version) {
    // Kolom opsional + tabel draf restok; tidak mengubah data lama.
    _apply(db, v008Version, v008Statements);
  }

  if (db.userVersion != currentSchemaVersion) {
    throw MigrationException(
      'Migrasi selesai tetapi user_version = ${db.userVersion} '
      '(diharapkan $currentSchemaVersion).',
    );
  }
}

void _apply(Database db, int version, List<String> statements) {
  db.inTransaction(() {
    for (final statement in statements) {
      db.execute(statement);
    }
    db.userVersion = version;

    final violations = foreignKeyViolations(db);
    if (violations.isNotEmpty) {
      throw ForeignKeyViolationException(violations);
    }
  });
}
