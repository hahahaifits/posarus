/// Skema berkas DB temp aplikasi `C&W` (`cashier.db`, `warehouse.db`).
///
/// Berkas temp **bukan** salinan DB Utama: tidak ada `stock_value`, `last_cost`,
/// `transactions`, atau `staff_users` resmi. Isinya katalog baca-saja, antrean
/// `pending_events`, registry `sent_events`, staf lokal perangkat, dan
/// pengaturan lokal (ADR `0006` §10, `rules.md` §20.8).
///
/// Versi skema terpisah dari DB Utama (`PRAGMA user_version` berkas temp).
library;

/// Versi skema berkas temp terbaru.
const int kTemporarySchemaVersion = 2;

/// Versi skema temp yang menyimpan snapshot pemasok pada batch pembelian.
const int kTemporarySchemaV2 = 2;

/// Nama berkas temp untuk peran [role]; `null` bila peran tidak dikenal.
String? temporaryDbFileNameForRole(String role) {
  switch (role) {
    case 'cashier':
      return 'cashier.db';
    case 'warehouse':
      return 'warehouse.db';
    default:
      return null;
  }
}

/// Nilai wajib `local_settings.allowed_role`.
const Set<String> kTemporaryRoles = <String>{'cashier', 'warehouse'};

/// Jenis peristiwa yang boleh diparkir di berkas temp.
const Set<String> kTemporaryEventTypes = <String>{
  'sale',
  'purchase',
  'void_sale',
  'adjustment',
  'transfer',
};

/// Pengaturan lokal berkas temp.
const String tempCreateLocalSettingsSql = r'''
CREATE TABLE local_settings (
    id         TEXT PRIMARY KEY NOT NULL,
    "key"      TEXT NOT NULL UNIQUE,
    value      TEXT NOT NULL,
    updated_at TEXT NOT NULL
) STRICT;
''';

/// Staf lokal perangkat: `staff_id` resmi + PIN hash KDF cepat.
const String tempCreateLocalStaffSql = r'''
CREATE TABLE local_staff (
    id              TEXT    PRIMARY KEY NOT NULL,
    name            TEXT    NOT NULL UNIQUE,
    role            TEXT    NOT NULL CHECK (role IN ('cashier', 'warehouse')),
    pin_hash        TEXT    NOT NULL,
    pin_salt        TEXT    NOT NULL,
    kdf_iterations  INTEGER NOT NULL DEFAULT 25000
                    CHECK (kdf_iterations >= 1),
    failed_attempts INTEGER NOT NULL DEFAULT 0 CHECK (failed_attempts >= 0),
    locked_until    TEXT,
    is_active       INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
    created_at      TEXT    NOT NULL,
    updated_at      TEXT    NOT NULL
) STRICT;
''';

/// Snapshot katalog resmi + usulan `local_temp` yang belum dikonfirmasi.
///
/// `status = 'local_temp'` hanya boleh dibuat perangkat Gudang; baris baru
/// boleh dijual setelah closing + konfirmasi admin (ADR `0006` §6).
const String tempCreateCatalogProductsSql = r'''
CREATE TABLE catalog_products (
    id           TEXT    PRIMARY KEY NOT NULL,
    sku          TEXT,
    name         TEXT    NOT NULL,
    category     TEXT,
    status       TEXT    NOT NULL DEFAULT 'synced'
                 CHECK (status IN ('synced', 'local_temp')),
    is_active    INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
    qty_snapshot INTEGER NOT NULL DEFAULT 0 CHECK (qty_snapshot >= 0),
    created_at   TEXT    NOT NULL,
    updated_at   TEXT    NOT NULL
) STRICT;
''';

