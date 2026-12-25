/// Migrasi skema v007: master pemasok + dokumen pembelian berbatch.
///
/// Sampai v006 pembelian hanya tersimpan sebagai `stock_movements` + canonical
/// payload di `audit_log`. Mulai v007 setiap batch restok punya identitas
/// dokumen sendiri sehingga riwayat per pemasok bisa dibaca langsung dan
/// idempotensi retry dijaga di level DB.
///
/// Tabel baru:
/// - `suppliers`: master pemasok (nama unik).
/// - `purchases`: header batch (pemasok, gudang, staf, tanggal kerja, total).
/// - `purchase_items`: baris batch (produk, satuan, qty, modal per satuan).
///
/// `staging_events` dibangun ulang hanya untuk menambah `supplier_name`; seluruh
/// data karantina disalin apa adanya dan indeks/trigger v005 dipasang kembali.
library;

/// Versi skema setelah v007 diterapkan di `PRAGMA user_version`.
const int v007Version = 7;

/// Master pemasok; nama unik agar replay bisa upsert berdasarkan nama.
const String v007CreateSuppliersSql = r'''
CREATE TABLE suppliers (
    id         TEXT    PRIMARY KEY NOT NULL,
    name       TEXT    NOT NULL UNIQUE,
    phone      TEXT,
    address    TEXT,
    note       TEXT,
    is_active  INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
    created_at TEXT    NOT NULL,
    updated_at TEXT    NOT NULL
) STRICT;
''';

/// Header satu batch pembelian; `id` juga menjadi `stock_movements.ref_id`.
const String v007CreatePurchasesSql = r'''
CREATE TABLE purchases (
    id            TEXT    PRIMARY KEY NOT NULL,
    supplier_id   TEXT    NOT NULL REFERENCES suppliers (id) ON DELETE RESTRICT,
    warehouse_id  TEXT    NOT NULL REFERENCES warehouses (id) ON DELETE RESTRICT,
    staff_id      TEXT    NOT NULL REFERENCES staff_users (id) ON DELETE RESTRICT,
    business_date TEXT    NOT NULL
                  CHECK (business_date GLOB
                         '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'),
    total_amount  INTEGER NOT NULL CHECK (total_amount >= 0),
    note          TEXT,
    source        TEXT    NOT NULL DEFAULT 'owner'
                  CHECK (source IN ('owner', 'cw')),
    created_at    TEXT    NOT NULL
) STRICT;
''';

/// Baris batch pembelian; qty dalam satuan [product_unit_id].
const String v007CreatePurchaseItemsSql = r'''
CREATE TABLE purchase_items (
    purchase_id       TEXT    NOT NULL
                      REFERENCES purchases (id) ON DELETE RESTRICT,
    line_no           INTEGER NOT NULL CHECK (line_no >= 1),
    product_id        TEXT    NOT NULL REFERENCES products (id) ON DELETE RESTRICT,
    product_unit_id   TEXT    NOT NULL
                      REFERENCES product_units (id) ON DELETE RESTRICT,
    qty               INTEGER NOT NULL CHECK (qty > 0),
    conversion_factor INTEGER NOT NULL CHECK (conversion_factor > 0),
    qty_base          INTEGER NOT NULL CHECK (qty_base > 0),
    unit_cost         INTEGER NOT NULL CHECK (unit_cost >= 0),
    line_total        INTEGER NOT NULL CHECK (line_total >= 0),
    note              TEXT,
    PRIMARY KEY (purchase_id, line_no),
    CHECK (qty_base = qty * conversion_factor),
    CHECK (line_total = qty * unit_cost)
) STRICT;
''';

/// Pencarian batch per tanggal kerja dan pemasok.
const String v007CreatePurchasesBusinessDateIndexSql = r'''
CREATE INDEX idx_purchases_business_date
    ON purchases (business_date);
''';

/// Pemasok sering difilter pada laporan/riwayat.
const String v007CreatePurchasesSupplierIndexSql = r'''
CREATE INDEX idx_purchases_supplier_id
    ON purchases (supplier_id);
''';

/// Baris pembelian dicari per produk pada laporan.
const String v007CreatePurchaseItemsProductIndexSql = r'''
CREATE INDEX idx_purchase_items_product_id
    ON purchase_items (product_id);
''';

