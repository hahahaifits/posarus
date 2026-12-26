-- posarus / kasir_app — skema DB v2 (SQLite 3 / SQLCipher 4).
--
-- SUMBER UTAMA skema. File ini dijalankan apa adanya di tes Bagian 3 dan
-- wajib tetap selaras dengan docs/schema_v2.md.
--
-- Konvensi:
--   * ID entitas  : TEXT PRIMARY KEY berisi UUIDv7.
--   * Waktu       : TEXT ISO-8601 UTC, contoh 2026-12-19T03:04:05.000Z.
--   * Uang & qty  : INTEGER (rupiah utuh / satuan terkecil), bukan floating point.
--   * Semua tabel : STRICT agar SQLite menolak nilai non-INTEGER untuk kolom
--                   INTEGER dan nilai non-TEXT untuk kolom TEXT.
--   * File ini hanya berisi DDL. Kunci DB, foreign key, dan WAL diatur oleh
--     open_db (lihat docs/rules.md) sebelum file ini dijalankan.
--
-- Cache vs sumber kebenaran:
--   * products.stock_qty   = CACHE dari SUM(stock_movements.qty_delta)
--                            untuk seluruh gudang.
--   * products.stock_value = CACHE dari SUM(stock_movements.value_delta)
--                            untuk seluruh gudang; CHECK >= 0.
--   * qty per gudang TIDAK disimpan sebagai kolom cache. Nilainya selalu
--     diturunkan dari stock_movements(product_id, warehouse_id).
--   * stock_movements adalah buku besar append-only: trigger menolak UPDATE
--     dan DELETE. Koreksi dilakukan dengan mutasi baru (void/opname/rusak).

-------------------------------------------------------------------------------
-- Lapisan MASTER
-------------------------------------------------------------------------------

CREATE TABLE products (
    id           TEXT    PRIMARY KEY NOT NULL,
    sku          TEXT    UNIQUE,
    name         TEXT    NOT NULL,
    category     TEXT,
    is_active    INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
    cost_known   INTEGER NOT NULL DEFAULT 0 CHECK (cost_known IN (0, 1)),
    stock_qty    INTEGER NOT NULL DEFAULT 0,
    stock_value  INTEGER NOT NULL DEFAULT 0 CHECK (stock_value >= 0),
    last_cost    INTEGER NOT NULL DEFAULT 0 CHECK (last_cost >= 0),
    created_at   TEXT    NOT NULL,
    updated_at   TEXT    NOT NULL,
    -- Invarian nilai persediaan: qty <= 0 => stock_value = 0.
    CHECK (stock_qty > 0 OR stock_value = 0)
) STRICT;

CREATE TABLE product_units (
    id                TEXT    PRIMARY KEY NOT NULL,
    product_id        TEXT    NOT NULL REFERENCES products (id) ON DELETE CASCADE,
    name              TEXT    NOT NULL,
    barcode           TEXT    UNIQUE,
    conversion_factor INTEGER NOT NULL CHECK (conversion_factor > 0),
    is_base_unit      INTEGER NOT NULL DEFAULT 0 CHECK (is_base_unit IN (0, 1)),
    created_at        TEXT    NOT NULL,
    updated_at        TEXT    NOT NULL,
    CHECK (is_base_unit = 0 OR conversion_factor = 1)
) STRICT;

CREATE UNIQUE INDEX idx_product_units_one_base_per_product
    ON product_units (product_id)
    WHERE is_base_unit = 1;

CREATE INDEX idx_product_units_product_id
    ON product_units (product_id);

-- Tabel pelanggan ada, tetapi UI-nya ditunda (lihat docs/architecture.md).
CREATE TABLE customers (
    id         TEXT    PRIMARY KEY NOT NULL,
    name       TEXT    NOT NULL,
    phone      TEXT,
    address    TEXT,
    notes      TEXT,
    is_active  INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
    created_at TEXT    NOT NULL,
    updated_at TEXT    NOT NULL
) STRICT;

