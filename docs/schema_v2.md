# Skema DB v2 (`docs/schema_v2.sql`)

Dokumen ini diturunkan langsung dari `docs/schema_v2.sql`. Jika salah satu
berubah, keduanya wajib diubah dalam commit yang sama. Bila ada perbedaan,
`docs/schema_v2.sql` adalah sumber utama yang dijalankan di tes.

## Konvensi

| Hal | Aturan |
|---|---|
| ID | `TEXT PRIMARY KEY` berisi UUIDv7 |
| Waktu | `TEXT` ISO-8601 UTC, contoh `2026-12-19T03:04:05.000Z` |
| Uang & qty | `INTEGER` (rupiah utuh / satuan terkecil); tidak ada `REAL` |
| Tabel | `STRICT`; semua kolom bertipe `INTEGER`/`TEXT`, nilai non-`INTEGER` ditolak pada kolom `INTEGER` |
| PRAGMA | Tidak ada `PRAGMA key` di file `.sql`. Pemanggil: `key` -> `foreign_keys = ON` -> `journal_mode = WAL` |
| Nama tabel/kolom | Huruf kecil, `snake_case` |

## Cache vs sumber kebenaran

| Data | Sumber kebenaran | Cache turunan |
|---|---|---|
| Qty global per produk | `SUM(stock_movements.qty_delta)` | `products.stock_qty` |
| Nilai persediaan global per produk | `SUM(stock_movements.value_delta)` | `products.stock_value` (`CHECK >= 0`) |
| Qty per gudang | `SUM(stock_movements.qty_delta)` dengan `warehouse_id` tertentu | Tidak ada kolom cache |
| Nilai persediaan per gudang | Tidak dilacak terpisah; `value_delta` tetap per gudang di buku besar | Tidak ada |

`lib/core/db/db_audit.dart` (Bagian 3) wajib mencocokkan `products.stock_qty`
dan `products.stock_value` dengan agregat `stock_movements`. Cache hanya boleh
ditulis dalam DB transaction yang sama dengan mutasi baru.

## Lapisan master

### `products`

| Kolom | Tipe | Null | Default | Constraint |
|---|---|---|---|---|
| `id` | `TEXT` | tidak | — | PK |
| `sku` | `TEXT` | ya | — | `UNIQUE` |
| `name` | `TEXT` | tidak | — | — |
| `category` | `TEXT` | ya | — | — |
| `is_active` | `INTEGER` | tidak | `1` | `CHECK (is_active IN (0,1))` |
| `cost_known` | `INTEGER` | tidak | `0` | `CHECK (cost_known IN (0,1))` |
| `stock_qty` | `INTEGER` | tidak | `0` | Cache global; boleh negatif |
| `stock_value` | `INTEGER` | tidak | `0` | `CHECK (stock_value >= 0)`; cache global |
| `last_cost` | `INTEGER` | tidak | `0` | `CHECK (last_cost >= 0)` |
| `created_at` | `TEXT` | tidak | — | — |
| `updated_at` | `TEXT` | tidak | — | — |

### `product_units`

| Kolom | Tipe | Null | Default | Constraint |
|---|---|---|---|---|
| `id` | `TEXT` | tidak | — | PK |
| `product_id` | `TEXT` | tidak | — | FK -> `products.id` `ON DELETE CASCADE` |
| `name` | `TEXT` | tidak | — | — |
| `barcode` | `TEXT` | ya | — | `UNIQUE` |
| `conversion_factor` | `INTEGER` | tidak | — | `CHECK (conversion_factor > 0)` |
| `is_base_unit` | `INTEGER` | tidak | `0` | `CHECK (is_base_unit IN (0,1))` |
| `created_at` | `TEXT` | tidak | — | — |
| `updated_at` | `TEXT` | tidak | — | — |

Constraint tabel: `CHECK (is_base_unit = 0 OR conversion_factor = 1)`.

Aturan barcode: **hanya** di `product_units.barcode`; tidak ada
`products.barcode` dan tidak ada `idx_products_barcode`.

### `customers`

Tabel ada, UI ditunda.

| Kolom | Tipe | Null | Default | Constraint |
|---|---|---|---|---|
| `id` | `TEXT` | tidak | — | PK |
| `name` | `TEXT` | tidak | — | — |
| `phone` | `TEXT` | ya | — | — |
| `address` | `TEXT` | ya | — | — |
| `notes` | `TEXT` | ya | — | — |
| `is_active` | `INTEGER` | tidak | `1` | `CHECK (is_active IN (0,1))` |
| `created_at` | `TEXT` | tidak | — | — |
| `updated_at` | `TEXT` | tidak | — | — |

