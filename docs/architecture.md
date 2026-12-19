# Arsitektur posarus (`kasir_app`)

Status: **draf Bagian 2**, menunggu audit model kuat. Dokumen ini, bersama
`docs/rules.md`, `docs/schema_v2.sql`, dan `docs/schema_v2.md`, adalah sumber
keputusan teknis proyek. `docs/spec.md` tidak dipakai.

## 1. Prinsip

- Local-first dan 100% offline. Tidak ada server, akun cloud, atau sinkronisasi
  pada rilis ini.
- Flutter untuk Android dan Windows. Tanpa kode native kustom (tanpa
  MethodChannel, C++, Kotlin, CMake, NDK).
- SQLCipher 4 lewat `package:sqlite3` 3.x dan build hooks.
- Uang dan qty adalah integer. Semua waktu disimpan UTC.
- Buku besar append-only. Koreksi dilakukan dengan mutasi baru, bukan edit/hapus.
- Satu peristiwa bisnis = satu DB transaction yang menulis dokumen, mutasi, dan
  cache sekaligus.

## 2. Struktur folder

```text
lib/
  core/
    crypto/        # KDF, HKDF, AES-256-GCM, key slot, recovery key, PIN
    db/            # SATU-SATUNYA tempat SQL tulis; open/pragma/migrasi/audit
    errors.dart
    utils/         # clock UTC, UUIDv7, generator nomor invoice
  domain/
    backup/        # snapshot, paket .enc, manifest, restore
    queries/       # query baca khusus (lihat §4)
    services/      # costing + post_sale/post_purchase/post_void/...
  features/        # UI per fitur; TIDAK boleh impor core/db
docs/
  architecture.md  # file ini
  rules.md
  schema_v2.sql    # sumber utama skema yang dijalankan di tes
  schema_v2.md     # penjelasan selaras dengan .sql
  acceptance_tests.md
  PROGRESS.md
spike/             # bukti SQLCipher Bagian 1 (bukan kode produksi)
test/
```

Folder `lib/domain/queries/` **didefinisikan** sebagai lapisan query baca
(read-only) untuk laporan yang tidak nyaman diletakkan di `core/db`. Sesuai
`AGENTS.md`, SQL hanya boleh berada di `lib/core/db/` atau
`lib/domain/queries/`. Tidak ada SQL di `features/`.

## 3. Alur dependensi

```text
features/  ──>  domain/services/  ──>  core/db/
    │                                    ▲
    └────────>  domain/backup/  ─────────┘
                     │
                     └────────>  core/crypto/  ──>  (tanpa UI, tanpa DB)

features/  ──>  domain/queries/  ──>  core/db/
```

Aturan arah:

- `core/crypto/` tidak bergantung pada UI maupun DB. Murni Dart + primitif
  kripto.
- `core/db/` tidak bergantung pada `domain/` atau `features/`.
- `domain/services/` memakai `core/db/` dan fungsi murni `costing.dart`.
- `domain/backup/` memakai `core/crypto/` dan `core/db/`.
- `features/` hanya boleh memakai `domain/services/`, `domain/backup/`, dan
  `domain/queries/`. `features/` **dilarang** mengimpor `core/db/` langsung.
- Semua SQL tulis berada di `core/db/`. SQL baca laporan boleh di
  `domain/queries/`. Tidak ada string SQL di `features/`.

Urutan pengerjaan: `core/db` -> `core/crypto` -> `domain/services` ->
`domain/backup` -> `features`.

## 4. Lapisan data

Skema lengkap ada di `docs/schema_v2.sql`; ringkasannya di
`docs/schema_v2.md`.

1. **Master** — `products`, `product_units`, `customers`, `staff_users`,
   `warehouses`, `settings`. `customers` sudah ada di skema, tetapi UI-nya
   ditunda.
2. **Buku besar (append-only)** — `stock_movements`. Trigger menolak `UPDATE`
   dan `DELETE`. `qty_delta` dan `value_delta` adalah sumber kebenaran stok dan
   nilai persediaan.
3. **Dokumen** — `transactions`, `transaction_items`, `stock_transfers`,
   `stock_transfer_items`, `audit_log`.

Cache turunan:

- `products.stock_qty` = `SUM(stock_movements.qty_delta)` seluruh gudang.
- `products.stock_value` = `SUM(stock_movements.value_delta)` seluruh gudang,
  `CHECK >= 0`.
- Qty per gudang tidak di-cache sebagai kolom; selalu dihitung dari
  `stock_movements`.

`db_audit.dart` (Bagian 3) memverifikasi cache terhadap buku besar. Backup
menjalankan audit ini sebelum snapshot.

## 5. Layanan domain

| Layanan | Tanggung jawab | Menulis |
|---|---|---|
| `costing.dart` | Fungsi murni: `divRoundHalfUp`, modal jual, nilai persediaan | Tidak menulis DB |
| `post_sale` | Dokumen penjualan + item + mutasi `sale` + cache | `transactions`, `transaction_items`, `stock_movements`, `products`, `audit_log` |
| `post_purchase` | Dokumen pembelian + mutasi `purchase` + cache + `last_cost` | Tabel dokumen terkait, `stock_movements`, `products`, `audit_log` |
| `post_void` | Void penjualan: status `voided` + mutasi cermin + PIN admin | `transactions`, `stock_movements`, `products`, `audit_log` |
| `post_adjustment` | Opname/rusak: mutasi `adjustment` + cache | `stock_movements`, `products`, `audit_log` |
| `post_transfer` | Draft tidak menyentuh stok; completed menulis `transfer_out` + `transfer_in` | `stock_transfers`, `stock_transfer_items`, `stock_movements`, `audit_log` |

Setiap fungsi `post_*` menerima koneksi/transaksi yang sudah dibuka oleh
pemanggil. Fungsi tidak membuka koneksi sendiri dan tidak memanggil UI.

## 6. Arsitektur kripto

### 6.1 Primitif dan file metadata

- Password admin diubah menjadi kunci lewat **PBKDF2-HMAC-SHA256, 600.000
  iterasi** dengan salt acak per instalasi.
- **HKDF-SHA256** menurunkan dua kunci terpisah dengan label/`info` berbeda:
  - `KEK` — membungkus DEK database.
  - `Auth Key` — dipakai untuk metadata autentikasi/verifikasi.
- Enkripsi: **AES-256-GCM** dengan **nonce 12 byte acak baru** untuk setiap
  operasi enkripsi. Nonce tidak boleh dipakai ulang.
- `auth_meta.json` menyimpan parameter KDF, salt, nonce, ciphertext, tag, versi
  format, dan key slot. File ini tidak berisi password, PIN, atau DEK mentah.
- DEK adalah kunci acak 32 byte yang dipakai `PRAGMA key = "x'<64 hex>'"`.
  Password hanya membungkus DEK; mengganti password cukup membungkus ulang DEK,
  tidak mengenkripsi ulang seluruh DB.

### 6.2 Key slot

`auth_meta.json` mendukung dua slot:

- `admin` — dibuka dengan password admin.
- `recovery` — dibuka dengan recovery key acak yang ditampilkan sekali saat
  setup dan disimpan pengguna di luar aplikasi.

Kedua slot membungkus DEK yang sama. Menghapus/mengganti salah satu slot tidak
mengubah data. Verifikasi password = proses unwrap slot `admin`; tag GCM gagal
berarti password salah. Tidak ada `password_hash` Bcrypt terpisah.

### 6.3 `PRAGMA rekey` dan pencabutan backup lama

Saat password/recovery key diganti atau DB dipulihkan dari paket lama,
aplikasi memanggil `PRAGMA rekey = "x'<64 hex baru>'"` pada koneksi aktif.
Tujuannya mencabut akses file backup lama yang masih memakai DEK lama. Setelah
rekey, file `.db` lama tidak bisa dibuka dengan kunci baru; backup baru harus
dibuat ulang. Rekey dilakukan saat WAL aktif dengan hati-hati dan diakhiri
`PRAGMA integrity_check`.

### 6.4 PIN staf

- Setiap `staff_users` menyimpan `pin_hash` + `pin_salt` per user.
- `failed_attempts` dan `locked_until` menerapkan backoff.
- Batas jujur: PIN staf adalah **otorisasi UI + jejak audit**, bukan pagar
  kriptografi. Siapa pun yang memegang file DB dan kunci DB dapat membuka data;
  PIN tidak menambah lapisan enkripsi. Void tetap tercatat di `audit_log`.