CREATE TABLE staff_users (
    id              TEXT    PRIMARY KEY NOT NULL,
    name            TEXT    NOT NULL UNIQUE,
    role            TEXT    NOT NULL CHECK (role IN ('admin', 'cashier')),
    pin_hash        TEXT    NOT NULL,
    pin_salt        TEXT    NOT NULL,
    failed_attempts INTEGER NOT NULL DEFAULT 0 CHECK (failed_attempts >= 0),
    locked_until    TEXT,
    is_active       INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
    created_at      TEXT    NOT NULL,
    updated_at      TEXT    NOT NULL
) STRICT;

CREATE TABLE warehouses (
    id         TEXT    PRIMARY KEY NOT NULL,
    name       TEXT    NOT NULL UNIQUE,
    is_default INTEGER NOT NULL DEFAULT 0 CHECK (is_default IN (0, 1)),
    is_active  INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
    created_at TEXT    NOT NULL,
    updated_at TEXT    NOT NULL
) STRICT;

CREATE UNIQUE INDEX idx_warehouses_one_default
    ON warehouses (is_default)
    WHERE is_default = 1;

-- Key-value toko. "key" dikutip karena merupakan kata kunci SQLite.
CREATE TABLE settings (
    id         TEXT PRIMARY KEY NOT NULL,
    "key"      TEXT NOT NULL UNIQUE,
    value      TEXT NOT NULL,
    updated_at TEXT NOT NULL
) STRICT;

-------------------------------------------------------------------------------
-- Lapisan BUKU BESAR (append-only)
-------------------------------------------------------------------------------

CREATE TABLE stock_movements (
    id            TEXT    PRIMARY KEY NOT NULL,
    product_id    TEXT    NOT NULL REFERENCES products (id) ON DELETE RESTRICT,
    warehouse_id  TEXT    NOT NULL REFERENCES warehouses (id) ON DELETE RESTRICT,
    movement_type TEXT    NOT NULL CHECK (movement_type IN (
                              'opening',
                              'purchase',
                              'sale',
                              'void_sale',
                              'adjustment',
                              'transfer_out',
                              'transfer_in'
                          )),
    qty_delta     INTEGER NOT NULL,
    value_delta   INTEGER NOT NULL,
    ref_type      TEXT    NOT NULL CHECK (ref_type IN (
                              'opening',
                              'purchase',
                              'transaction',
                              'transfer',
                              'adjustment'
                          )),
    ref_id        TEXT,
    created_by    TEXT    REFERENCES staff_users (id) ON DELETE RESTRICT,
    created_at    TEXT    NOT NULL,
    note          TEXT,
    -- Semua ref_type selain 'opening' wajib punya ref_id non-kosong.
    CHECK (ref_type = 'opening' OR NULLIF(trim(ref_id), '') IS NOT NULL)
) STRICT;

CREATE INDEX idx_stock_movements_product_warehouse_created_at
    ON stock_movements (product_id, warehouse_id, created_at);

CREATE INDEX idx_stock_movements_ref_id
    ON stock_movements (ref_id);

CREATE TRIGGER trg_stock_movements_reject_update
BEFORE UPDATE ON stock_movements
BEGIN
    SELECT RAISE(ABORT, 'stock_movements append-only: UPDATE ditolak');
END;

CREATE TRIGGER trg_stock_movements_reject_delete
BEFORE DELETE ON stock_movements
BEGIN
    SELECT RAISE(ABORT, 'stock_movements append-only: DELETE ditolak');
END;

-------------------------------------------------------------------------------
-- Lapisan DOKUMEN
-------------------------------------------------------------------------------

