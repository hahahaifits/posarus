/// Migrasi skema v003: nomor HP pelanggan baku `628...` dan unik.
///
/// Norma lama (`docs/schema_v2.sql` v001) membiarkan `customers.phone` bebas
/// tanpa `UNIQUE`/`CHECK`. v003 membangun ulang tabel dengan pola
/// `docs/rules.md` §14 (buat tabel baru -> salin -> ganti nama) dan menambah
/// indeks unik parsial agar satu nomor hanya dimiliki satu pelanggan.
///
/// Normalisasi data lama dilakukan di Dart ([normalizeLegacyCustomerPhones])
/// karena aturan awalan (`0`/`8`/`62`) lebih jelas dibaca sebagai kode daripada
/// rantai `REPLACE` di SQL. Baris yang tidak valid dikosongkan (`NULL`), dan
/// bila beberapa baris menjadi nomor yang sama, baris dengan `rowid` terkecil
/// dipertahankan agar migrasi tidak pernah gagal karena data lama.
library;

import 'package:sqlite3/sqlite3.dart';

import '../../utils/phone_norm.dart';

/// Versi skema setelah v003 diterapkan di `PRAGMA user_version`.
const int v003Version = 3;

/// Tabel `customers` baru dengan `CHECK` format nomor HP.
const String v003CreateCustomersSql = r'''
CREATE TABLE customers__rebuild (
    id         TEXT    PRIMARY KEY NOT NULL,
    name       TEXT    NOT NULL,
    phone      TEXT,
    address    TEXT,
    notes      TEXT,
    is_active  INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
    created_at TEXT    NOT NULL,
    updated_at TEXT    NOT NULL,
    CHECK (
        phone IS NULL
        OR (
            length(phone) BETWEEN 10 AND 15
            AND phone GLOB '628*'
            AND phone NOT GLOB '*[^0-9]*'
        )
    )
) STRICT;
''';

/// Salinan data lama; urutan kolom sama dengan v001 sehingga `SELECT *` aman.
const String v003CopyCustomersSql = r'''
INSERT INTO customers__rebuild (
    id, name, phone, address, notes, is_active, created_at, updated_at
)
SELECT id, name, phone, address, notes, is_active, created_at, updated_at
FROM customers;
''';

/// Satu nomor HP hanya boleh dipakai satu pelanggan (aktif maupun nonaktif).
const String v003IndexSql = r'''
CREATE UNIQUE INDEX idx_customers_phone
    ON customers (phone)
    WHERE phone IS NOT NULL;
''';

/// Statement v003 sesuai urutan di `docs/schema_v2.sql`.
///
/// `DROP TABLE`/`RENAME` dijalankan `rebuildTable`; daftar ini dipakai tes
/// kontrak untuk membandingkan DDL dengan dokumen sumber.
const List<String> v003Statements = [
  v003CreateCustomersSql,
  v003CopyCustomersSql,
  'DROP TABLE customers;',
  'ALTER TABLE customers__rebuild RENAME TO customers;',
  v003IndexSql,
];

/// Menormalkan seluruh `customers.phone` sebelum data disalin ke tabel baru.
///
/// Nilai tidak valid atau duplikat diubah menjadi `NULL`; baris pertama
/// (`rowid` terkecil) yang mempertahankan nomor. Mengembalikan jumlah baris
/// yang dikosongkan agar migrasi bisa dicatat saat pengujian.
int normalizeLegacyCustomerPhones(Database db) {
  final rows = db.select(
    'SELECT rowid, phone FROM customers WHERE phone IS NOT NULL '
    'ORDER BY rowid',
  );
  final seen = <String>{};
  var cleared = 0;

  for (final row in rows) {
    final rowId = row['rowid'] as int;
    final raw = row['phone'] as String?;
    final normalized = normalizePhoneNumber(raw);

    if (normalized == null || !seen.add(normalized)) {
      db.execute('UPDATE customers SET phone = NULL WHERE rowid = ?', [rowId]);
      cleared++;
      continue;
    }
    if (normalized != raw) {
      db.execute('UPDATE customers SET phone = ? WHERE rowid = ?', [
        normalized,
        rowId,
      ]);
    }
  }
  return cleared;
}
