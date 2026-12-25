# Skema DB v2 (`docs/schema_v2.sql`)

Dokumen ini diturunkan langsung dari `docs/schema_v2.sql`. Jika salah satu
berubah, keduanya wajib diubah dalam commit yang sama. Bila ada perbedaan,
`docs/schema_v2.sql` adalah sumber utama yang dijalankan di tes.

Status 24 Des 2026: migrator berhenti di **v006** (hapus permanen staf &
perangkat lewat `deleted_at`). v005 (lapisan karantina Track Pemisahan 2
Aplikasi, ADR `0006`) sudah aktif: tabel, mesin replay + audit ulang +
rollback, entry point/UI impor, dan Tutup Buku ada di `lib/domain/sync/` dan
`lib/features/audit/`.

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

Constraint tabel: `CHECK (stock_qty > 0 OR stock_value = 0)` — jika qty global
`<= 0` maka nilai persediaan wajib `0`.

### `product_units`

| Kolom | Tipe | Null | Default | Constraint |
|---|---|---|---|---|
| `id` | `TEXT` | tidak | — | PK |
| `product_id` | `TEXT` | tidak | — | FK -> `products.id` `ON DELETE CASCADE` |
| `name` | `TEXT` | tidak | — | — |
| `barcode` | `TEXT` | ya | — | `UNIQUE` |
| `conversion_factor` | `INTEGER` | tidak | — | `CHECK (conversion_factor > 0)` |
| `is_base_unit` | `INTEGER` | tidak | `0` | `CHECK (is_base_unit IN (0,1))` |
| `sell_price` | `INTEGER` | tidak | `0` | `CHECK (sell_price >= 0)`; ditambahkan migrasi v002 |
| `created_at` | `TEXT` | tidak | — | — |
| `updated_at` | `TEXT` | tidak | — | — |

Constraint tabel: `CHECK (is_base_unit = 0 OR conversion_factor = 1)`.

`sell_price` adalah harga jual default per satuan dalam rupiah utuh. Harga ini
hanya master; `transaction_items.unit_price` tetap menyimpan snapshot harga
saat transaksi dibuat sehingga perubahan harga tidak mengubah dokumen lama.

Indeks unik parsial `idx_product_units_one_base_per_product` menjamin
**maksimal** satu unit dasar per produk di level DB. Jaminan **tepat satu**
unit dasar (dan `conversion_factor = 1`) ada di service pembuatan produk, bukan
di skema.

Aturan barcode: **hanya** di `product_units.barcode`; tidak ada
`products.barcode` dan tidak ada `idx_products_barcode`.

### `customers`

Tabel ada; UI pelanggan dan struk WhatsApp menyusul (backlog).

| Kolom | Tipe | Null | Default | Constraint |
|---|---|---|---|---|
| `id` | `TEXT` | tidak | — | PK |
| `name` | `TEXT` | tidak | — | — |
| `phone` | `TEXT` | ya | — | `CHECK` baku `628...` (10-15 digit, hanya angka); indeks unik parsial `idx_customers_phone` |
| `address` | `TEXT` | ya | — | — |
| `notes` | `TEXT` | ya | — | — |
| `is_active` | `INTEGER` | tidak | `1` | `CHECK (is_active IN (0,1))` |
| `created_at` | `TEXT` | tidak | — | — |
| `updated_at` | `TEXT` | tidak | — | — |

Nomor HP disimpan baku `628...` tanpa `+`, spasi, atau tanda hubung. Indeks
unik parsial hanya berlaku untuk nilai non-`NULL`, jadi pelanggan tanpa nomor
tetap boleh banyak. Migrasi **v003** menormalkan data lama lewat
`normalizePhoneNumber`: nilai yang tidak valid (kosong, nomor rumah, panjang
di luar 10-15 digit) menjadi `NULL`, dan bila beberapa baris menjadi nomor
yang sama, baris dengan `rowid` terkecil dipertahankan sedangkan sisanya
`NULL`. Kebijakan ini menjaga migrasi tidak pernah gagal karena data lama.

### `staff_users`

