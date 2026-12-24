/// Migrasi skema v005: lapisan karantina Track Pemisahan 2 Aplikasi (ADR 0006).
///
/// Perangkat `C&W` tidak pernah menulis langsung ke `products`,
/// `stock_movements`, atau `transactions`. Paket sync masuk ke `staging_*`,
/// lalu Batch Closing menulis master + buku besar dalam satu DB transaction.
/// Tabel baru: `paired_devices`, `batch_closings`, `staging_events`,
/// `staging_event_lines`, `staging_products`, `staging_product_units`,
/// `temp_entity_aliases`, `applied_events`.
///
/// Seluruh tabel `STRICT` dengan uang/qty `INTEGER`. Trigger di daftar ini
/// menjaga `applied_events`/`temp_entity_aliases` append-only, menolak
/// `DELETE` pada `staging_events`, dan mengunci identitas `paired_devices`.
/// Daftar statement ini dipakai `schema_contract_test` untuk dibandingkan
/// dengan `docs/schema_v2.sql`, jadi urutannya wajib sama.
library;

/// Versi skema setelah v005 diterapkan di `PRAGMA user_version`.
const int v005Version = 5;

/// Perangkat `C&W` yang dipasangkan ke DB Utama.
///
/// `sign_public_key` dan `paired_at` boleh `NULL` saat `PSRPAIR1` dibuat dan
/// baru diisi setelah `PSRPAIR2` diimpor. Nilai hex wajib huruf kecil.
const String v005CreatePairedDevicesSql = r'''
CREATE TABLE paired_devices (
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
    last_event_at    TEXT,
    created_at       TEXT    NOT NULL,
    updated_at       TEXT    NOT NULL,
    CHECK ((sign_public_key IS NULL) = (paired_at IS NULL))
) STRICT;
''';

/// Satu putaran Tutup Buku untuk satu hari kerja.
const String v005CreateBatchClosingsSql = r'''
CREATE TABLE batch_closings (
    id            TEXT    PRIMARY KEY NOT NULL,
    business_date TEXT    NOT NULL
                  CHECK (business_date GLOB
                         '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'),
    status        TEXT    NOT NULL DEFAULT 'open'
                  CHECK (status IN ('open', 'applied', 'rejected')),
    opened_by     TEXT    REFERENCES staff_users (id) ON DELETE RESTRICT,
    approved_by   TEXT    REFERENCES staff_users (id) ON DELETE RESTRICT,
    applied_at    TEXT,
    event_count   INTEGER NOT NULL DEFAULT 0 CHECK (event_count >= 0),
    device_count  INTEGER NOT NULL DEFAULT 0 CHECK (device_count >= 0),
    note          TEXT,
    created_at    TEXT    NOT NULL,
    updated_at    TEXT    NOT NULL,
    CHECK (status <> 'applied'
           OR (approved_by IS NOT NULL AND applied_at IS NOT NULL))
) STRICT;
''';