### `staff_users`

| Kolom | Tipe | Null | Default | Constraint |
|---|---|---|---|---|
| `id` | `TEXT` | tidak | — | PK |
| `name` | `TEXT` | tidak | — | `UNIQUE` |
| `role` | `TEXT` | tidak | — | `CHECK (role IN ('admin','cashier'))` |
| `pin_hash` | `TEXT` | tidak | — | Hash PIN per user |
| `pin_salt` | `TEXT` | tidak | — | Salt PIN per user |
| `failed_attempts` | `INTEGER` | tidak | `0` | `CHECK (failed_attempts >= 0)` |
| `locked_until` | `TEXT` | ya | — | Waktu UTC batas kunci |
| `is_active` | `INTEGER` | tidak | `1` | `CHECK (is_active IN (0,1))` |
| `created_at` | `TEXT` | tidak | — | — |
| `updated_at` | `TEXT` | tidak | — | — |

### `warehouses`

| Kolom | Tipe | Null | Default | Constraint |
|---|---|---|---|---|
| `id` | `TEXT` | tidak | — | PK |
| `name` | `TEXT` | tidak | — | `UNIQUE` |
| `is_default` | `INTEGER` | tidak | `0` | `CHECK (is_default IN (0,1))` |
| `is_active` | `INTEGER` | tidak | `1` | `CHECK (is_active IN (0,1))` |
| `created_at` | `TEXT` | tidak | — | — |
| `updated_at` | `TEXT` | tidak | — | — |

Indeks unik parsial `idx_warehouses_one_default` memastikan maksimal satu
gudang default. Setup wajib membuat tepat satu gudang default.

### `settings`

Key-value toko. Nama kolom `key` dikutip di SQL karena kata kunci SQLite.

| Kolom | Tipe | Null | Default | Constraint |
|---|---|---|---|---|
| `id` | `TEXT` | tidak | — | PK |
| `key` | `TEXT` | tidak | — | `UNIQUE` |
| `value` | `TEXT` | tidak | — | — |
| `updated_at` | `TEXT` | tidak | — | — |

Kunci yang dipakai aplikasi: `store_name`, `store_timezone`, `device_code`
(4 karakter), dan `last_invoice_seq`. Waktu `created_at` tidak disimpan di sini;
gunakan `updated_at`.

## Lapisan buku besar (append-only)

### `stock_movements`

| Kolom | Tipe | Null | Default | Constraint |
|---|---|---|---|---|
| `id` | `TEXT` | tidak | — | PK |
| `product_id` | `TEXT` | tidak | — | FK -> `products.id` `ON DELETE RESTRICT` |
| `warehouse_id` | `TEXT` | tidak | — | FK -> `warehouses.id` `ON DELETE RESTRICT` |
| `movement_type` | `TEXT` | tidak | — | `CHECK IN ('opening','purchase','sale','void_sale','adjustment','transfer_out','transfer_in')` |
| `qty_delta` | `INTEGER` | tidak | — | Bertanda; negatif = keluar |
| `value_delta` | `INTEGER` | tidak | — | Bertanda; negatif = nilai keluar |
| `ref_type` | `TEXT` | tidak | — | `CHECK IN ('opening','purchase','transaction','transfer','adjustment')` |
| `ref_id` | `TEXT` | ya | — | ID dokumen sumber; `NULL` hanya untuk `opening` |
| `created_by` | `TEXT` | ya | — | FK -> `staff_users.id` `ON DELETE RESTRICT` |
| `created_at` | `TEXT` | tidak | — | — |
| `note` | `TEXT` | ya | — | — |

Trigger menolak perubahan dan penghapusan:

- `trg_stock_movements_reject_update` — `BEFORE UPDATE`, `RAISE(ABORT, ...)`.
- `trg_stock_movements_reject_delete` — `BEFORE DELETE`, `RAISE(ABORT, ...)`.

Pembelian tidak punya tabel dokumen terpisah pada draf ini. Satu pembelian =
satu DB transaction yang menulis `stock_movements` dengan `ref_type =
'purchase'` dan `ref_id` UUIDv7 yang sama untuk seluruh baris, ditambah
`audit_log` dengan `entity_id = ref_id`. Penjualan memakai
`ref_type = 'transaction'` dan `ref_id = transactions.id`.

## Lapisan dokumen

### `transactions`