## 7. SQLCipher dan build hooks

- `pubspec.yaml` memakai `sqlite3: ^3.9.3` dengan:

  ```yaml
  hooks:
    user_defines:
      sqlite3:
        source: sqlcipher
  ```

- Sebelum mengubah `pubspec.yaml` terkait `sqlite3`, **wajib** membaca versi
  paket dan `doc/hook.md` di paket `sqlite3`, lalu mengusulkan perubahan dan
  menunggu konfirmasi pemilik.
- Setiap buka DB memanggil `PRAGMA cipher_version`. Hasil kosong berarti build
  jatuh ke SQLite biasa dan aplikasi **wajib berhenti** (anti-fallback diam-diam).
- Dilarang memakai: `sqlcipher_flutter_libs`, `sqlite3_flutter_libs`, `sqflite`,
  `sqlcipher_library_windows`.
- Urutan PRAGMA per koneksi: `key` (raw hex 32 byte) -> `foreign_keys = ON` ->
  `journal_mode = WAL`. Jangan mengubah urutan ini.
- Tidak ada `PRAGMA key` di `docs/schema_v2.sql`; kunci hanya diberikan oleh
  `open_db` di `lib/core/db/`.

## 8. Alur backup dan restore

### 8.1 Backup

1. Jalankan audit cache (`stock_qty`/`stock_value` vs `SUM` buku besar) dan
   hentikan backup bila tidak cocok.
2. Buat snapshot konsisten dengan `VACUUM INTO ?` ke file sementara. Jangan
   menyalin file `.db` mentah saat WAL aktif.
3. Bungkus snapshot menjadi paket `.enc` (AES-256-GCM) bersama:
   - `auth_meta.json`,
   - manifest berisi versi skema (`user_version`), versi aplikasi, hash paket,
     jumlah transaksi, dan `cipher_version`.
4. Tulis paket ke tujuan. `VACUUM INTO` gagal bila file tujuan sudah ada, jadi
   gunakan nama unik/hapus file sementara lebih dulu.

### 8.2 Restore

1. Dekripsi paket ke file temp. Kunci salah / tag GCM gagal = batal, DB aktif
   tidak disentuh.
2. Buka file temp dan jalankan `PRAGMA integrity_check`; hasil selain `ok` =
   batal.
3. Cocokkan manifest (versi skema, hash, jumlah transaksi, `cipher_version`).
   Beda = batal.
4. Backup DB aktif yang lama secara otomatis.
5. Baru lakukan swap file DB. Jika swap gagal, kembalikan DB lama.
6. Setelah sukses, jalankan audit cache dan `PRAGMA foreign_key_check`.

## 9. Migrasi

- Versi skema disimpan di `PRAGMA user_version`.
- Migrasi bernomor di `lib/core/db/migrations/`, dengan pola
  **buat tabel baru -> salin -> ganti nama**.
- Saat rebuild: matikan `foreign_keys`, buat/salin, ganti nama, nyalakan
  `foreign_keys`, lalu `PRAGMA foreign_key_check`.
- Migrasi dan perubahan skema harus memperbarui `docs/schema_v2.sql` dan
  `docs/schema_v2.md` dalam commit yang sama.

## 10. Fitur/modul yang ditunda

Ditunda sampai keputusan baru; jangan dikerjakan diam-diam:

- FIFO / lapisan biaya per batch.
- UI multi-satuan lanjutan dan decimal place (DP) unbounded. Skema hanya
  menyimpan `conversion_factor` integer.
- `os_keystore`, sinkronisasi server, dan multi-perangkat.
- Utang/piutang, retur, dan UI `customers` (tabelnya sudah ada).
- `catalog_templates`.
- Argon2id dan distribusi Play Store.

## 11. Batas keamanan yang jujur

- Enkripsi melindungi file DB saat aplikasi tertutup dan backup. Setelah DB
  terbuka, data ada di memori proses.
- PIN staf bukan enkripsi; ia mengatur alur otorisasi dan audit.
- Recovery key yang hilang tidak bisa dipulihkan. Tidak ada backdoor.
- Perlindungan terhadap malware/perangkat yang sudah di-root di luar lingkup
  aplikasi.
