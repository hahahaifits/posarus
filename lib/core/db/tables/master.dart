/// DDL lapisan MASTER (selaras dengan `docs/schema_v2.sql`).
///
/// Setiap string adalah satu statement utuh. Teks harus tetap identik dengan
/// sumber utama skema; tes `test/db/schema_contract_test.dart` membandingkannya
/// baris demi baris (setelah normalisasi spasi + komentar).
library;

const List<String> masterStatements = [
  r'''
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
''',
  r'''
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
''',
  r'''
CREATE UNIQUE INDEX idx_product_units_one_base_per_product
    ON product_units (product_id)
    WHERE is_base_unit = 1;
''',
  r'''
CREATE INDEX idx_product_units_product_id
    ON product_units (product_id);
''',
  r'''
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
''',
  r'''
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
''',
  r'''
CREATE TABLE warehouses (
    id         TEXT    PRIMARY KEY NOT NULL,
    name       TEXT    NOT NULL UNIQUE,
    is_default INTEGER NOT NULL DEFAULT 0 CHECK (is_default IN (0, 1)),
    is_active  INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
    created_at TEXT    NOT NULL,
    updated_at TEXT    NOT NULL
) STRICT;
''',
  r'''
CREATE UNIQUE INDEX idx_warehouses_one_default
    ON warehouses (is_default)
    WHERE is_default = 1;
''',
  r'''
CREATE TABLE settings (
    id         TEXT PRIMARY KEY NOT NULL,
    "key"      TEXT NOT NULL UNIQUE,
    value      TEXT NOT NULL,
    updated_at TEXT NOT NULL
) STRICT;
''',
];
