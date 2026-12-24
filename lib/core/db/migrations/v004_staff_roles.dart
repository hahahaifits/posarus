/// Migrasi skema v004: peran staf 4 tingkat
/// (`owner`, `admin`, `warehouse`, `cashier`).
///
/// v001 hanya mengizinkan `admin`/`cashier`. v004 membangun ulang `staff_users`
/// dengan pola `docs/rules.md` §14 (buat tabel baru -> salin -> ganti nama).
/// Seluruh akun `admin` lama dipetakan menjadi `owner` (superset hak) dan akun
/// seed bernama `Admin` diganti menjadi `Pemilik`, tetapi hanya bila nama itu
/// belum dipakai agar `UNIQUE (name)` tidak pernah dilanggar.
///
/// `staff_users` direferensikan lima tabel lain (`stock_movements`,
/// `transactions` x2, `stock_transfers`, `audit_log` x2), sehingga rebuild
/// wajib lewat `rebuildTable` yang mematikan `foreign_keys` sementara dan
/// memeriksa `PRAGMA foreign_key_check` sebelum commit.
library;

/// Versi skema setelah v004 diterapkan di `PRAGMA user_version`.
const int v004Version = 4;

/// Tabel `staff_users` baru dengan `CHECK` empat role.
const String v004CreateStaffUsersSql = r'''
CREATE TABLE staff_users__rebuild (
    id              TEXT    PRIMARY KEY NOT NULL,
    name            TEXT    NOT NULL UNIQUE,
    role            TEXT    NOT NULL CHECK (role IN ('owner', 'admin', 'warehouse', 'cashier')),
    pin_hash        TEXT    NOT NULL,
    pin_salt        TEXT    NOT NULL,
    failed_attempts INTEGER NOT NULL DEFAULT 0 CHECK (failed_attempts >= 0),
    locked_until    TEXT,
    is_active       INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
    created_at      TEXT    NOT NULL,
    updated_at      TEXT    NOT NULL
) STRICT;
''';

/// Salinan data lama: `admin` -> `owner`, role lain tetap, dan nama seed
/// `Admin` -> `Pemilik` hanya bila `Pemilik` belum ada.
const String v004CopyStaffUsersSql = r'''
INSERT INTO staff_users__rebuild (
    id, name, role, pin_hash, pin_salt, failed_attempts,
    locked_until, is_active, created_at, updated_at
)
SELECT
    id,
    CASE
        WHEN name = 'Admin'
             AND NOT EXISTS (SELECT 1 FROM staff_users WHERE name = 'Pemilik')
        THEN 'Pemilik'
        ELSE name
    END,
    CASE role WHEN 'admin' THEN 'owner' ELSE role END,
    pin_hash, pin_salt, failed_attempts,
    locked_until, is_active, created_at, updated_at
FROM staff_users;
''';

/// Statement v004 sesuai urutan di `docs/schema_v2.sql`.
///
/// `DROP TABLE`/`RENAME` dijalankan `rebuildTable`; daftar ini dipakai tes
/// kontrak untuk membandingkan DDL dengan dokumen sumber.
const List<String> v004Statements = [
  v004CreateStaffUsersSql,
  v004CopyStaffUsersSql,
  'DROP TABLE staff_users;',
  'ALTER TABLE staff_users__rebuild RENAME TO staff_users;',
];
