/// Migrasi skema v006: hapus permanen staf & perangkat (soft delete).
///
/// Hard delete tidak mungkin karena `staff_users` dan `paired_devices` dirujuk
/// banyak tabel dengan `ON DELETE RESTRICT`. Karena itu penghapusan dilakukan
/// dengan mengisi `deleted_at` sekali (satu arah `NULL` -> nilai):
///
/// - Baris tetap ada sebagai riwayat; nama staf dan kode perangkat masih
///   terbaca di struk/laporan lama.
/// - UUID tidak boleh dipakai ulang: baris yang sudah dihapus tidak pernah
///   dikembalikan (`deleted_at` dikunci trigger).
/// - `staff_users.name` hanya unik untuk baris hidup, sehingga nama orang baru
///   tidak tertahan nama staf lama. `paired_devices.device_code` tetap unik
///   global agar kode di riwayat tidak ambigu.
/// - Perangkat hanya boleh dihapus bila sudah dicabut (`revoked_at`) atau belum
///   pernah terpasang (`sign_public_key IS NULL`), supaya paket yang belum
///   dikirim tidak hilang diam-diam.
///
/// Kedua tabel dibangun ulang dengan pola `docs/rules.md` §14 karena `UNIQUE`
/// inline `staff_users.name` harus menjadi indeks parsial.
library;

/// Versi skema setelah v006 diterapkan di `PRAGMA user_version`.
const int v006Version = 6;

/// `staff_users` dengan `deleted_at`; `name` unik hanya untuk baris hidup.
const String v006CreateStaffUsersSql = r'''
CREATE TABLE staff_users__rebuild (
    id              TEXT    PRIMARY KEY NOT NULL,
    name            TEXT    NOT NULL,
    role            TEXT    NOT NULL CHECK (role IN ('owner', 'admin', 'warehouse', 'cashier')),
    pin_hash        TEXT    NOT NULL,
    pin_salt        TEXT    NOT NULL,
    failed_attempts INTEGER NOT NULL DEFAULT 0 CHECK (failed_attempts >= 0),
    locked_until    TEXT,
    is_active       INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
    deleted_at      TEXT,
    created_at      TEXT    NOT NULL,
    updated_at      TEXT    NOT NULL,
    CHECK (deleted_at IS NULL OR is_active = 0)
) STRICT;
''';

/// Salinan staf lama; semua baris dianggap belum pernah dihapus.
const String v006CopyStaffUsersSql = r'''
INSERT INTO staff_users__rebuild (
    id, name, role, pin_hash, pin_salt, failed_attempts,
    locked_until, is_active, deleted_at, created_at, updated_at
)
SELECT
    id, name, role, pin_hash, pin_salt, failed_attempts,
    locked_until, is_active, NULL, created_at, updated_at
FROM staff_users;
''';

/// Nama staf unik hanya di antara staf hidup.
const String v006CreateStaffUsersLiveNameIndexSql = r'''
CREATE UNIQUE INDEX idx_staff_users_live_name
    ON staff_users (name)
    WHERE deleted_at IS NULL;
''';

/// Staf tidak boleh dibuang fisik: riwayat transaksi/audit tetap menunjuk UUID.
const String v006CreateStaffUsersRejectDeleteSql = r'''
CREATE TRIGGER trg_staff_users_reject_delete
BEFORE DELETE ON staff_users
BEGIN
    SELECT RAISE(ABORT, 'staff_users: hapus fisik ditolak, pakai deleted_at');
END;
''';

/// `deleted_at` staf hanya boleh diisi sekali (`NULL` -> nilai).
const String v006CreateStaffUsersDeletedAtOnceSql = r'''
CREATE TRIGGER trg_staff_users_deleted_at_once
BEFORE UPDATE OF deleted_at ON staff_users
WHEN OLD.deleted_at IS NOT NULL AND NEW.deleted_at IS NOT OLD.deleted_at
BEGIN
    SELECT RAISE(ABORT, 'staff_users: deleted_at dikunci');
END;
''';