| Kolom | Tipe | Null | Default | Constraint |
|---|---|---|---|---|
| `id` | `TEXT` | tidak | — | PK |
| `name` | `TEXT` | tidak | — | Unik hanya untuk baris hidup (`idx_staff_users_live_name`) |
| `role` | `TEXT` | tidak | - | `CHECK (role IN ('owner','admin','warehouse','cashier'))` |
| `pin_hash` | `TEXT` | tidak | — | Hash PIN per user |
| `pin_salt` | `TEXT` | tidak | — | Salt PIN per user |
| `failed_attempts` | `INTEGER` | tidak | `0` | `CHECK (failed_attempts >= 0)` |
| `locked_until` | `TEXT` | ya | — | Waktu UTC batas kunci |
| `is_active` | `INTEGER` | tidak | `1` | `CHECK (is_active IN (0,1))` |
| `deleted_at` | `TEXT` | ya | — | Sekali isi (v006); wajib `is_active = 0` |
| `created_at` | `TEXT` | tidak | — | — |
| `updated_at` | `TEXT` | tidak | — | — |

Role adalah token lowercase di DB; label UI: `owner` = Pemilik, `admin` = Admin,
`warehouse` = Gudang, `cashier` = Kasir. Migrasi **v004** membangun ulang tabel
dengan empat role: seluruh akun `admin` lama dipetakan menjadi `owner`
(superset hak), `cashier` dipertahankan, dan akun seed bernama `Admin` diganti
menjadi `Pemilik` hanya bila nama itu belum dipakai agar `UNIQUE (name)` tidak
pernah dilanggar.

Migrasi **v006** menambahkan `deleted_at` untuk hapus permanen dari daftar
hidup tanpa membuang riwayat:

- Baris staf tidak pernah dihapus fisik (`trg_staff_users_reject_delete`);
  transaksi, struktur, dan audit lama tetap menunjuk UUID yang sama.
- `deleted_at` hanya boleh diisi sekali (`NULL` -> nilai) dan baris yang sudah
  terhapus wajib `is_active = 0`, sehingga staf terhapus tidak bisa masuk atau
  diaktifkan lagi.
- Nama staf hanya unik di antara baris hidup, jadi nama orang baru tidak
  tertahan nama staf lama.
- Staf yang sedang bertugas dan Pemilik aktif terakhir tidak boleh dihapus
  (dijaga `StaffDirectoryService`).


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

`settings` di-upsert berdasarkan `"key"` (bukan `id`), sehingga pemanggil wajib
memakai `INSERT ... ON CONFLICT("key") DO UPDATE`. Nilai `last_invoice_seq`
wajib divalidasi di layer domain sebagai digit non-negatif sebelum ditulis;
skema tidak memaksa tipe angka karena kolomnya `TEXT`.

### `suppliers` (v007)

Master pemasok untuk batch restok. Nama unik agar replay dari perangkat `C&W`
bisa melakukan upsert berdasarkan nama tanpa membuat duplikat.

| Kolom | Tipe | Null | Default | Constraint |
|---|---|---|---|---|
| `id` | `TEXT` | tidak | — | PK |
| `name` | `TEXT` | tidak | — | `UNIQUE`, non-kosong divalidasi domain |
| `phone` | `TEXT` | ya | — | — |
| `address` | `TEXT` | ya | — | — |
| `note` | `TEXT` | ya | — | — |
| `is_active` | `INTEGER` | tidak | `1` | `CHECK (is_active IN (0,1))` |
| `created_at`, `updated_at` | `TEXT` | tidak | — | — |

Pemasok tidak dihapus fisik saat masih dirujuk `purchases`; nonaktifkan dengan
`is_active = 0` agar riwayat tetap terbaca.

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
| `ref_id` | `TEXT` | ya | — | ID dokumen sumber; wajib non-kosong kecuali `ref_type = 'opening'` |
| `created_by` | `TEXT` | ya | — | FK -> `staff_users.id` `ON DELETE RESTRICT` |
| `created_at` | `TEXT` | tidak | — | — |
| `note` | `TEXT` | ya | — | — |

Constraint tabel:
`CHECK (ref_type = 'opening' OR NULLIF(trim(ref_id), '') IS NOT NULL)` —
semua jenis mutasi selain `opening` wajib punya `ref_id` non-kosong.

Trigger menolak perubahan dan penghapusan:

- `trg_stock_movements_reject_update` — `BEFORE UPDATE`, `RAISE(ABORT, ...)`.
- `trg_stock_movements_reject_delete` — `BEFORE DELETE`, `RAISE(ABORT, ...)`.