/// Peristiwa mentah dari perangkat, satu baris per event (header nota).
const String v005CreateStagingEventsSql = r'''
CREATE TABLE staging_events (
    event_id        TEXT    PRIMARY KEY NOT NULL,
    device_id       TEXT    NOT NULL REFERENCES paired_devices (id) ON DELETE RESTRICT,
    event_type      TEXT    NOT NULL
                    CHECK (event_type IN ('sale', 'purchase', 'void_sale',
                                          'adjustment', 'transfer')),
    business_date   TEXT    NOT NULL
                    CHECK (business_date GLOB
                           '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'),
    created_at      TEXT    NOT NULL,
    received_at     TEXT    NOT NULL,
    warehouse_id    TEXT    NOT NULL REFERENCES warehouses (id) ON DELETE RESTRICT,
    counterparty_warehouse_id TEXT
                    REFERENCES warehouses (id) ON DELETE RESTRICT,
    staff_id        TEXT    REFERENCES staff_users (id) ON DELETE RESTRICT,
    invoice_number  TEXT,
    payment_method  TEXT    CHECK (payment_method IS NULL
                                 OR payment_method IN ('cash', 'qris', 'transfer')),
    total_amount    INTEGER CHECK (total_amount IS NULL OR total_amount >= 0),
    paid_amount     INTEGER CHECK (paid_amount IS NULL OR paid_amount >= 0),
    change_amount   INTEGER CHECK (change_amount IS NULL OR change_amount >= 0),
    total_bayar     INTEGER CHECK (total_bayar IS NULL OR total_bayar >= 0),
    void_ref_id     TEXT,
    reason          TEXT,
    closing_id      TEXT    REFERENCES batch_closings (id) ON DELETE RESTRICT,
    status          TEXT    NOT NULL DEFAULT 'staged'
                    CHECK (status IN ('staged', 'approved', 'applied',
                                      'rejected', 'quarantined')),
    replay_seq      INTEGER CHECK (replay_seq IS NULL OR replay_seq >= 1),
    payload_sha256  TEXT    NOT NULL CHECK (length(payload_sha256) = 64),
    reject_reason   TEXT,
    CHECK (event_type <> 'sale'
           OR (invoice_number IS NOT NULL AND staff_id IS NOT NULL
               AND payment_method IS NOT NULL AND total_amount IS NOT NULL
               AND paid_amount IS NOT NULL AND change_amount IS NOT NULL
               AND paid_amount = total_amount + change_amount)),
    CHECK (event_type <> 'purchase' OR total_bayar IS NOT NULL),
    CHECK (event_type <> 'void_sale' OR void_ref_id IS NOT NULL),
    CHECK (event_type <> 'adjustment' OR NULLIF(trim(reason), '') IS NOT NULL),
    CHECK (event_type <> 'transfer'
           OR (counterparty_warehouse_id IS NOT NULL
               AND counterparty_warehouse_id <> warehouse_id)),
    CHECK (event_type <> 'transfer'
           OR (payment_method IS NULL AND total_amount IS NULL
               AND paid_amount IS NULL AND change_amount IS NULL
               AND total_bayar IS NULL AND invoice_number IS NULL)),
    CHECK (invoice_number IS NULL
           OR (invoice_number GLOB
               '[0-9A-Za-z][0-9A-Za-z][0-9A-Za-z][0-9A-Za-z]-[0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9]*'
               AND substr(invoice_number, 13) NOT GLOB '*[^0-9]*')),
    CHECK (status <> 'rejected'
           OR NULLIF(trim(reject_reason), '') IS NOT NULL),
    CHECK (replay_seq IS NULL OR status = 'applied')
) STRICT;
''';

/// Baris item satu peristiwa; satu nota fisik boleh banyak item.
const String v005CreateStagingEventLinesSql = r'''
CREATE TABLE staging_event_lines (
    event_id          TEXT    NOT NULL
                      REFERENCES staging_events (event_id) ON DELETE RESTRICT,
    line_no           INTEGER NOT NULL CHECK (line_no >= 1),
    product_id        TEXT    REFERENCES products (id) ON DELETE RESTRICT,
    temp_product_id   TEXT,
    unit_id           TEXT    REFERENCES product_units (id) ON DELETE RESTRICT,
    temp_unit_id      TEXT,
    unit_name         TEXT,
    conversion_factor INTEGER NOT NULL CHECK (conversion_factor > 0),
    qty               INTEGER NOT NULL CHECK (qty > 0),
    unit_price        INTEGER NOT NULL DEFAULT 0 CHECK (unit_price >= 0),
    line_total        INTEGER NOT NULL DEFAULT 0 CHECK (line_total >= 0),
    note              TEXT,
    PRIMARY KEY (event_id, line_no),
    CHECK ((product_id IS NULL) <> (temp_product_id IS NULL)),
    CHECK ((unit_id IS NULL) <> (temp_unit_id IS NULL)),
    CHECK (line_total = qty * unit_price)
) STRICT;
''';

