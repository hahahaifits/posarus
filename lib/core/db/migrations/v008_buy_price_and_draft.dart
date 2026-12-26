/// Migrasi skema v008: harga beli opsional + draf restok yang tahan tutup.
///
/// Tiga kebutuhan pemilik dipenuhi di sini:
/// - `product_units.buy_price` menyimpan harga beli master per satuan.
///   Nilainya opsional (`0` berarti belum diisi), sama seperti `sell_price`.
/// - `purchase_items.sell_price` menyimpan harga jual yang dipakai saat baris
///   restok dicatat, sehingga riwayat pembelian tidak kehilangan konteks.
/// - `restock_draft_meta` + `restock_draft_lines` menyimpan draf batch restok
///   di DB SQLCipher lokal agar bertahan saat layar ditutup atau aplikasi
///   dimatikan. Draf bukan dokumen resmi, jadi barisnya boleh diubah/dihapus.
///
/// `0` dipakai sebagai penanda "belum diisi" karena rupiah 0 bukan harga yang
/// sah untuk dijual/dibeli. Semua nilai uang tetap `INTEGER`.
library;

/// Versi skema setelah v008 diterapkan di `PRAGMA user_version`.
const int v008Version = 8;

/// Harga beli master per satuan (opsional, `0` = belum diisi).
const String v008AddBuyPriceSql = r'''
ALTER TABLE product_units
    ADD COLUMN buy_price INTEGER NOT NULL DEFAULT 0 CHECK (buy_price >= 0);
''';

/// Snapshot harga jual per baris pembelian.
const String v008AddPurchaseSellPriceSql = r'''
ALTER TABLE purchase_items
    ADD COLUMN sell_price INTEGER NOT NULL DEFAULT 0 CHECK (sell_price >= 0);
''';

/// Header draf restok. Hanya satu draf aktif per toko (`id = 'current'`).
const String v008CreateRestockDraftMetaSql = r'''
CREATE TABLE restock_draft_meta (
    id           TEXT PRIMARY KEY NOT NULL CHECK (id = 'current'),
    supplier     TEXT NOT NULL DEFAULT '',
    warehouse_id TEXT REFERENCES warehouses (id) ON DELETE SET NULL,
    updated_at   TEXT NOT NULL
) STRICT;
''';

/// Baris draf restok, urut berdasarkan `line_no`.
const String v008CreateRestockDraftLinesSql = r'''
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
''';

/// Statement v008 sesuai urutan di `docs/schema_v2.sql`.
const List<String> v008Statements = [
  v008AddBuyPriceSql,
  v008AddPurchaseSellPriceSql,
  v008CreateRestockDraftMetaSql,
  v008CreateRestockDraftLinesSql,
];