Satu pembelian = satu DB transaction yang menulis header `purchases`, baris
`purchase_items`, `stock_movements` dengan `ref_type = 'purchase'` dan `ref_id =
purchases.id` yang sama untuk seluruh baris, ditambah `audit_log` dengan
`entity_id = purchases.id`. Penjualan memakai `ref_type = 'transaction'` dan
`ref_id = transactions.id`.

Sejak v007 mutasi pembelian **dijamin idempoten** di level DB: `purchases.id`
adalah kunci idempotensi, seluruh baris dan mutasi memakai `ref_id` yang sama,
dan trigger menolak perubahan/penghapusan dokumen. Retry dengan ID yang sama
mengembalikan hasil lama; payload berbeda untuk ID yang sama ditolak service.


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
| `approved_by` | `TEXT` | ya | — | FK -> `staff_users.id` `ON DELETE RESTRICT`; wajib saat `voided` |
| `voided_at` | `TEXT` | ya | — | Wajib saat `voided` |
| `void_reason` | `TEXT` | ya | — | Wajib non-kosong saat `voided` |
| `created_at` | `TEXT` | tidak | — | — |
| `updated_at` | `TEXT` | tidak | — | — |

Constraint tabel:

- `CHECK (paid_amount = total_amount + change_amount)`
- `CHECK (status <> 'voided' OR approved_by IS NOT NULL)`
- `CHECK (status <> 'voided' OR voided_at IS NOT NULL)`
- `CHECK (status <> 'voided' OR NULLIF(trim(void_reason), '') IS NOT NULL)`
- `CHECK (invoice_number GLOB '<pola>')` dengan gerbang kedua:
  `substr(invoice_number, 13) NOT GLOB '*[^0-9]*'` (seluruh karakter urutan
  wajib digit). Pola `[0-9A-Za-z]{4}-[0-9]{6}-[0-9][0-9]*` di dokumen ini hanya
  **ringkasan** `{4}`/`{6}`; SQL memakai penulisan karakter-per-karakter.

`invoice_number` memakai `yymmdd` menurut zona waktu toko, sedangkan
`created_at`/`voided_at` disimpan UTC.

`id` (UUIDv7) dan timestamp ISO-8601 UTC berakhiran `Z` dijaga di layer domain;
skema **tidak** memvalidasinya lewat regex/GLOB. `approved_by` memakai
`ON DELETE RESTRICT` sehingga staf owner/admin yang pernah menyetujui void
tidak bisa dihapus.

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
| `transfer_id` | `TEXT` | tidak | — | FK -> `stock_transfers.id` `ON DELETE RESTRICT` |
| `product_id` | `TEXT` | tidak | — | FK -> `products.id` `ON DELETE RESTRICT` |
| `product_unit_id` | `TEXT` | tidak | — | FK -> `product_units.id` `ON DELETE RESTRICT` |
| `qty` | `INTEGER` | tidak | — | `CHECK (qty > 0)` |
| `conversion_factor` | `INTEGER` | tidak | — | `CHECK (conversion_factor > 0)`; snapshot |
| `qty_base` | `INTEGER` | tidak | — | `CHECK (qty_base > 0)` |
| `created_at` | `TEXT` | tidak | — | — |

Constraint tabel: `CHECK (qty_base = qty * conversion_factor)`.

Menghapus transfer `draft` wajib menghapus `stock_transfer_items` lebih dulu,
lalu header `stock_transfers` (FK `ON DELETE RESTRICT`). Item milik transfer
`completed` terkunci oleh trigger (lihat §Trigger).

Transfer `draft` tidak menyentuh stok. Transfer `completed` menulis dua mutasi
(`transfer_out`, `transfer_in`) dengan `ref_id` yang sama dalam satu DB
transaction. Transfer tidak bisa dibatalkan; koreksi lewat transfer balik.

### `purchases` (v007)

Header batch restok. `id` adalah UUIDv7 yang juga dipakai sebagai
`stock_movements.ref_id` dan kunci idempotensi.

| Kolom | Tipe | Null | Default | Constraint |
|---|---|---|---|---|
| `id` | `TEXT` | tidak | — | PK; UUIDv7 |
| `supplier_id` | `TEXT` | tidak | — | FK -> `suppliers.id` `ON DELETE RESTRICT` |
| `warehouse_id` | `TEXT` | tidak | — | FK -> `warehouses.id` `ON DELETE RESTRICT` |
| `staff_id` | `TEXT` | tidak | — | FK -> `staff_users.id` `ON DELETE RESTRICT` |
| `business_date` | `TEXT` | tidak | — | `YYYY-MM-DD` (zona toko) |
| `total_amount` | `INTEGER` | tidak | — | `CHECK (total_amount >= 0)` |
| `note` | `TEXT` | ya | — | — |
| `source` | `TEXT` | tidak | `'owner'` | `CHECK IN ('owner','cw')` |
| `created_at` | `TEXT` | tidak | — | — |