/// Usulan barang baru dari perangkat Gudang (`local_temp`).
const String v005CreateStagingProductsSql = r'''
CREATE TABLE staging_products (
    id                  TEXT    PRIMARY KEY NOT NULL,
    device_id           TEXT    NOT NULL
                        REFERENCES paired_devices (id) ON DELETE RESTRICT,
    name                TEXT    NOT NULL,
    category            TEXT,
    status              TEXT    NOT NULL DEFAULT 'pending'
                        CHECK (status IN ('pending', 'approved', 'merged',
                                          'rejected')),
    official_product_id TEXT    REFERENCES products (id) ON DELETE RESTRICT,
    event_id            TEXT    REFERENCES staging_events (event_id) ON DELETE RESTRICT,
    closing_id          TEXT    REFERENCES batch_closings (id) ON DELETE RESTRICT,
    reject_reason       TEXT,
    created_at          TEXT    NOT NULL,
    received_at         TEXT    NOT NULL,
    CHECK (status <> 'rejected'
           OR NULLIF(trim(reject_reason), '') IS NOT NULL),
    CHECK (status <> 'merged' OR official_product_id IS NOT NULL)
) STRICT;
''';

/// Satuan usulan barang baru; wajib tepat satu unit dasar.
const String v005CreateStagingProductUnitsSql = r'''
CREATE TABLE staging_product_units (
    id                TEXT    PRIMARY KEY NOT NULL,
    temp_product_id   TEXT    NOT NULL
                      REFERENCES staging_products (id) ON DELETE RESTRICT,
    name              TEXT    NOT NULL,
    barcode           TEXT,
    conversion_factor INTEGER NOT NULL CHECK (conversion_factor > 0),
    is_base_unit      INTEGER NOT NULL DEFAULT 0
                      CHECK (is_base_unit IN (0, 1)),
    sell_price        INTEGER NOT NULL DEFAULT 0 CHECK (sell_price >= 0),
    created_at        TEXT    NOT NULL,
    CHECK (is_base_unit = 0 OR conversion_factor = 1)
) STRICT;
''';

/// Barcode usulan barang wajib unik agar audit ulang bisa menolak duplikat.
const String v005CreateStagingProductUnitsBarcodeSql = r'''
CREATE UNIQUE INDEX idx_staging_product_units_barcode
    ON staging_product_units (barcode)
    WHERE barcode IS NOT NULL;
''';

/// Satu unit dasar per barang usulan, seperti `idx_product_units_one_base_per_product`.
const String v005CreateStagingProductUnitsOneBaseSql = r'''
CREATE UNIQUE INDEX idx_staging_product_units_one_base
    ON staging_product_units (temp_product_id)
    WHERE is_base_unit = 1;
''';

/// Pemetaan ID sementara -> ID resmi setelah admin menggabungkan barang.
const String v005CreateTempEntityAliasesSql = r'''
CREATE TABLE temp_entity_aliases (
    temp_id     TEXT    PRIMARY KEY NOT NULL,
    entity_type TEXT    NOT NULL
                CHECK (entity_type IN ('product', 'unit')),
    official_id TEXT    NOT NULL,
    device_id   TEXT    NOT NULL REFERENCES paired_devices (id) ON DELETE RESTRICT,
    event_id    TEXT    REFERENCES staging_events (event_id) ON DELETE RESTRICT,
    created_at  TEXT    NOT NULL,
    approved_by TEXT    REFERENCES staff_users (id) ON DELETE RESTRICT
) STRICT;
''';

/// Registry dedup `event_id` permanen; tidak boleh dipangkas retensi.
const String v005CreateAppliedEventsSql = r'''
CREATE TABLE applied_events (
    event_id     TEXT    PRIMARY KEY NOT NULL,
    device_id    TEXT    NOT NULL REFERENCES paired_devices (id) ON DELETE RESTRICT,
    event_type   TEXT    NOT NULL
                 CHECK (event_type IN ('sale', 'purchase', 'void_sale',
                                       'adjustment', 'transfer')),
    closing_id   TEXT    NOT NULL REFERENCES batch_closings (id) ON DELETE RESTRICT,
    replay_seq   INTEGER NOT NULL CHECK (replay_seq >= 1),
    applied_at   TEXT    NOT NULL
) STRICT;
''';