/// `paired_devices` dengan `deleted_at`; identitas lain tetap dikunci.
const String v006CreatePairedDevicesSql = r'''
CREATE TABLE paired_devices__rebuild (
    id               TEXT    PRIMARY KEY NOT NULL,
    device_code      TEXT    NOT NULL UNIQUE
                     CHECK (length(device_code) = 4
                            AND device_code NOT GLOB '*[^0-9A-Za-z]*'),
    label            TEXT,
    allowed_role     TEXT    NOT NULL
                     CHECK (allowed_role IN ('cashier', 'warehouse')),
    warehouse_id     TEXT    NOT NULL REFERENCES warehouses (id) ON DELETE RESTRICT,
    sign_algo        TEXT    NOT NULL DEFAULT 'ed25519'
                     CHECK (sign_algo = 'ed25519'),
    sign_public_key  TEXT    CHECK (sign_public_key IS NULL
                                    OR (length(sign_public_key) = 64
                                        AND sign_public_key NOT GLOB '*[^0-9a-f]*')),
    pairing_secret   TEXT    NOT NULL
                     CHECK (length(pairing_secret) = 64
                            AND pairing_secret NOT GLOB '*[^0-9a-f]*'),
    paired_at        TEXT,
    revoked_at       TEXT,
    deleted_at       TEXT,
    last_event_at    TEXT,
    created_at       TEXT    NOT NULL,
    updated_at       TEXT    NOT NULL,
    CHECK ((sign_public_key IS NULL) = (paired_at IS NULL)),
    CHECK (deleted_at IS NULL
           OR revoked_at IS NOT NULL
           OR sign_public_key IS NULL)
) STRICT;
''';

/// Salinan perangkat lama; semua baris dianggap belum pernah dihapus.
const String v006CopyPairedDevicesSql = r'''
INSERT INTO paired_devices__rebuild (
    id, device_code, label, allowed_role, warehouse_id, sign_algo,
    sign_public_key, pairing_secret, paired_at, revoked_at, deleted_at,
    last_event_at, created_at, updated_at
)
SELECT
    id, device_code, label, allowed_role, warehouse_id, sign_algo,
    sign_public_key, pairing_secret, paired_at, revoked_at, NULL,
    last_event_at, created_at, updated_at
FROM paired_devices;
''';

/// Identitas perangkat dikunci; `deleted_at` hanya boleh diisi sekali.
const String v006CreatePairedDevicesRestrictUpdateSql = r'''
CREATE TRIGGER trg_paired_devices_restrict_update
BEFORE UPDATE ON paired_devices
BEGIN
    SELECT RAISE(ABORT, 'paired_devices: identitas perangkat dikunci')
    WHERE NEW.id IS NOT OLD.id
       OR NEW.device_code IS NOT OLD.device_code
       OR NEW.label IS NOT OLD.label
       OR NEW.allowed_role IS NOT OLD.allowed_role
       OR NEW.warehouse_id IS NOT OLD.warehouse_id
       OR NEW.sign_algo IS NOT OLD.sign_algo
       OR NEW.pairing_secret IS NOT OLD.pairing_secret
       OR NEW.created_at IS NOT OLD.created_at
       OR (OLD.sign_public_key IS NOT NULL
           AND NEW.sign_public_key IS NOT OLD.sign_public_key)
       OR (OLD.paired_at IS NOT NULL AND NEW.paired_at IS NOT OLD.paired_at)
       OR (OLD.revoked_at IS NOT NULL
           AND NEW.revoked_at IS NOT OLD.revoked_at)
       OR (OLD.deleted_at IS NOT NULL
           AND NEW.deleted_at IS NOT OLD.deleted_at);
END;
''';

/// Perangkat tidak boleh dibuang fisik: `staging_*`/`applied_events` merujuknya.
const String v006CreatePairedDevicesRejectDeleteSql = r'''
CREATE TRIGGER trg_paired_devices_reject_delete
BEFORE DELETE ON paired_devices
BEGIN
    SELECT RAISE(ABORT, 'paired_devices: hapus fisik ditolak, pakai deleted_at');
END;
''';

/// Statement v006 sesuai urutan di `docs/schema_v2.sql`.
///
/// Dipakai `schema_contract_test` untuk membandingkan DDL dengan dokumen
/// sumber; `rebuildTable` menjalankan bagian create/copy/rename sendiri.
const List<String> v006Statements = [
  v006CreateStaffUsersSql,
  v006CopyStaffUsersSql,
  'DROP TABLE staff_users;',
  'ALTER TABLE staff_users__rebuild RENAME TO staff_users;',
  v006CreateStaffUsersLiveNameIndexSql,
  v006CreateStaffUsersRejectDeleteSql,
  v006CreateStaffUsersDeletedAtOnceSql,
  v006CreatePairedDevicesSql,
  v006CopyPairedDevicesSql,
  'DROP TABLE paired_devices;',
  'ALTER TABLE paired_devices__rebuild RENAME TO paired_devices;',
  v006CreatePairedDevicesRestrictUpdateSql,
  v006CreatePairedDevicesRejectDeleteSql,
];