Trigger `trg_purchases_reject_update` dan `trg_purchases_reject_delete`
menjadikan dokumen ini append-only.

### `purchase_items` (v007)

| Kolom | Tipe | Null | Constraint |
|---|---|---|---|
| `purchase_id` | `TEXT` | tidak | FK -> `purchases.id` RESTRICT; PK bersama `line_no` |
| `line_no` | `INTEGER` | tidak | `CHECK (line_no >= 1)` |
| `product_id` | `TEXT` | tidak | FK -> `products.id` RESTRICT |
| `product_unit_id` | `TEXT` | tidak | FK -> `product_units.id` RESTRICT |
| `qty` | `INTEGER` | tidak | `CHECK (qty > 0)` |
| `conversion_factor` | `INTEGER` | tidak | `CHECK (conversion_factor > 0)`; snapshot |
| `qty_base` | `INTEGER` | tidak | `CHECK (qty_base > 0)` |
| `unit_cost` | `INTEGER` | tidak | `CHECK (unit_cost >= 0)` |
| `line_total` | `INTEGER` | tidak | `CHECK (line_total >= 0)` |
| `note` | `TEXT` | ya | — |

Constraint: `CHECK (qty_base = qty * conversion_factor)` dan
`CHECK (line_total = qty * unit_cost)`. Trigger menolak `UPDATE`/`DELETE`.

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

`audit_log` bersifat append-only: trigger menolak `UPDATE` dan `DELETE`.
Ini jejak audit aplikasi, **bukan** anti-tamper kriptografis.

## Lapisan karantina v005 (ADR `0006`)

Migrasi **v005** menambah 8 tabel karantina. Paket perangkat `C&W` hanya boleh
menulis ke lapisan ini; `products`, `stock_movements`, dan `transactions`
ditulis prosedur Batch Closing dalam **satu** DB transaction setelah audit
ulang. Uang/qty tetap `INTEGER`, semua tabel `STRICT`, waktu `TEXT` UTC.

### `paired_devices`

| Kolom | Tipe | Null | Constraint |
|---|---|---|---|
| `id` | `TEXT` | tidak | PK |
| `device_code` | `TEXT` | tidak | `UNIQUE`, tepat 4 alfanumerik |
| `label` | `TEXT` | ya | — |
| `allowed_role` | `TEXT` | tidak | `cashier`/`warehouse` |
| `warehouse_id` | `TEXT` | tidak | FK -> `warehouses.id` RESTRICT |
| `sign_algo` | `TEXT` | tidak | `DEFAULT 'ed25519'`, `CHECK = 'ed25519'` |
| `sign_public_key` | `TEXT` | ya | hex huruf kecil 64 karakter |
| `pairing_secret` | `TEXT` | tidak | hex huruf kecil 64 karakter (32 byte) |
| `paired_at` | `TEXT` | ya | — |
| `revoked_at` | `TEXT` | ya | — |
| `deleted_at` | `TEXT` | ya | Sekali isi (v006) |
| `last_event_at` | `TEXT` | ya | — |
| `created_at`, `updated_at` | `TEXT` | tidak | — |

`sign_public_key` dan `paired_at` boleh `NULL` saat berkas `PSRPAIR1` dibuat,
lalu diisi **sekali** saat `PSRPAIR2` diimpor (`CHECK ((sign_public_key IS NULL)
= (paired_at IS NULL))`). Trigger `trg_paired_devices_restrict_update` mengunci
identitas perangkat: hanya pengisian kunci publik/`paired_at` dari `NULL`,
`revoked_at` pertama, `deleted_at` pertama, `last_event_at`, dan `updated_at`
yang boleh berubah. Baris tidak bisa dihapus fisik
(`trg_paired_devices_reject_delete`). `device_code` tetap unik global, termasuk
untuk baris yang sudah dihapus, sehingga kode lama tidak pernah dipakai ulang.
`deleted_at` hanya boleh diisi bila perangkat sudah dicabut (`revoked_at`) atau
belum pernah terpasang (`sign_public_key IS NULL`), supaya paket yang belum
terkirim tidak hilang diam-diam. `device_code` wajib berbeda dari
`settings.device_code` perangkat `O&A` (validasi domain, bukan `CHECK` lintas
tabel).