| Kolom | Tipe | Null | Default | Constraint |
|---|---|---|---|---|
| `id` | `TEXT` | tidak | — | PK |
| `invoice_number` | `TEXT` | tidak | — | `UNIQUE`; format `{4char}-{yymmdd}-{urutan}` |
| `warehouse_id` | `TEXT` | tidak | — | FK -> `warehouses.id` `ON DELETE RESTRICT` |
| `customer_id` | `TEXT` | ya | — | FK -> `customers.id` `ON DELETE SET NULL` |
| `staff_id` | `TEXT` | tidak | — | FK -> `staff_users.id` `ON DELETE RESTRICT` |
| `status` | `TEXT` | tidak | `'completed'` | `CHECK IN ('completed','voided')` |
| `payment_method` | `TEXT` | tidak | — | `CHECK IN ('cash','qris','transfer')` |
| `total_amount` | `INTEGER` | tidak | — | `CHECK (total_amount >= 0)` |
| `paid_amount` | `INTEGER` | tidak | — | `CHECK (paid_amount >= 0)` |
| `change_amount` | `INTEGER` | tidak | — | `CHECK (change_amount >= 0)` |
| `approved_by` | `TEXT` | ya | — | FK -> `staff_users.id`; wajib saat `voided` |
| `voided_at` | `TEXT` | ya | — | Wajib saat `voided` |
| `void_reason` | `TEXT` | ya | — | — |
| `created_at` | `TEXT` | tidak | — | — |
| `updated_at` | `TEXT` | tidak | — | — |

Constraint tabel:

- `CHECK (paid_amount = total_amount + change_amount)`
- `CHECK (status <> 'voided' OR approved_by IS NOT NULL)`
- `CHECK (status <> 'voided' OR voided_at IS NOT NULL)`
- `CHECK (invoice_number GLOB '<pola>')` dengan pola:
  `[0-9A-Za-z]{4}-[0-9]{6}-[0-9][0-9]*`

`invoice_number` memakai `yymmdd` menurut zona waktu toko, sedangkan
`created_at`/`voided_at` disimpan UTC.

### `transaction_items`

| Kolom | Tipe | Null | Default | Constraint |
|---|---|---|---|---|
| `id` | `TEXT` | tidak | — | PK |
| `transaction_id` | `TEXT` | tidak | — | FK -> `transactions.id` `ON DELETE RESTRICT` |
| `product_id` | `TEXT` | tidak | — | FK -> `products.id` `ON DELETE RESTRICT` |
| `product_unit_id` | `TEXT` | tidak | — | FK -> `product_units.id` `ON DELETE RESTRICT` |
| `qty` | `INTEGER` | tidak | — | `CHECK (qty > 0)` |
| `conversion_factor` | `INTEGER` | tidak | — | `CHECK (conversion_factor > 0)`; snapshot |
| `qty_base` | `INTEGER` | tidak | — | `CHECK (qty_base > 0)` |
| `unit_price` | `INTEGER` | tidak | — | `CHECK (unit_price >= 0)` |
| `line_total` | `INTEGER` | tidak | — | `CHECK (line_total >= 0)` |
| `value_applied` | `INTEGER` | tidak | — | `CHECK (value_applied >= 0)`; nilai persediaan terpakai |
| `created_at` | `TEXT` | tidak | — | — |

Constraint tabel:

- `CHECK (qty_base = qty * conversion_factor)`
- `CHECK (line_total = qty * unit_price)`

`value_applied` wajib disimpan di baris; `post_void` mengembalikan nilai tepat
sebesar kolom ini, bukan menghitung ulang dari harga saat ini.

### `stock_transfers`

| Kolom | Tipe | Null | Default | Constraint |
|---|---|---|---|---|
| `id` | `TEXT` | tidak | — | PK |
| `from_warehouse_id` | `TEXT` | tidak | — | FK -> `warehouses.id` `ON DELETE RESTRICT` |
| `to_warehouse_id` | `TEXT` | tidak | — | FK -> `warehouses.id` `ON DELETE RESTRICT` |
| `status` | `TEXT` | tidak | `'draft'` | `CHECK IN ('draft','completed')` |
| `created_by` | `TEXT` | tidak | — | FK -> `staff_users.id` `ON DELETE RESTRICT` |
| `completed_at` | `TEXT` | ya | — | Wajib saat `completed` |
| `note` | `TEXT` | ya | — | — |
| `created_at` | `TEXT` | tidak | — | — |
| `updated_at` | `TEXT` | tidak | — | — |

Constraint tabel:

