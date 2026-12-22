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