CREATE TABLE transactions (
    id             TEXT    PRIMARY KEY NOT NULL,
    -- Format: {4 karakter kode perangkat}-{yymmdd zona toko}-{urutan}
    invoice_number TEXT    NOT NULL UNIQUE,
    warehouse_id   TEXT    NOT NULL REFERENCES warehouses (id) ON DELETE RESTRICT,
    customer_id    TEXT    REFERENCES customers (id) ON DELETE SET NULL,
    staff_id       TEXT    NOT NULL REFERENCES staff_users (id) ON DELETE RESTRICT,
    status         TEXT    NOT NULL DEFAULT 'completed'
                           CHECK (status IN ('completed', 'voided')),
    payment_method TEXT    NOT NULL
                           CHECK (payment_method IN ('cash', 'qris', 'transfer')),
    total_amount   INTEGER NOT NULL CHECK (total_amount >= 0),
    paid_amount    INTEGER NOT NULL CHECK (paid_amount >= 0),
    change_amount  INTEGER NOT NULL CHECK (change_amount >= 0),
    -- Diisi saat void: owner/admin yang menyetujui dengan PIN.
    approved_by    TEXT    REFERENCES staff_users (id) ON DELETE RESTRICT,
    voided_at      TEXT,
    void_reason    TEXT,
    created_at     TEXT    NOT NULL,
    updated_at     TEXT    NOT NULL,
    CHECK (paid_amount = total_amount + change_amount),
    CHECK (status <> 'voided' OR approved_by IS NOT NULL),
    CHECK (status <> 'voided' OR voided_at IS NOT NULL),
    CHECK (status <> 'voided' OR NULLIF(trim(void_reason), '') IS NOT NULL),
    -- Seluruh karakter setelah posisi 12 (yymmdd-) wajib digit; pola GLOB di
    -- atas hanya ringkasan {4}-{6}-{urutan}.
    CHECK (
        invoice_number GLOB
            '[0-9A-Za-z][0-9A-Za-z][0-9A-Za-z][0-9A-Za-z]-[0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9]*'
        AND substr(invoice_number, 13) NOT GLOB '*[^0-9]*'
    )
) STRICT;

CREATE INDEX idx_transactions_created_at_status
    ON transactions (created_at, status);

CREATE TABLE transaction_items (
    id                TEXT    PRIMARY KEY NOT NULL,
    transaction_id    TEXT    NOT NULL REFERENCES transactions (id) ON DELETE RESTRICT,
    product_id        TEXT    NOT NULL REFERENCES products (id) ON DELETE RESTRICT,
    product_unit_id   TEXT    NOT NULL REFERENCES product_units (id) ON DELETE RESTRICT,
    qty               INTEGER NOT NULL CHECK (qty > 0),
    conversion_factor INTEGER NOT NULL CHECK (conversion_factor > 0),
    qty_base          INTEGER NOT NULL CHECK (qty_base > 0),
    unit_price        INTEGER NOT NULL CHECK (unit_price >= 0),
    line_total        INTEGER NOT NULL CHECK (line_total >= 0),
    -- Nilai persediaan yang benar-benar dipotong untuk baris ini. Dipakai
    -- post_void untuk mengembalikan nilai tepat sebesar value_applied.
    value_applied     INTEGER NOT NULL CHECK (value_applied >= 0),
    created_at        TEXT    NOT NULL,
    CHECK (qty_base = qty * conversion_factor),
    CHECK (line_total = qty * unit_price)
) STRICT;

CREATE INDEX idx_transaction_items_transaction_id
    ON transaction_items (transaction_id);

CREATE INDEX idx_transaction_items_product_id
    ON transaction_items (product_id);

CREATE TABLE stock_transfers (
    id                TEXT    PRIMARY KEY NOT NULL,
    from_warehouse_id TEXT    NOT NULL REFERENCES warehouses (id) ON DELETE RESTRICT,
    to_warehouse_id   TEXT    NOT NULL REFERENCES warehouses (id) ON DELETE RESTRICT,
    status            TEXT    NOT NULL DEFAULT 'draft'
                              CHECK (status IN ('draft', 'completed')),
    created_by        TEXT    NOT NULL REFERENCES staff_users (id) ON DELETE RESTRICT,
    completed_at      TEXT,
    note              TEXT,
    created_at        TEXT    NOT NULL,
    updated_at        TEXT    NOT NULL,
    CHECK (from_warehouse_id <> to_warehouse_id),
    CHECK (status = 'draft' OR completed_at IS NOT NULL)
) STRICT;