/// Satuan katalog (harga jual boleh ada; harga beli/modal tidak pernah ada).
const String tempCreateCatalogItemsSql = r'''
CREATE TABLE catalog_items (
    id                TEXT    PRIMARY KEY NOT NULL,
    product_id        TEXT    NOT NULL
                      REFERENCES catalog_products (id) ON DELETE RESTRICT,
    name              TEXT    NOT NULL,
    barcode           TEXT    UNIQUE,
    conversion_factor INTEGER NOT NULL CHECK (conversion_factor > 0),
    is_base_unit      INTEGER NOT NULL DEFAULT 0
                      CHECK (is_base_unit IN (0, 1)),
    sell_price        INTEGER NOT NULL DEFAULT 0 CHECK (sell_price >= 0),
    created_at        TEXT    NOT NULL,
    updated_at        TEXT    NOT NULL,
    CHECK (is_base_unit = 0 OR conversion_factor = 1)
) STRICT;
''';

/// Tepat satu unit dasar per produk, seperti DB Utama.
const String tempCreateCatalogItemsOneBaseSql = r'''
CREATE UNIQUE INDEX idx_catalog_items_one_base_per_product
    ON catalog_items (product_id)
    WHERE is_base_unit = 1;
''';

/// Pencarian satuan per produk.
const String tempCreateCatalogItemsProductIndexSql = r'''
CREATE INDEX idx_catalog_items_product_id
    ON catalog_items (product_id);
''';