- `CHECK (from_warehouse_id <> to_warehouse_id)`
- `CHECK (status = 'draft' OR completed_at IS NOT NULL)`

### `stock_transfer_items`

| Kolom | Tipe | Null | Default | Constraint |
|---|---|---|---|---|
| `id` | `TEXT` | tidak | — | PK |
| `transfer_id` | `TEXT` | tidak | — | FK -> `stock_transfers.id` `ON DELETE CASCADE` |
| `product_id` | `TEXT` | tidak | — | FK -> `products.id` `ON DELETE RESTRICT` |
| `product_unit_id` | `TEXT` | tidak | — | FK -> `product_units.id` `ON DELETE RESTRICT` |
| `qty` | `INTEGER` | tidak | — | `CHECK (qty > 0)` |
| `conversion_factor` | `INTEGER` | tidak | — | `CHECK (conversion_factor > 0)`; snapshot |
| `qty_base` | `INTEGER` | tidak | — | `CHECK (qty_base > 0)` |
| `created_at` | `TEXT` | tidak | — | — |

Constraint tabel: `CHECK (qty_base = qty * conversion_factor)`.

Transfer `draft` tidak menyentuh stok. Transfer `completed` menulis dua mutasi
(`transfer_out`, `transfer_in`) dengan `ref_id` yang sama dalam satu DB
transaction. Transfer tidak bisa dibatalkan; koreksi lewat transfer balik.

### `audit_log`

| Kolom | Tipe | Null | Default | Constraint |
|---|---|---|---|---|
| `id` | `TEXT` | tidak | — | PK |
| `event_type` | `TEXT` | tidak | — | — |
| `entity_type` | `TEXT` | ya | — | — |
| `entity_id` | `TEXT` | ya | — | — |
| `actor_id` | `TEXT` | ya | — | FK -> `staff_users.id` `ON DELETE RESTRICT` |
| `approved_by` | `TEXT` | ya | — | FK -> `staff_users.id` `ON DELETE RESTRICT` |
| `details` | `TEXT` | ya | — | JSON bebas |
| `created_at` | `TEXT` | tidak | — | — |

## Daftar indeks

| Nama | Tabel | Kolom | Catatan |
|---|---|---|---|
| `idx_product_units_one_base_per_product` | `product_units` | `(product_id)` | Unik parsial `WHERE is_base_unit = 1` |
| `idx_product_units_product_id` | `product_units` | `(product_id)` | — |
| `idx_warehouses_one_default` | `warehouses` | `(is_default)` | Unik parsial `WHERE is_default = 1` |
| `idx_stock_movements_product_warehouse_created_at` | `stock_movements` | `(product_id, warehouse_id, created_at)` | Wajib |
| `idx_stock_movements_ref_id` | `stock_movements` | `(ref_id)` | Wajib |
| `idx_transactions_created_at_status` | `transactions` | `(created_at, status)` | Wajib |
| `idx_transaction_items_transaction_id` | `transaction_items` | `(transaction_id)` | Wajib |
| `idx_transaction_items_product_id` | `transaction_items` | `(product_id)` | Wajib |
| `idx_stock_transfer_items_transfer_id` | `stock_transfer_items` | `(transfer_id)` | — |
| `idx_audit_log_created_at` | `audit_log` | `(created_at)` | — |
| `idx_audit_log_entity` | `audit_log` | `(entity_type, entity_id)` | — |

Indeks otomatis tambahan dibuat SQLite untuk setiap `PRIMARY KEY` dan `UNIQUE`.

## Trigger

| Nama | Tabel | Kejadian | Efek |
|---|---|---|---|
| `trg_stock_movements_reject_update` | `stock_movements` | `BEFORE UPDATE` | `RAISE(ABORT, 'stock_movements append-only: UPDATE ditolak')` |
| `trg_stock_movements_reject_delete` | `stock_movements` | `BEFORE DELETE` | `RAISE(ABORT, 'stock_movements append-only: DELETE ditolak')` |

## Relasi ringkas

```text
products 1---N product_units
products 1---N stock_movements
products 1---N transaction_items
warehouses 1---N stock_movements
warehouses 1---N transactions
warehouses 1---N stock_transfers (from/to)
staff_users 1---N transactions (staff_id, approved_by)
staff_users 1---N stock_transfers (created_by)
staff_users 1---N audit_log (actor_id, approved_by)
transactions 1---N transaction_items
stock_transfers 1---N stock_transfer_items
customers 1---N transactions
```

Tidak ada kolom `barcode` di `products`. Tidak ada kolom cache qty per gudang.