CREATE TABLE stock_transfer_items (
    id                TEXT    PRIMARY KEY NOT NULL,
    transfer_id       TEXT    NOT NULL REFERENCES stock_transfers (id) ON DELETE RESTRICT,
    product_id        TEXT    NOT NULL REFERENCES products (id) ON DELETE RESTRICT,
    product_unit_id   TEXT    NOT NULL REFERENCES product_units (id) ON DELETE RESTRICT,
    qty               INTEGER NOT NULL CHECK (qty > 0),
    conversion_factor INTEGER NOT NULL CHECK (conversion_factor > 0),
    qty_base          INTEGER NOT NULL CHECK (qty_base > 0),
    created_at        TEXT    NOT NULL,
    CHECK (qty_base = qty * conversion_factor)
) STRICT;

CREATE INDEX idx_stock_transfer_items_transfer_id
    ON stock_transfer_items (transfer_id);

CREATE TABLE audit_log (
    id          TEXT PRIMARY KEY NOT NULL,
    event_type  TEXT NOT NULL,
    entity_type TEXT,
    entity_id   TEXT,
    actor_id    TEXT REFERENCES staff_users (id) ON DELETE RESTRICT,
    approved_by TEXT REFERENCES staff_users (id) ON DELETE RESTRICT,
    details     TEXT,
    created_at  TEXT NOT NULL
) STRICT;

CREATE INDEX idx_audit_log_created_at
    ON audit_log (created_at);

CREATE INDEX idx_audit_log_entity
    ON audit_log (entity_type, entity_id);

------------------------------------------------------------------------------
-- Trigger imutabilitas dokumen & log
------------------------------------------------------------------------------

-- transactions: satu-satunya UPDATE yang sah adalah completed -> voided, dan
-- seluruh kolom historis harus tetap sama. Kolom void yang boleh berubah:
-- approved_by, void_reason, voided_at, updated_at.
CREATE TRIGGER trg_transactions_only_void
BEFORE UPDATE ON transactions
WHEN NOT (
    OLD.status = 'completed'
    AND NEW.status = 'voided'
    AND NEW.id IS OLD.id
    AND NEW.invoice_number IS OLD.invoice_number
    AND NEW.warehouse_id IS OLD.warehouse_id
    AND NEW.customer_id IS OLD.customer_id
    AND NEW.staff_id IS OLD.staff_id
    AND NEW.payment_method IS OLD.payment_method
    AND NEW.total_amount IS OLD.total_amount
    AND NEW.paid_amount IS OLD.paid_amount
    AND NEW.change_amount IS OLD.change_amount
    AND NEW.created_at IS OLD.created_at
)
BEGIN
    SELECT RAISE(ABORT, 'transactions: hanya completed -> voided tanpa mengubah kolom historis');
END;

CREATE TRIGGER trg_transactions_reject_delete
BEFORE DELETE ON transactions
BEGIN
    SELECT RAISE(ABORT, 'transactions: DELETE ditolak (dokumen append-only)');
END;

CREATE TRIGGER trg_transaction_items_reject_update
BEFORE UPDATE ON transaction_items
BEGIN
    SELECT RAISE(ABORT, 'transaction_items: UPDATE ditolak (dokumen append-only)');
END;

CREATE TRIGGER trg_transaction_items_reject_delete
BEFORE DELETE ON transaction_items
BEGIN
    SELECT RAISE(ABORT, 'transaction_items: DELETE ditolak (dokumen append-only)');
END;

-- stock_transfers: header yang sudah completed terkunci (tidak bisa diubah/dihapus).
CREATE TRIGGER trg_stock_transfers_completed_reject_update
BEFORE UPDATE ON stock_transfers
WHEN OLD.status = 'completed'
BEGIN
    SELECT RAISE(ABORT, 'stock_transfers: transfer completed tidak boleh diubah');
