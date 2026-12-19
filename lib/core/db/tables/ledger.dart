/// DDL lapisan BUKU BESAR append-only (selaras dengan `docs/schema_v2.sql`).
library;

const List<String> ledgerStatements = [
  r'''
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
''',
  r'''
CREATE INDEX idx_stock_movements_product_warehouse_created_at
    ON stock_movements (product_id, warehouse_id, created_at);
''',
  r'''
CREATE INDEX idx_stock_movements_ref_id
    ON stock_movements (ref_id);
''',
  r'''
CREATE TRIGGER trg_stock_movements_reject_update
BEFORE UPDATE ON stock_movements
BEGIN
    SELECT RAISE(ABORT, 'stock_movements append-only: UPDATE ditolak');
END;
''',
  r'''
CREATE TRIGGER trg_stock_movements_reject_delete
BEFORE DELETE ON stock_movements
BEGIN
    SELECT RAISE(ABORT, 'stock_movements append-only: DELETE ditolak');
END;
''',
];
