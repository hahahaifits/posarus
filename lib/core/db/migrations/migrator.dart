/// Migrasi skema bernomor berbasis `PRAGMA user_version`.
library;

import 'package:sqlite3/sqlite3.dart';

import '../../errors.dart';
import '../database.dart';
import 'rebuild.dart';
import 'v001_init.dart';
import 'v002_product_price.dart';
import 'v003_customer_phone.dart';

/// Versi skema terbaru yang dikenal aplikasi ini.
const int currentSchemaVersion = v003Version;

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