END;

CREATE TRIGGER trg_stock_transfers_completed_reject_delete
BEFORE DELETE ON stock_transfers
WHEN OLD.status = 'completed'
BEGIN
    SELECT RAISE(ABORT, 'stock_transfers: transfer completed tidak boleh dihapus');
END;

-- stock_transfer_items: item milik transfer completed terkunci. Insert ditolak
-- bila transfer tujuan sudah completed; update/delete ditolak bila transfer asal
-- atau tujuan sudah completed (mencegah memindah item dari/ke transfer completed).
CREATE TRIGGER trg_stock_transfer_items_completed_reject_insert
BEFORE INSERT ON stock_transfer_items
WHEN (SELECT status FROM stock_transfers WHERE id = NEW.transfer_id) = 'completed'
BEGIN
    SELECT RAISE(ABORT, 'stock_transfer_items: transfer completed tidak boleh ditambah item');
END;

CREATE TRIGGER trg_stock_transfer_items_completed_reject_update
BEFORE UPDATE ON stock_transfer_items
WHEN (SELECT status FROM stock_transfers WHERE id = OLD.transfer_id) = 'completed'
  OR (SELECT status FROM stock_transfers WHERE id = NEW.transfer_id) = 'completed'
BEGIN
    SELECT RAISE(ABORT, 'stock_transfer_items: item transfer completed tidak boleh diubah');
END;

CREATE TRIGGER trg_stock_transfer_items_completed_reject_delete
BEFORE DELETE ON stock_transfer_items
WHEN (SELECT status FROM stock_transfers WHERE id = OLD.transfer_id) = 'completed'
BEGIN
    SELECT RAISE(ABORT, 'stock_transfer_items: item transfer completed tidak boleh dihapus');
END;

-- audit_log: append-only.
CREATE TRIGGER trg_audit_log_reject_update
BEFORE UPDATE ON audit_log
BEGIN
    SELECT RAISE(ABORT, 'audit_log: UPDATE ditolak (append-only)');
END;

CREATE TRIGGER trg_audit_log_reject_delete
BEFORE DELETE ON audit_log
BEGIN
    SELECT RAISE(ABORT, 'audit_log: DELETE ditolak (append-only)');
END;

------------------------------------------------------------------------------
-- Migrasi v002: harga jual default per satuan.
-- `product_units.sell_price` adalah harga master; `transaction_items.unit_price`
-- tetap snapshot harga saat transaksi.
------------------------------------------------------------------------------

ALTER TABLE product_units
    ADD COLUMN sell_price INTEGER NOT NULL DEFAULT 0 CHECK (sell_price >= 0);

------------------------------------------------------------------------------
-- Migrasi v003: nomor HP pelanggan baku `628...` + unik.
-- Normalisasi data lama (nilai tidak valid/duplikat menjadi NULL, baris
-- `rowid` terkecil dipertahankan) dijalankan di
-- `lib/core/db/migrations/v003_customer_phone.dart` sebelum penyalinan data.
------------------------------------------------------------------------------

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

INSERT INTO customers__rebuild (
    id, name, phone, address, notes, is_active, created_at, updated_at
)
SELECT id, name, phone, address, notes, is_active, created_at, updated_at
FROM customers;

DROP TABLE customers;

ALTER TABLE customers__rebuild RENAME TO customers;

CREATE UNIQUE INDEX idx_customers_phone
    ON customers (phone)
    WHERE phone IS NOT NULL;

------------------------------------------------------------------------------
-- Migrasi v004: peran staf 4 tingkat (`owner`, `admin`, `warehouse`,
-- `cashier`). Akun `admin` lama menjadi `owner`; nama seed `Admin` menjadi
-- `Pemilik` hanya bila nama itu belum dipakai (menjaga `UNIQUE (name)`).
------------------------------------------------------------------------------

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