### `batch_closings`

| Kolom | Tipe | Null | Constraint |
|---|---|---|---|
| `id` | `TEXT` | tidak | PK |
| `business_date` | `TEXT` | tidak | `YYYY-MM-DD` |
| `status` | `TEXT` | tidak | `DEFAULT 'open'`, `open`/`applied`/`rejected` |
| `opened_by`, `approved_by` | `TEXT` | ya | FK -> `staff_users.id` RESTRICT |
| `applied_at` | `TEXT` | ya | — |
| `event_count`, `device_count` | `INTEGER` | tidak | `DEFAULT 0`, `>= 0` |
| `note` | `TEXT` | ya | — |
| `created_at`, `updated_at` | `TEXT` | tidak | — |

`CHECK (status <> 'applied' OR (approved_by IS NOT NULL AND applied_at IS NOT
NULL))`: batch tidak bisa diklaim diterapkan tanpa aktor dan waktu.

### `staging_events`

Satu baris per peristiwa (header nota); item ada di `staging_event_lines`.

| Kolom | Tipe | Null | Constraint |
|---|---|---|---|
| `event_id` | `TEXT` | tidak | PK (UUIDv7 dari perangkat) |
| `device_id` | `TEXT` | tidak | FK -> `paired_devices.id` RESTRICT |
| `event_type` | `TEXT` | tidak | `sale`/`purchase`/`void_sale`/`adjustment`/`transfer` |
| `business_date` | `TEXT` | tidak | `YYYY-MM-DD` |
| `created_at`, `received_at` | `TEXT` | tidak | UTC |
| `warehouse_id` | `TEXT` | tidak | FK -> `warehouses.id` RESTRICT |
| `counterparty_warehouse_id` | `TEXT` | ya | FK -> `warehouses.id` RESTRICT |
| `staff_id` | `TEXT` | ya | FK -> `staff_users.id` RESTRICT |
| `invoice_number` | `TEXT` | ya | format `{4 alnum}-{6 digit}-{urutan}` |
| `payment_method` | `TEXT` | ya | `cash`/`qris`/`transfer` |
| `total_amount`, `paid_amount`, `change_amount` | `INTEGER` | ya | `>= 0` |
| `total_bayar` | `INTEGER` | ya | `>= 0` (harga beli nota) |
| `supplier_name` | `TEXT` | ya | snapshot pemasok batch `purchase` (v007) |
| `void_ref_id` | `TEXT` | ya | referensi `event_id` penjualan |
| `reason` | `TEXT` | ya | wajib non-kosong untuk `adjustment` |
| `closing_id` | `TEXT` | ya | FK -> `batch_closings.id` RESTRICT |
| `status` | `TEXT` | tidak | `DEFAULT 'staged'`; `staged`/`approved`/`applied`/`rejected`/`quarantined` |
| `replay_seq` | `INTEGER` | ya | `>= 1`, hanya boleh diisi saat `applied` |
| `payload_sha256` | `TEXT` | tidak | 64 karakter (hash amplop) |
| `reject_reason` | `TEXT` | ya | wajib non-kosong saat `rejected` |

`CHECK` bentuk per jenis event: `sale` wajib invoice + staf + metode bayar +
`paid = total + change`; `purchase` wajib `total_bayar`; `void_sale` wajib
`void_ref_id`; `transfer` wajib `counterparty_warehouse_id` berbeda dari
`warehouse_id` dan tidak memuat kolom uang. Karantina tidak boleh dihapus
(trigger `trg_staging_events_reject_delete`); penolakan wajib alasan +
`audit_log`.

### `staging_event_lines`

| Kolom | Tipe | Null | Constraint |
|---|---|---|---|
| `event_id` | `TEXT` | tidak | FK -> `staging_events.event_id` RESTRICT |
| `line_no` | `INTEGER` | tidak | `>= 1`, PK bersama `event_id` |
| `product_id` / `temp_product_id` | `TEXT` | salah satu | tepat satu terisi |
| `unit_id` / `temp_unit_id` | `TEXT` | salah satu | tepat satu terisi |
| `unit_name` | `TEXT` | ya | — |
| `conversion_factor` | `INTEGER` | tidak | `> 0` |
| `qty` | `INTEGER` | tidak | `> 0` (satuan yang dipilih) |
| `unit_price` | `INTEGER` | tidak | `DEFAULT 0`, `>= 0` |
| `line_total` | `INTEGER` | tidak | `DEFAULT 0`, `= qty * unit_price` |
| `note` | `TEXT` | ya | — |