/// Dokumen pembelian tidak boleh diubah setelah tercatat.
const String v007CreatePurchasesRejectUpdateSql = r'''
CREATE TRIGGER trg_purchases_reject_update
BEFORE UPDATE ON purchases
BEGIN
    SELECT RAISE(ABORT, 'purchases append-only: UPDATE ditolak');
END;
''';

/// Dokumen pembelian tidak boleh dihapus; koreksi memakai mutasi baru.
const String v007CreatePurchasesRejectDeleteSql = r'''
CREATE TRIGGER trg_purchases_reject_delete
BEFORE DELETE ON purchases
BEGIN
    SELECT RAISE(ABORT, 'purchases append-only: DELETE ditolak');
END;
''';

/// Baris pembelian tidak boleh diubah setelah tercatat.
const String v007CreatePurchaseItemsRejectUpdateSql = r'''
CREATE TRIGGER trg_purchase_items_reject_update
BEFORE UPDATE ON purchase_items
BEGIN
    SELECT RAISE(ABORT, 'purchase_items append-only: UPDATE ditolak');
END;
''';

/// Baris pembelian tidak boleh dihapus.
const String v007CreatePurchaseItemsRejectDeleteSql = r'''
CREATE TRIGGER trg_purchase_items_reject_delete
BEFORE DELETE ON purchase_items
BEGIN
    SELECT RAISE(ABORT, 'purchase_items append-only: DELETE ditolak');
END;
''';

/// `staging_events` v007: tambah snapshot nama pemasok untuk replay purchase.
const String v007CreateStagingEventsSql = r'''
CREATE TABLE staging_events__rebuild (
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
    supplier_name   TEXT,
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

/// Salinan karantina lama; `supplier_name` sengaja `NULL` (data historis).
const String v007CopyStagingEventsSql = r'''
INSERT INTO staging_events__rebuild (
    event_id, device_id, event_type, business_date, created_at, received_at,
    warehouse_id, counterparty_warehouse_id, staff_id, invoice_number,
    payment_method, total_amount, paid_amount, change_amount, total_bayar,
    supplier_name, void_ref_id, reason, closing_id, status, replay_seq,
    payload_sha256, reject_reason
)
SELECT
    event_id, device_id, event_type, business_date, created_at, received_at,
    warehouse_id, counterparty_warehouse_id, staff_id, invoice_number,
    payment_method, total_amount, paid_amount, change_amount, total_bayar,
    NULL, void_ref_id, reason, closing_id, status, replay_seq,
    payload_sha256, reject_reason
FROM staging_events;
''';

/// Indeks v005 dipasang lagi setelah rebuild.
const String v007CreateStagingEventsIndexSql = r'''
CREATE INDEX idx_staging_events_status_business_date
    ON staging_events (status, business_date);
''';

/// Trigger karantina v005 dipasang lagi setelah rebuild.
const String v007CreateStagingEventsRejectDeleteSql = r'''
CREATE TRIGGER trg_staging_events_reject_delete
BEFORE DELETE ON staging_events
BEGIN
    SELECT RAISE(ABORT, 'staging_events: DELETE ditolak (karantina)');
END;
''';

/// Statement v007 sesuai urutan di `docs/schema_v2.sql`.
const List<String> v007Statements = [
  v007CreateSuppliersSql,
  v007CreatePurchasesSql,
  v007CreatePurchaseItemsSql,
  v007CreatePurchasesBusinessDateIndexSql,
  v007CreatePurchasesSupplierIndexSql,
  v007CreatePurchaseItemsProductIndexSql,
  v007CreatePurchasesRejectUpdateSql,
  v007CreatePurchasesRejectDeleteSql,
  v007CreatePurchaseItemsRejectUpdateSql,
  v007CreatePurchaseItemsRejectDeleteSql,
  v007CreateStagingEventsSql,
  v007CopyStagingEventsSql,
  'DROP TABLE staging_events;',
  'ALTER TABLE staging_events__rebuild RENAME TO staging_events;',
  v007CreateStagingEventsIndexSql,
  v007CreateStagingEventsRejectDeleteSql,
];