DROP TABLE staff_users;

ALTER TABLE staff_users__rebuild RENAME TO staff_users;

------------------------------------------------------------------------------
-- Migrasi v005: lapisan karantina Track Pemisahan 2 Aplikasi (ADR 0006).
-- Paket perangkat `C&W` masuk ke `staging_*`; Batch Closing menulis master +
-- buku besar dalam satu DB transaction setelah audit ulang. Migrator sudah
-- menerapkan v005 (Fase B, 23 Des 2026) dan mesin replay ada di
-- `lib/domain/sync/` (Fase C); entry point/UI dan rilis perangkat
-- `0.12.0-alpha+11` belum memuat kode pemanggil (Fase D-E).
------------------------------------------------------------------------------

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

CREATE UNIQUE INDEX idx_staging_product_units_barcode
    ON staging_product_units (barcode)
    WHERE barcode IS NOT NULL;

CREATE UNIQUE INDEX idx_staging_product_units_one_base
    ON staging_product_units (temp_product_id)
    WHERE is_base_unit = 1;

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

CREATE INDEX idx_batch_closings_business_date
    ON batch_closings (business_date, status);

CREATE INDEX idx_staging_events_status_business_date
    ON staging_events (status, business_date);

CREATE INDEX idx_applied_events_device
    ON applied_events (device_id, applied_at);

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

CREATE TRIGGER trg_staging_events_reject_delete
BEFORE DELETE ON staging_events
BEGIN
    SELECT RAISE(ABORT, 'staging_events: DELETE ditolak (karantina)');
END;

CREATE TRIGGER trg_temp_entity_aliases_reject_update
BEFORE UPDATE ON temp_entity_aliases
BEGIN
    SELECT RAISE(ABORT, 'temp_entity_aliases append-only: UPDATE ditolak');
END;

CREATE TRIGGER trg_temp_entity_aliases_reject_delete
BEFORE DELETE ON temp_entity_aliases
BEGIN
    SELECT RAISE(ABORT, 'temp_entity_aliases append-only: DELETE ditolak');
END;

CREATE TRIGGER trg_applied_events_reject_update
BEFORE UPDATE ON applied_events
BEGIN
    SELECT RAISE(ABORT, 'applied_events append-only: UPDATE ditolak');
END;

CREATE TRIGGER trg_applied_events_reject_delete
BEFORE DELETE ON applied_events
BEGIN
    SELECT RAISE(ABORT, 'applied_events append-only: DELETE ditolak');
END;

------------------------------------------------------------------------------
-- Migrasi v006: hapus permanen staf & perangkat (soft delete, 24 Des 2026).
-- Hard delete tidak mungkin karena `staff_users`/`paired_devices` dirujuk
-- `ON DELETE RESTRICT`. `deleted_at` diisi sekali (NULL -> nilai) dan baris
-- tetap tersimpan sebagai riwayat; UUID tidak boleh dipakai ulang.
-- `staff_users.name` unik hanya untuk baris hidup; `paired_devices.device_code`
-- tetap unik global. Perangkat hanya boleh dihapus bila sudah dicabut atau
-- belum pernah terpasang.
------------------------------------------------------------------------------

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

INSERT INTO staff_users__rebuild (
    id, name, role, pin_hash, pin_salt, failed_attempts,
    locked_until, is_active, deleted_at, created_at, updated_at
)
SELECT
    id, name, role, pin_hash, pin_salt, failed_attempts,
    locked_until, is_active, NULL, created_at, updated_at
FROM staff_users;

DROP TABLE staff_users;

ALTER TABLE staff_users__rebuild RENAME TO staff_users;

CREATE UNIQUE INDEX idx_staff_users_live_name
    ON staff_users (name)
    WHERE deleted_at IS NULL;

CREATE TRIGGER trg_staff_users_reject_delete
BEFORE DELETE ON staff_users
BEGIN
    SELECT RAISE(ABORT, 'staff_users: hapus fisik ditolak, pakai deleted_at');