/// Tutup buku dicari per hari kerja.
const String v005CreateBatchClosingsIndexSql = r'''
CREATE INDEX idx_batch_closings_business_date
    ON batch_closings (business_date, status);
''';

/// Daftar karantina yang belum masuk batch berikutnya.
const String v005CreateStagingEventsIndexSql = r'''
CREATE INDEX idx_staging_events_status_business_date
    ON staging_events (status, business_date);
''';

/// Dedup dan riwayat kiriman per perangkat.
const String v005CreateAppliedEventsIndexSql = r'''
CREATE INDEX idx_applied_events_device
    ON applied_events (device_id, applied_at);
''';

/// Identitas perangkat dikunci; hanya pengisian kunci publik, pencabutan,
/// dan stempel aktivitas yang boleh berubah.
const String v005CreatePairedDevicesRestrictUpdateSql = r'''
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
           AND NEW.revoked_at IS NOT OLD.revoked_at);
END;
''';

/// Karantina tidak boleh hilang diam-diam.
const String v005CreateStagingEventsRejectDeleteSql = r'''
CREATE TRIGGER trg_staging_events_reject_delete
BEFORE DELETE ON staging_events
BEGIN
    SELECT RAISE(ABORT, 'staging_events: DELETE ditolak (karantina)');
END;
''';

/// Alias tidak boleh diubah setelah ditulis.
const String v005CreateTempEntityAliasesRejectUpdateSql = r'''
CREATE TRIGGER trg_temp_entity_aliases_reject_update
BEFORE UPDATE ON temp_entity_aliases
BEGIN
    SELECT RAISE(ABORT, 'temp_entity_aliases append-only: UPDATE ditolak');
END;
''';

/// Alias tidak boleh dihapus setelah ditulis.
const String v005CreateTempEntityAliasesRejectDeleteSql = r'''
CREATE TRIGGER trg_temp_entity_aliases_reject_delete
BEFORE DELETE ON temp_entity_aliases
BEGIN
    SELECT RAISE(ABORT, 'temp_entity_aliases append-only: DELETE ditolak');
END;
''';

/// Registry dedup tidak boleh diubah.
const String v005CreateAppliedEventsRejectUpdateSql = r'''
CREATE TRIGGER trg_applied_events_reject_update
BEFORE UPDATE ON applied_events
BEGIN
    SELECT RAISE(ABORT, 'applied_events append-only: UPDATE ditolak');
END;
''';

/// Registry dedup tidak boleh dihapus, bahkan saat restore.
const String v005CreateAppliedEventsRejectDeleteSql = r'''
CREATE TRIGGER trg_applied_events_reject_delete
BEFORE DELETE ON applied_events
BEGIN
    SELECT RAISE(ABORT, 'applied_events append-only: DELETE ditolak');
END;
''';

/// Statement v005 sesuai urutan di `docs/schema_v2.sql`.
const List<String> v005Statements = [
  v005CreatePairedDevicesSql,
  v005CreateBatchClosingsSql,
  v005CreateStagingEventsSql,
  v005CreateStagingEventLinesSql,
  v005CreateStagingProductsSql,
  v005CreateStagingProductUnitsSql,
  v005CreateStagingProductUnitsBarcodeSql,
  v005CreateStagingProductUnitsOneBaseSql,
  v005CreateTempEntityAliasesSql,
  v005CreateAppliedEventsSql,
  v005CreateBatchClosingsIndexSql,
  v005CreateStagingEventsIndexSql,
  v005CreateAppliedEventsIndexSql,
  v005CreatePairedDevicesRestrictUpdateSql,
  v005CreateStagingEventsRejectDeleteSql,
  v005CreateTempEntityAliasesRejectUpdateSql,
  v005CreateTempEntityAliasesRejectDeleteSql,
  v005CreateAppliedEventsRejectUpdateSql,
  v005CreateAppliedEventsRejectDeleteSql,
];
