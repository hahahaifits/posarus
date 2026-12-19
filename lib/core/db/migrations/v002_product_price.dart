/// Migrasi skema v002: harga jual default per satuan.
///
/// Skema v001 tidak punya kolom harga jual. Harga disimpan di
/// `product_units.sell_price` agar tetap `INTEGER`, dijaga `CHECK`, dan tidak
/// memakai key `settings` yang bisa yatim. `transaction_items.unit_price`
/// tetap menjadi snapshot harga saat transaksi.
library;

/// Versi skema setelah v002 diterapkan di `PRAGMA user_version`.
const int v002Version = 2;

/// Statement v002. `ALTER TABLE` dipakai agar data v001 tidak hilang.
const List<String> v002Statements = [
  r'''
ALTER TABLE product_units
    ADD COLUMN sell_price INTEGER NOT NULL DEFAULT 0 CHECK (sell_price >= 0);
''',
];