### `staging_products` dan `staging_product_units`

| `staging_products` | Tipe | Null | Constraint |
|---|---|---|---|
| `id` | `TEXT` | tidak | PK (UUIDv7, dipakai ulang sebagai ID resmi) |
| `device_id` | `TEXT` | tidak | FK -> `paired_devices.id` RESTRICT |
| `name` | `TEXT` | tidak | — |
| `category` | `TEXT` | ya | — |
| `status` | `TEXT` | tidak | `pending`/`approved`/`merged`/`rejected` |
| `official_product_id` | `TEXT` | ya | FK -> `products.id` RESTRICT |
| `event_id`, `closing_id` | `TEXT` | ya | FK RESTRICT |
| `reject_reason` | `TEXT` | ya | wajib saat `rejected` |
| `created_at`, `received_at` | `TEXT` | tidak | — |

`staging_product_units` memuat `temp_product_id` (FK RESTRICT), `name`,
`barcode` (unik parsial antar-usulan), `conversion_factor > 0`,
`is_base_unit IN (0,1)`, `sell_price >= 0`, dan
`CHECK (is_base_unit = 0 OR conversion_factor = 1)`. Indeks unik parsial
`idx_staging_product_units_one_base` memastikan satu unit dasar per usulan.

### `temp_entity_aliases`

Pemetaan ID sementara -> ID resmi saat admin memilih **gabungkan ke barang
resmi**. Kolom: `temp_id` (PK), `entity_type` (`product`/`unit`), `official_id`,
`device_id` FK RESTRICT, `event_id` FK RESTRICT, `created_at`, `approved_by`.
Append-only: trigger menolak `UPDATE` dan `DELETE`.

### `applied_events`

Registry dedup `event_id` **permanen**: `event_id` (PK), `device_id` FK
RESTRICT, `event_type`, `closing_id` FK RESTRICT, `replay_seq >= 1`,
`applied_at`. Append-only (trigger menolak `UPDATE`/`DELETE`); tidak boleh
dipangkas retensi atau hilang saat restore, karena kirim ulang berkas pasca-
restore akan menggandakan stok bila registry hilang.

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
| `idx_staging_product_units_barcode` | `staging_product_units` | `(barcode)` | Unik parsial `WHERE barcode IS NOT NULL` |
| `idx_staging_product_units_one_base` | `staging_product_units` | `(temp_product_id)` | Unik parsial `WHERE is_base_unit = 1` |
| `idx_batch_closings_business_date` | `batch_closings` | `(business_date, status)` | v005 |
| `idx_staging_events_status_business_date` | `staging_events` | `(status, business_date)` | v005 |
| `idx_applied_events_device` | `applied_events` | `(device_id, applied_at)` | v005 |
| `idx_staff_users_live_name` | `staff_users` | `(name)` | v006; unik parsial `WHERE deleted_at IS NULL` |
| `idx_purchases_business_date` | `purchases` | `(business_date)` | v007 |
| `idx_purchases_supplier_id` | `purchases` | `(supplier_id)` | v007 |
| `idx_purchase_items_product_id` | `purchase_items` | `(product_id)` | v007 |

Indeks otomatis tambahan dibuat SQLite untuk setiap `PRIMARY KEY` dan `UNIQUE`.

## Trigger