/// Snapshot pelanggan baca-saja untuk struk WhatsApp.
const String tempCreateCatalogCustomersSql = r'''
CREATE TABLE catalog_customers (
    id         TEXT    PRIMARY KEY NOT NULL,
    name       TEXT    NOT NULL,
    phone      TEXT,
    is_active  INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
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

/// Antrean peristiwa lokal (header nota). Append-only: `UPDATE` selalu ditolak;
/// `DELETE` hanya boleh setelah `sent_events` membuktikan peristiwa diterima.
const String tempCreatePendingEventsSql = r'''
CREATE TABLE pending_events (
    event_id        TEXT    PRIMARY KEY NOT NULL,
    device_id       TEXT    NOT NULL,
    event_type      TEXT    NOT NULL
                    CHECK (event_type IN ('sale', 'purchase', 'void_sale',
                                          'adjustment', 'transfer')),
    business_date   TEXT    NOT NULL
                    CHECK (business_date GLOB
                           '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'),
    created_at      TEXT    NOT NULL,
    recorded_at     TEXT    NOT NULL,
    warehouse_id    TEXT    NOT NULL,
    counterparty_warehouse_id TEXT,
    staff_id        TEXT,
    invoice_number  TEXT,
    payment_method  TEXT    CHECK (payment_method IS NULL
                                 OR payment_method IN ('cash', 'qris', 'transfer')),
    total_amount    INTEGER CHECK (total_amount IS NULL OR total_amount >= 0),
    paid_amount     INTEGER CHECK (paid_amount IS NULL OR paid_amount >= 0),
    change_amount   INTEGER CHECK (change_amount IS NULL OR change_amount >= 0),
    total_bayar     INTEGER CHECK (total_bayar IS NULL OR total_bayar >= 0),
    void_ref_id     TEXT,
    reason          TEXT,
    payload_sha256  TEXT    NOT NULL CHECK (length(payload_sha256) = 64),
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
               AND substr(invoice_number, 13) NOT GLOB '*[^0-9]*'))
) STRICT;
''';

/// Baris item satu peristiwa lokal (satu nota fisik boleh banyak item).
const String tempCreatePendingEventLinesSql = r'''
CREATE TABLE pending_event_lines (
    event_id          TEXT    NOT NULL
                      REFERENCES pending_events (event_id) ON DELETE RESTRICT,
    line_no           INTEGER NOT NULL CHECK (line_no >= 1),
    product_id        TEXT,
    temp_product_id   TEXT,
    unit_id           TEXT,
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

/// Registry ringan kirim ulang; **tanpa uang** dan tetap setelah purge.
const String tempCreateSentEventsSql = r'''
CREATE TABLE sent_events (
    event_id   TEXT PRIMARY KEY NOT NULL,
    closing_id TEXT NOT NULL,
    sent_at    TEXT NOT NULL
) STRICT;
''';

/// Pencarian antrean per hari kerja.
const String tempCreatePendingEventsIndexSql = r'''
CREATE INDEX idx_pending_events_business_date
    ON pending_events (business_date, event_type);
''';

/// Nomor invoice satu perangkat tidak boleh ganda di antrean lokal.
const String tempCreatePendingEventsInvoiceIndexSql = r'''
CREATE UNIQUE INDEX idx_pending_events_invoice
    ON pending_events (invoice_number)
    WHERE invoice_number IS NOT NULL;
''';

/// Append-only: `UPDATE` pada header antrean selalu ditolak.
const String tempCreatePendingEventsNoUpdateTriggerSql = r'''
CREATE TRIGGER trg_pending_events_no_update
BEFORE UPDATE ON pending_events
BEGIN
    SELECT RAISE(ABORT, 'pending_events append-only: UPDATE ditolak');
END;
''';

/// Purge hanya boleh setelah peristiwa diterima (tercatat di `sent_events`).
const String tempCreatePendingEventsPurgeTriggerSql = r'''
CREATE TRIGGER trg_pending_events_purge_after_sent
BEFORE DELETE ON pending_events
WHEN NOT EXISTS (
    SELECT 1 FROM sent_events WHERE event_id = OLD.event_id
)
BEGIN
    SELECT RAISE(ABORT, 'pending_events: DELETE hanya setelah terkirim');
END;
''';

/// Append-only: `UPDATE` pada baris item selalu ditolak.
const String tempCreatePendingEventLinesNoUpdateTriggerSql = r'''
CREATE TRIGGER trg_pending_event_lines_no_update
BEFORE UPDATE ON pending_event_lines
BEGIN
    SELECT RAISE(ABORT, 'pending_event_lines append-only: UPDATE ditolak');
END;
''';

/// Purge baris item mengikuti izin purge header (peristiwa sudah terkirim).
const String tempCreatePendingEventLinesPurgeTriggerSql = r'''
CREATE TRIGGER trg_pending_event_lines_purge_after_sent
BEFORE DELETE ON pending_event_lines
WHEN NOT EXISTS (
    SELECT 1 FROM sent_events WHERE event_id = OLD.event_id
)
BEGIN
    SELECT RAISE(ABORT, 'pending_event_lines: DELETE hanya setelah terkirim');
END;
''';

/// Seluruh statement pembuatan skema temp v1, berurutan.
const List<String> temporarySchemaV1Statements = <String>[
  tempCreateLocalSettingsSql,
  tempCreateLocalStaffSql,
  tempCreateCatalogProductsSql,
  tempCreateCatalogItemsSql,
  tempCreateCatalogItemsOneBaseSql,
  tempCreateCatalogItemsProductIndexSql,
  tempCreateCatalogCustomersSql,
  tempCreatePendingEventsSql,
  tempCreatePendingEventLinesSql,
  tempCreateSentEventsSql,
  tempCreatePendingEventsIndexSql,
  tempCreatePendingEventsInvoiceIndexSql,
  tempCreatePendingEventsNoUpdateTriggerSql,
  tempCreatePendingEventsPurgeTriggerSql,
  tempCreatePendingEventLinesNoUpdateTriggerSql,
  tempCreatePendingEventLinesPurgeTriggerSql,
];

/// Snapshot nama pemasok untuk batch pembelian (v2).
///
/// Kolom nullable karena peristiwa `sale`/`void_sale`/`adjustment`/`transfer`
/// tidak punya pemasok dan berkas v1 tidak menyimpannya.
const String tempAlterPendingEventsSupplierSql = r'''
ALTER TABLE pending_events ADD COLUMN supplier_name TEXT;
''';

/// Statement migrasi temp v1 -> v2.
const List<String> temporarySchemaV2Statements = <String>[
  tempAlterPendingEventsSupplierSql,
];