END;

CREATE TRIGGER trg_staff_users_deleted_at_once
BEFORE UPDATE OF deleted_at ON staff_users
WHEN OLD.deleted_at IS NOT NULL AND NEW.deleted_at IS NOT OLD.deleted_at
BEGIN
    SELECT RAISE(ABORT, 'staff_users: deleted_at dikunci');
END;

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

DROP TABLE paired_devices;

ALTER TABLE paired_devices__rebuild RENAME TO paired_devices;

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

CREATE TRIGGER trg_paired_devices_reject_delete
BEFORE DELETE ON paired_devices
BEGIN
    SELECT RAISE(ABORT, 'paired_devices: hapus fisik ditolak, pakai deleted_at');
END;

-------------------------------------------------------------------------------
-- v007: master pemasok + dokumen pembelian berbatch
-------------------------------------------------------------------------------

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

CREATE INDEX idx_purchases_business_date
    ON purchases (business_date);

CREATE INDEX idx_purchases_supplier_id
    ON purchases (supplier_id);

CREATE INDEX idx_purchase_items_product_id
    ON purchase_items (product_id);

CREATE TRIGGER trg_purchases_reject_update
BEFORE UPDATE ON purchases
BEGIN
    SELECT RAISE(ABORT, 'purchases append-only: UPDATE ditolak');
END;

CREATE TRIGGER trg_purchases_reject_delete
BEFORE DELETE ON purchases
BEGIN
    SELECT RAISE(ABORT, 'purchases append-only: DELETE ditolak');
END;

CREATE TRIGGER trg_purchase_items_reject_update
BEFORE UPDATE ON purchase_items
BEGIN
    SELECT RAISE(ABORT, 'purchase_items append-only: UPDATE ditolak');
END;

CREATE TRIGGER trg_purchase_items_reject_delete
BEFORE DELETE ON purchase_items
BEGIN
    SELECT RAISE(ABORT, 'purchase_items append-only: DELETE ditolak');
END;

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

DROP TABLE staging_events;

ALTER TABLE staging_events__rebuild RENAME TO staging_events;

CREATE INDEX idx_staging_events_status_business_date
    ON staging_events (status, business_date);

CREATE TRIGGER trg_staging_events_reject_delete
BEFORE DELETE ON staging_events
BEGIN
    SELECT RAISE(ABORT, 'staging_events: DELETE ditolak (karantina)');
END;

------------------------------------------------------------------------------
-- v008: harga beli opsional + draf restok yang tahan tutup
------------------------------------------------------------------------------

ALTER TABLE product_units
    ADD COLUMN buy_price INTEGER NOT NULL DEFAULT 0 CHECK (buy_price >= 0);

ALTER TABLE purchase_items
    ADD COLUMN sell_price INTEGER NOT NULL DEFAULT 0 CHECK (sell_price >= 0);

CREATE TABLE restock_draft_meta (
    id           TEXT PRIMARY KEY NOT NULL CHECK (id = 'current'),
    supplier     TEXT NOT NULL DEFAULT '',
    warehouse_id TEXT REFERENCES warehouses (id) ON DELETE SET NULL,
    updated_at   TEXT NOT NULL
) STRICT;

CREATE TABLE restock_draft_lines (
    line_no         INTEGER PRIMARY KEY NOT NULL CHECK (line_no >= 1),
    product_id      TEXT NOT NULL REFERENCES products (id) ON DELETE CASCADE,
    product_unit_id TEXT NOT NULL REFERENCES product_units (id) ON DELETE CASCADE,
    qty             INTEGER NOT NULL CHECK (qty > 0),
    unit_cost       INTEGER NOT NULL CHECK (unit_cost >= 0),
    sell_price      INTEGER NOT NULL DEFAULT 0 CHECK (sell_price >= 0),
    note            TEXT,
    created_at      TEXT NOT NULL
) STRICT;