| Nama | Tabel | Kejadian | Efek |
|---|---|---|---|
| `trg_stock_movements_reject_update` | `stock_movements` | `BEFORE UPDATE` | `RAISE(ABORT, 'stock_movements append-only: UPDATE ditolak')` |
| `trg_stock_movements_reject_delete` | `stock_movements` | `BEFORE DELETE` | `RAISE(ABORT, 'stock_movements append-only: DELETE ditolak')` |
| `trg_transactions_only_void` | `transactions` | `BEFORE UPDATE` | Hanya `completed -> voided`; kolom historis dikunci |
| `trg_transactions_reject_delete` | `transactions` | `BEFORE DELETE` | Tolak hapus dokumen |
| `trg_transaction_items_reject_update` | `transaction_items` | `BEFORE UPDATE` | Tolak ubah item |
| `trg_transaction_items_reject_delete` | `transaction_items` | `BEFORE DELETE` | Tolak hapus item |
| `trg_stock_transfers_completed_reject_update` | `stock_transfers` | `BEFORE UPDATE` saat `OLD.status = 'completed'` | Tolak ubah header completed |
| `trg_stock_transfers_completed_reject_delete` | `stock_transfers` | `BEFORE DELETE` saat `OLD.status = 'completed'` | Tolak hapus header completed |
| `trg_stock_transfer_items_completed_reject_insert` | `stock_transfer_items` | `BEFORE INSERT` bila transfer `NEW.transfer_id` completed | Tolak tambah item |
| `trg_stock_transfer_items_completed_reject_update` | `stock_transfer_items` | `BEFORE UPDATE` bila transfer `OLD`/`NEW.transfer_id` completed | Tolak ubah/pindah item |
| `trg_stock_transfer_items_completed_reject_delete` | `stock_transfer_items` | `BEFORE DELETE` bila transfer `OLD.transfer_id` completed | Tolak hapus item |
| `trg_audit_log_reject_update` | `audit_log` | `BEFORE UPDATE` | Tolak ubah log |
| `trg_audit_log_reject_delete` | `audit_log` | `BEFORE DELETE` | Tolak hapus log |
| `trg_paired_devices_restrict_update` | `paired_devices` | `BEFORE UPDATE` | Kunci identitas; hanya kunci publik/`paired_at` dari `NULL`, `revoked_at`/`deleted_at` pertama, `last_event_at`, `updated_at` |
| `trg_staging_events_reject_delete` | `staging_events` | `BEFORE DELETE` | Tolak hapus baris karantina |
| `trg_temp_entity_aliases_reject_update` | `temp_entity_aliases` | `BEFORE UPDATE` | Append-only |
| `trg_temp_entity_aliases_reject_delete` | `temp_entity_aliases` | `BEFORE DELETE` | Append-only |
| `trg_applied_events_reject_update` | `applied_events` | `BEFORE UPDATE` | Append-only |
| `trg_applied_events_reject_delete` | `applied_events` | `BEFORE DELETE` | Append-only |
| `trg_staff_users_reject_delete` | `staff_users` | `BEFORE DELETE` | Tolak hapus fisik; pakai `deleted_at` |
| `trg_staff_users_deleted_at_once` | `staff_users` | `BEFORE UPDATE OF deleted_at` saat `OLD.deleted_at IS NOT NULL` | `deleted_at` satu arah |
| `trg_paired_devices_reject_delete` | `paired_devices` | `BEFORE DELETE` | Tolak hapus fisik; pakai `deleted_at` |
| `trg_purchases_reject_update` | `purchases` | `BEFORE UPDATE` | Tolak ubah dokumen pembelian |
| `trg_purchases_reject_delete` | `purchases` | `BEFORE DELETE` | Tolak hapus dokumen pembelian |
| `trg_purchase_items_reject_update` | `purchase_items` | `BEFORE UPDATE` | Tolak ubah baris pembelian |
| `trg_purchase_items_reject_delete` | `purchase_items` | `BEFORE DELETE` | Tolak hapus baris pembelian |

`trg_transactions_only_void` mengunci seluruh kolom historis dengan
`NEW.<kolom> IS OLD.<kolom>`: `id`, `invoice_number`, `warehouse_id`,
`customer_id`, `staff_id`, `payment_method`, `total_amount`, `paid_amount`,
`change_amount`, dan `created_at`. Kolom yang boleh berubah saat void:
`status` (hanya `completed -> voided`), `approved_by`, `void_reason`,
`voided_at`, dan `updated_at`.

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
suppliers 1---N purchases
purchases 1---N purchase_items
purchases 1---N stock_movements (ref_id)
customers 1---N transactions
paired_devices 1---N staging_events
paired_devices 1---N staging_products
batch_closings 1---N staging_events (closing_id)
batch_closings 1---N applied_events (closing_id)
staging_events 1---N staging_event_lines
staging_events 1---0..1 staging_products (event_id)
staging_products 1---N staging_product_units
applied_events 1---1 staging_events (event_id)
```

Tidak ada kolom `barcode` di `products`. Tidak ada kolom cache qty per gudang.
