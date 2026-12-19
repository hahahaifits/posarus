/// DDL lapisan DOKUMEN + trigger imutabilitas (selaras dengan
/// `docs/schema_v2.sql`).
library;

const List<String> docsStatements = [
  r'''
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
    -- Diisi saat void: admin yang menyetujui dengan PIN.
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
''',
  r'''
CREATE INDEX idx_transactions_created_at_status
    ON transactions (created_at, status);
''',
  r'''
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
''',
  r'''
CREATE INDEX idx_transaction_items_transaction_id
    ON transaction_items (transaction_id);
''',
  r'''
CREATE INDEX idx_transaction_items_product_id
    ON transaction_items (product_id);
''',
  r'''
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
''',
  r'''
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
''',
  r'''
CREATE INDEX idx_stock_transfer_items_transfer_id
    ON stock_transfer_items (transfer_id);
''',
  r'''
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
''',
  r'''
CREATE INDEX idx_audit_log_created_at
    ON audit_log (created_at);
''',
  r'''
CREATE INDEX idx_audit_log_entity
    ON audit_log (entity_type, entity_id);
''',
  r'''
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
''',
  r'''
CREATE TRIGGER trg_transactions_reject_delete
BEFORE DELETE ON transactions
BEGIN
    SELECT RAISE(ABORT, 'transactions: DELETE ditolak (dokumen append-only)');
END;
''',
  r'''
CREATE TRIGGER trg_transaction_items_reject_update
BEFORE UPDATE ON transaction_items
BEGIN
    SELECT RAISE(ABORT, 'transaction_items: UPDATE ditolak (dokumen append-only)');
END;
''',
  r'''
CREATE TRIGGER trg_transaction_items_reject_delete
BEFORE DELETE ON transaction_items
BEGIN
    SELECT RAISE(ABORT, 'transaction_items: DELETE ditolak (dokumen append-only)');
END;
''',
  r'''
CREATE TRIGGER trg_stock_transfers_completed_reject_update
BEFORE UPDATE ON stock_transfers
WHEN OLD.status = 'completed'
BEGIN
    SELECT RAISE(ABORT, 'stock_transfers: transfer completed tidak boleh diubah');
END;
''',
  r'''
CREATE TRIGGER trg_stock_transfers_completed_reject_delete
BEFORE DELETE ON stock_transfers
WHEN OLD.status = 'completed'
BEGIN
    SELECT RAISE(ABORT, 'stock_transfers: transfer completed tidak boleh dihapus');
END;
''',
  r'''
CREATE TRIGGER trg_stock_transfer_items_completed_reject_insert
BEFORE INSERT ON stock_transfer_items
WHEN (SELECT status FROM stock_transfers WHERE id = NEW.transfer_id) = 'completed'
BEGIN
    SELECT RAISE(ABORT, 'stock_transfer_items: transfer completed tidak boleh ditambah item');
END;
''',
  r'''
CREATE TRIGGER trg_stock_transfer_items_completed_reject_update
BEFORE UPDATE ON stock_transfer_items
WHEN (SELECT status FROM stock_transfers WHERE id = OLD.transfer_id) = 'completed'
  OR (SELECT status FROM stock_transfers WHERE id = NEW.transfer_id) = 'completed'
BEGIN
    SELECT RAISE(ABORT, 'stock_transfer_items: item transfer completed tidak boleh diubah');
END;
''',
  r'''
CREATE TRIGGER trg_stock_transfer_items_completed_reject_delete
BEFORE DELETE ON stock_transfer_items
WHEN (SELECT status FROM stock_transfers WHERE id = OLD.transfer_id) = 'completed'
BEGIN
    SELECT RAISE(ABORT, 'stock_transfer_items: item transfer completed tidak boleh dihapus');
END;
''',
  r'''
CREATE TRIGGER trg_audit_log_reject_update
BEFORE UPDATE ON audit_log
BEGIN
    SELECT RAISE(ABORT, 'audit_log: UPDATE ditolak (append-only)');
END;
''',
  r'''
CREATE TRIGGER trg_audit_log_reject_delete
BEFORE DELETE ON audit_log
BEGIN
    SELECT RAISE(ABORT, 'audit_log: DELETE ditolak (append-only)');
END;
''',
];
