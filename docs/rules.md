# Aturan bisnis & teknis posarus (`kasir_app`)

Status: **Bagian 2 selesai** (audit Kimi K3.1 Pro diterapkan). Semua aturan di
sini adalah keputusan terkunci. Berhenti dan tanya pemilik bila implementasi
bertentangan dengan aturan ini. Skema yang mengikat ada di
`docs/schema_v2.sql`.

## 1. Tiga aturan besi

1. **Buku besar adalah kebenaran.** Stok = `SUM(stock_movements.qty_delta)` dan
   nilai persediaan = `SUM(stock_movements.value_delta)`. Kolom stok/nilai di
   tabel master hanya **cache turunan** dan wajib dicocokkan oleh `db_audit`.
2. **Satu peristiwa = satu DB transaction.** Dokumen, mutasi, cache, dan audit
   ditulis sekaligus. Tidak boleh ada mutasi tanpa dokumen atau cache yang
   tertinggal.
3. **Koreksi lewat mutasi baru.** `stock_movements` append-only: trigger menolak
   `UPDATE` dan `DELETE`. Koreksi dilakukan dengan void, opname, barang rusak,
   atau transfer balik. Tidak pernah mengedit/menghapus baris lama.

## 2. Uang, qty, dan tipe data

- Uang dalam rupiah utuh. Qty dalam satuan terkecil. Keduanya `INTEGER`
  (integer 64-bit native, bukan web). **Dilarang `double`/`REAL`.**
- Tidak ada pembulatan implisit dari floating point. Semua pembagian memakai
  `divRoundHalfUp`.
- Tabel memakai `STRICT`; SQLite menolak nilai non-`INTEGER` untuk kolom
  `INTEGER`.
- ID entitas = UUIDv7 `TEXT PRIMARY KEY`.
- Waktu = ISO-8601 UTC `TEXT`, contoh `2026-12-19T03:04:05.000Z`.

### 2.1 Deteksi overflow integer 64-bit

Dart native memakai integer 64-bit bertanda; di luar jangkauan hasilnya
membungkus (bukan error). **Sebelum** setiap perkalian/penjumlahan uang-qty,
deteksi overflow secara eksplisit dan `throw` (bukan `assert`), lalu biarkan DB
transaction rollback:

- `qty * unit_price` (`line_total`),
- `qty * conversion_factor` (`qty_base`),
- `stock_value * qty_jual` (sebelum `divRoundHalfUp`),
- `stok_akhir * total_bayar` (sebelum `divRoundHalfUp`),
- `a + b ~/ 2` dan `(a + b ~/ 2) ~/ b` di dalam `divRoundHalfUp`.

Batasan aman: perkalian/penjumlahan hanya boleh jika hasilnya berada di
`[-2^63, 2^63 - 1]`. Jika tidak, lempar error terdefinisi dan jangan menulis
apa pun.

## 3. Helper pembulatan tunggal

```dart
int divRoundHalfUp(int a, int b) {
  if (a < 0 || b <= 0) throw ArgumentError('divRoundHalfUp: a>=0 dan b>0');
  return (a + b ~/ 2) ~/ b;
}
```

- **Dilarang memakai `assert`** untuk guard uang/qty karena hilang di build
  release. Guard wajib `throw`.
- `a < 0` atau `b <= 0` selalu error; pemanggil harus memastikan input valid.
- Hanya fungsi ini yang boleh membulatkan nilai uang/qty. Tidak ada helper
  pembulatan kedua.

## 4. Enam aturan `stock_value`

`stock_value` adalah nilai persediaan **global per produk** (semua gudang).
Invarian: `stock_value >= 0`, dan jika qty global `<= 0` maka
`stock_value = 0`.

Notasi: `qty_stok`/`stock_value` = nilai sebelum peristiwa; `qty_beli`,
`qty_jual`, `total_bayar` bilangan bulat.

1. **Beli saat stok awal `>= 0`** — tambah `total_bayar` tanpa pembagian.
2. **Beli saat stok awal `< 0`** — jika `stok_akhir <= 0`, tambah `0`; jika
   `stok_akhir > 0`, tambah
   `divRoundHalfUp(stok_akhir * total_bayar, qty_beli)`.
   `stok_akhir = qty_stok + qty_beli`.
3. **Jual normal (`qty_jual < qty_stok`)** — kurangi sebesar
   `divRoundHalfUp(stock_value * qty_jual, qty_stok)`.
4. **Jual habis atau jual nyebrang nol** (dari `qty_stok > 0` menjadi
   `stok_akhir <= 0`) — potong **seluruh** sisa `stock_value` tanpa pembagian.
5. **Jual saat qty awal `<= 0`** — nilai yang dipotong tetap `0`. Modal unit
   memakai `last_cost` bila `cost_known = 1`, atau `0` bila `cost_known = 0`.
6. **Void** — mutasi cermin: `qty_delta` dan `value_delta` dinegasikan tepat
   dari mutasi penjualan asli, sehingga nilai yang dikembalikan sama persis
   dengan `transaction_items.value_applied`.

Aturan tambahan:

- Pembelian memperbarui `last_cost` (modal unit terakhir) dan menandai
  `cost_known = 1` bila nilai pembelian diketahui.
- Nilai yang dipotong untuk satu baris jual disimpan di
  `transaction_items.value_applied`; jangan menghitung ulang saat void.

## 5. Lazy onboarding & `cost_known`

- Produk boleh dibuat saat penjualan/pembelian pertama tanpa data modal lengkap.
- `cost_known = 0` berarti modal belum diketahui. Penjualan tetap boleh;
  nilai persediaan yang dipotong `0`.
- Saat pembelian pertama dengan harga diketahui, isi `last_cost`, set
  `cost_known = 1`, dan mulai membentuk `stock_value` sesuai §4.
- `cost_known` tidak boleh direset ke `0` selama masih ada stok/nilai.

## 6. Gudang default

- Saat setup dibuat **tepat satu** gudang default (`warehouses.is_default = 1`).
- Indeks unik parsial menolak lebih dari satu gudang default.
- Semua transaksi dan mutasi wajib punya `warehouse_id NOT NULL`.
- Gudang default dipakai bila kasir tidak memilih gudang. Mengganti default
  harus tetap menyisakan tepat satu default.
- Qty per gudang selalu dihitung dari `stock_movements`; tidak ada kolom cache
  qty per gudang.

## 7. Transfer stok

- `stock_transfers.status`: `draft` atau `completed`.
- `from_warehouse_id <> to_warehouse_id` (dibatasi `CHECK`).
- Qty tiap item `> 0` (dibatasi `CHECK`).
- **Draft** tidak menyentuh stok dan boleh diubah/dihapus.
- **Completed** menulis `transfer_out` (negatif) dan `transfer_in` (positif)
  dengan `ref_id` yang sama, dalam satu DB transaction. `value_delta` transfer
  = `0` karena nilai global produk tidak berubah.
- Transfer completed **tidak bisa dibatalkan**. Koreksi dilakukan dengan
  transfer balik (arah berlawanan).
- **Urutan `post_transfer`** dalam **satu DB transaction**:
  1. insert header `stock_transfers` dengan `status = 'draft'`,
  2. insert seluruh `stock_transfer_items`,
  3. update header menjadi `completed` (isi `completed_at`).
  Urutan ini wajib karena trigger mengunci item setelah header `completed`;
  jangan insert item saat header sudah `completed`.
- **Hapus draft transfer:** karena `stock_transfer_items.transfer_id` memakai
  `ON DELETE RESTRICT` (tidak ada lagi pengecualian `CASCADE`), hapus
  `stock_transfer_items` lebih dulu, lalu header `stock_transfers`. Transfer
  `completed` tidak bisa dihapus (trigger).

## 8. Stok minus

- Stok minus **diizinkan** dengan peringatan kecil di UI.
- Opsi "tolak jika stok kurang" bersifat opsional dan **default mati**.
- Penjualan saat qty `<= 0` tetap mencatat mutasi dan mengikuti aturan nilai §4
  butir 5. `stock_value` tidak boleh negatif.

## 9. Void & PIN admin

- Kasir mengajukan void; **PIN admin** disetujui di tempat.
- **Perangkat `C&W` (ADR `0006` §8, dua langkah):** kasir membatalkan penjualan
  hari itu dengan **PIN kasir sendiri**; event `void_sale` masuk Menu Audit dan
  wajib **konfirmasi admin saat closing**. Bila admin menolak, penjualan tetap
  sah dan alasannya tercatat. Void penjualan yang sudah masuk buku besar tetap
  khusus `O&A` dengan PIN owner/admin seperti aturan di bawah.
- `transactions.status` berubah `completed` -> `voided`, `approved_by` diisi
  admin, `voided_at` diisi, `void_reason` **wajib** tidak kosong/spasi, dan
  `audit_log` mencatat aktor + approver.
- Void hanya sah dari `completed`. Transaksi `voided` tidak boleh di-void lagi
  (trigger DB menolak `voided -> completed` maupun update kolom historis).
- Void menulis mutasi cermin untuk setiap mutasi penjualan asli, dengan
  `ref_type = 'transaction'` dan `ref_id` transaksi yang sama.
- Nilai yang dikembalikan tepat sebesar `value_applied` tiap baris; qty
  dikembalikan ke gudang asal.
- Transaksi `voided` tidak boleh di-void lagi. Transaksi void tidak dihapus.
- Tanpa PIN admin yang valid, tombol void harus gagal dan tidak menulis apa pun.

### 9.1 Peran staf & kapabilitas (RBAC)

- Token peran: `owner` (Pemilik), `admin` (Admin), `warehouse` (Gudang),
  `cashier` (Kasir). Matriks kapabilitas ada di
  `lib/domain/services/staff_roles.dart`; peran yang tidak tercantum ditolak
  (deny by default).
- `owner` = akses penuh termasuk pulihkan cadangan, retensi/hapus cadangan,
  ganti kata sandi toko, kelola staf/peran, reset/unlock PIN staf lain, dan
  hapus produk permanen.
- `admin` = operasional harian: jual, ajukan/setujui void, kelola produk
  (tanpa hapus permanen), stok/restok/koreksi/transfer, laporan penjualan &
  persediaan, buat/ekspor/jadwalkan cadangan, profil toko/struk, diagnostik,
  ganti PIN sendiri, Buka Cepat, serta Menu Audit/Tutup Buku
  (`auditBatchClosing`: impor paket perangkat, keputusan usulan barang,
  proses batch).
- `warehouse` = produk (tanpa hapus permanen), lihat stok **tanpa nilai
  persediaan**, restok, koreksi stok, transfer, kunci sesi; tanpa POS/void/
  laporan penjualan/cadangan/pengaturan/staf/Buka Cepat. Di perangkat `C&W`,
  "kelola produk" berarti **mengusulkan barang baru** (ADR `0006` §6), bukan
  mengubah master resmi; nilai persediaan hanya ada di perangkat `O&A`.
  Perubahan kode matriks (`staff_roles.dart`, `role_home_config.dart`) masuk
  Fase D track Pemisahan 2 Aplikasi.
- `cashier` = checkout POS, lihat katalog lewat POS, ajukan void, kunci sesi;
  tanpa menyetujui void/kelola produk/stok/laporan/cadangan/pengaturan/staf/
  Buka Cepat.
- Persetujuan void memakai PIN owner/admin pemegang sesi
  (`adminStaffId`), bukan PIN kasir yang mengajukan. `approved_by` diisi
  pemegang sesi tersebut.
- Bila sesi belum punya staf aktif (dua atau lebih staf aktif dan belum
  dipilih), semua operasi terjaga ditolak. Daftar nama staf tetap boleh dibaca
  untuk pemilih "Ganti Staf".
- Minimal satu Pemilik aktif wajib tersisa. Staf tidak boleh menonaktifkan
  dirinya sendiri saat sedang bertugas.
- PIN staf **bukan** lapisan enkripsi dan tidak membuka DEK; mengganti kata
  sandi toko tetap khusus Pemilik.

## 10. Produk aktif/nonaktif

- Menonaktifkan produk = `products.is_active = 0`. Produk hilang dari daftar
  POS tetapi riwayat, mutasi, dan item transaksi tetap utuh.
- Hapus permanen **hanya** jika produk belum punya baris di `stock_movements`
  dan belum punya baris di `transaction_items`. Jika ragu, nonaktifkan.
- `product_units` boleh dihapus hanya jika tidak direferensikan item transaksi
  atau transfer.

## 11. Satuan & barcode

- Barcode **hanya** di `product_units.barcode` dan `UNIQUE`.
- Dilarang menambah `products.barcode` atau `idx_products_barcode`.
- Tepat satu unit dasar per produk: indeks unik parsial
  `WHERE is_base_unit = 1`.
- Unit dasar wajib `conversion_factor = 1` (`CHECK`).
- `conversion_factor` disimpan sebagai snapshot di item transaksi/transfer saat
  dokumen dibuat; perubahan master tidak mengubah dokumen lama.

## 12. Nomor invoice

- Format: `{4 karakter kode perangkat}-{yymmdd}-{urutan}`.
- `invoice_number` `UNIQUE`.
- `yymmdd` dihitung memakai **zona waktu toko** (`settings.store_timezone`),
  bukan UTC.
- Urutan naik per perangkat; `settings.last_invoice_seq` boleh dipakai sebagai
  cache, tetapi keunikan tetap dijaga constraint DB.
- `created_at` tetap UTC.
- **Kode perangkat `C&W`** berasal dari `paired_devices.device_code` (tepat 4
  karakter alfanumerik, `UNIQUE` antar-perangkat) dan **wajib berbeda** dari
  `settings.device_code` perangkat `O&A` (validasi domain). Kasir tidak boleh
  memilih atau mengubah kode perangkat sendiri (ADR `0006` §2).

### 12.1 Idempotency checkout

- `transactions.id` (UUIDv7) dibuat **sekali** di layer pemanggil **sebelum**
  `post_sale` dipanggil, lalu dipakai ulang untuk setiap retry/double-tap.
  `post_sale` **dilarang** membuat ID baru untuk retry.
- `post_sale` wajib memeriksa `transactions.id` di dalam DB transaction yang
  sama sebelum menulis item/mutasi. Jika sudah ada dengan payload **sama**,
  kembalikan hasil lama tanpa menulis ulang.
- Jika `id` sama tetapi payload **berbeda**, lempar `idempotency_conflict`
  **tanpa mengubah data** apa pun.
- Constraint PK/UNIQUE di DB adalah jaring pengaman terakhir, bukan alasan untuk
  menulis item lebih dulu.
- Pembelian memakai `ref_id` UUIDv7 yang sama untuk seluruh `stock_movements`
  dengan `ref_type = 'purchase'`; `audit_log.entity_id` dan `purchases.id`
  memakai `ref_id` itu. Sejak skema v007 header + baris pembelian disimpan di
  `purchases`/`purchase_items`, sehingga retry dengan ID sama dicek langsung di
  level DB; payload berbeda untuk ID yang sama wajib ditolak tanpa menulis apa
  pun.

## 13. Waktu: UTC vs zona toko

- Semua timestamp di DB (`created_at`, `updated_at`, `voided_at`,
  `locked_until`, `completed_at`) = UTC ISO-8601.
- Zona waktu toko disimpan di `settings.store_timezone` dan hanya dipakai untuk:
  - komponen `yymmdd` nomor invoice,
  - batas "hari ini"/laporan harian,
  - tampilan tanggal/jam.
- Jangan menyimpan waktu lokal ke DB.

## 14. Migrasi skema

- Versi skema = `PRAGMA user_version`.
- Migrasi bernomor di `lib/core/db/migrations/`.
- Pola wajib: buat tabel baru -> salin data -> ganti nama.
- Saat rebuild: `foreign_keys = OFF` -> buat/salin -> ganti nama ->
  `foreign_keys = ON` -> `PRAGMA foreign_key_check`.
- Migrasi harus idempoten terhadap versi yang sudah diterapkan dan tidak boleh
  kehilangan data.
- Perubahan skema wajib memperbarui `docs/schema_v2.sql` dan
  `docs/schema_v2.md` pada commit yang sama.

## 15. Urutan PRAGMA dan koneksi

Setiap koneksi baru:

1. `PRAGMA key = "x'<64 hex dek>'";` (raw hex 32 byte)
2. `PRAGMA foreign_keys = ON;`
3. `PRAGMA journal_mode = WAL;`

- Urutan ini wajib. Jangan mengaktifkan WAL sebelum key/foreign key.
- Setelah membuka, verifikasi `PRAGMA cipher_version` non-kosong. Kosong =
  berhenti (anti-fallback).
- `docs/schema_v2.sql` tidak memuat `PRAGMA key`.
- `PRAGMA foreign_keys` bersifat per koneksi dan tidak boleh dimatikan di luar
  alur migrasi yang terkontrol.

## 16. Backup & restore

- Snapshot konsisten memakai `VACUUM INTO ?`. **Dilarang** menyalin file `.db`
  mentah saat WAL aktif.
- `VACUUM INTO` gagal bila file tujuan sudah ada; gunakan nama unik.
- Paket backup: `.enc` + `auth_meta.json` + manifest (versi skema, versi app,
  hash, jumlah transaksi, `cipher_version`).
- Restore: dekripsi ke file temp -> `PRAGMA integrity_check` -> cocokkan
  manifest -> backup DB lama -> swap. Jika salah satu langkah gagal, DB aktif
  tidak boleh berubah.
- Setelah restore, jalankan audit cache dan `PRAGMA foreign_key_check`.

## 17. Keamanan & batas jujur

- Password admin: PBKDF2-HMAC-SHA256 600.000 iterasi -> HKDF label `KEK` dan
  `Auth Key` -> unwrap DEK. Verifikasi password = tag GCM slot `admin` valid.
- Slot `recovery` membungkus DEK yang sama. Recovery key ditampilkan sekali.
- AES-256-GCM nonce 12 byte acak baru setiap enkripsi.
- `PRAGMA rekey` dipakai saat kunci diganti agar backup lama tidak bisa dibuka
  dengan kunci baru.
- PIN staf = otorisasi UI + jejak audit, **bukan** lapisan enkripsi. Backoff
  memakai `failed_attempts`/`locked_until`.
- Update `failed_attempts`/`locked_until` wajib **atomik** terhadap login
  paralel: satu DB transaction, baca-lalu-tulis di bawah kunci tulis yang sama
  (mis. `UPDATE ... WHERE id = ?` yang mengembalikan jumlah baris terpengaruh),
  sehingga dua percobaan PIN salah tidak saling menimpa dan tidak bisa
  melewati ambang.
- UUIDv7 (`id`) dan timestamp ISO-8601 UTC berakhiran `Z` divalidasi di layer
  domain; skema tidak memaksanya lewat regex DB.
- Batas jujur: pemegang file DB + DEK dapat memodifikasi PIN/role/data bahkan
  trigger. `audit_log` adalah jejak audit aplikasi, **bukan** anti-tamper
  kriptografis.
- Tidak ada backdoor, tidak ada pemulihan data tanpa password/recovery key valid.
- Dilarang memakai `sqlcipher_flutter_libs`, `sqlite3_flutter_libs`, `sqflite`,
  atau `sqlcipher_library_windows`.

### 17.1 Buka Cepat (vault harian terpisah, Android)

Buka Cepat adalah opt-in eksplisit; ia **bukan** slot ketiga di
`auth_meta.json`. Bentuk `auth_meta.json` (`schema_version: 1`, slot `admin` +
`recovery`), header/paket `.enc`, `kPbkdf2DefaultIterations` 600000, dan
`pin_service.dart` tidak boleh berubah karena fitur ini.

- **Pagar kriptografi tetap di OS.** Entri DEK disimpan di secure storage
  perangkat yang dikunci biometrik/kunci layar. Siapa pun yang bisa membuka
  kunci layar perangkat dapat membuka data toko; kata sandi admin tetap
  berlaku sebagai cadangan.
- **Pemisahan namespace wajib.** Entri DEK di `posarus_device_vault_v1`
  (kunci `posarus.device_vault.entry.v1`); status opt-in dan penanda
  keberadaan yang non-rahasia di `posarus_device_vault_meta_v1` (kunci
  `posarus.device_vault.enabled.v1` dan `posarus.device_vault.present.v1`).
  Jangan mencampur keduanya.
- **Namespace biometrik tidak boleh disentuh saat opt-in mati.**
  `hasEntry()`/`containsKey()`/`initialize()` dapat memunculkan
  `BiometricPrompt` liar, jadi status login wajib memeriksa opt-in lebih dulu
  dan berhenti tanpa membuka namespace biometrik bila opt-in `false`.
- **Probe memakai opsi metadata non-enforcing.** `MethodChannel` resmi plugin
  (`plugins.it_nomads.com/flutter_secure_storage`) hanya boleh dipanggil untuk
  `isBiometricAvailable`/`isDeviceSecure`; jangan membuat channel atau kode
  native baru. Opsi biometrik penuh pada probe membuat tombol Buka Cepat tampak
  abu-abu di perangkat fisik.
- **Operasi hapus tidak boleh memicu prompt.** Di jalur `clear()`,
  `containsKey()` dan `delete()` memakai opsi non-enforcing
  (`enforceBiometrics: false`) dengan namespace dan algoritma yang sama;
  `store`/`read`/`hasEntry` tetap memakai opsi penuh (`enforceBiometrics: true`,
  `requireBiometricsPerOperation: true`).
- **Pengikat entri = SHA-256 byte mentah `auth_meta.json`.** Fingerprint tidak
  cocok berarti entri dibuang dan pengguna kembali ke kata sandi admin; tidak
  ada fallback diam-diam. Entri wajib dihapus pada: setup toko baru, ganti kata
  sandi admin, reset kata sandi dengan recovery key, restore `.enc`, serta
  kegagalan vault (entri rusak, `PlatformException`/`InvalidKeyException`,
  pengikat tidak cocok).
- **Urutan pembersihan:** `setOptedIn(false)` lebih dulu (namespace metadata,
  tanpa prompt), lalu `clear()` entri DEK. Jangan membalik urutan ini.
- **Sakelar tunggal.** Hanya satu toggle ON/OFF di Pengaturan; menyalakan
  maupun mematikan wajib dikonfirmasi kata sandi admin yang diverifikasi di
  lapisan domain (`unwrapDek`), bukan di UI. Tidak ada tombol "Atur Ulang Buka
  Cepat" terpisah; pembersihan otomatis saat entri rusak/kunci layar dicabut
  tetap dipertahankan.
- **Prompt otomatis di layar Login** hanya boleh berjalan bila
  `supported && optedIn && hasEntry && !entryInvalid`, paling banyak sekali per
  layar login, dijadwalkan lewat `addPostFrameCallback` + `scheduleFrame()`.
  Reset izin prompt hanya pada `paused`/`hidden` -> `resumed`; transisi
  `inactive -> resumed` (dialog sistem/notifikasi) **tidak** mereset.
- **State tawaran bukan rahasia.** `fast_unlock_offer_state.json`
  (`schema_version: 1`, `offers_shown`, `done`) di folder data aplikasi, di luar
  `auth_meta.json` dan `.enc`. Tawaran #1 = halaman penuh setelah rangkaian
  setup toko baru (formulir, PIN opsional, kunci pemulihan), sebelum beranda;
  tawaran #2 = dialog sekali di beranda pada login kata sandi berikutnya bila
  #1 dilewati.
- **Non-Android** (Windows/host tes) melaporkan
  `DeviceVaultUnavailableCode.platform`, vault nonaktif, dan login memakai
  kata sandi admin. Kode Android lain (`no_device_lock`, `no_enrollment`,
  `no_hardware`, `hw_unavailable`, `permission`, `plugin_missing`,
  `keystore_invalidated`, `unknown`) ditampilkan sebagai baris `Kode: <kode>`
  tanpa pesan mentah plugin.
- **DEK tidak pernah keluar dari domain** dan buffer 32 byte wajib di-zero
  setelah dipakai. Manifest aplikasi menambah `android.permission.USE_BIOMETRIC`
  di samping `CAMERA` yang sudah ada, dengan `android:allowBackup="false"`;
  tanpa izin jaringan atau penyimpanan legacy.

### 17.2 PIN admin dan dialog PIN staf

- **Ganti/atur PIN admin bersifat sekuensial.** Saat PIN sudah ada, verifikasi
  kata sandi admin (PBKDF2 600.000) dijalankan **lebih dulu** dan harus
  berhasil; derivasi PIN baru dijalankan setelahnya. Dilarang
  paralel/spekulatif: kata sandi salah tidak boleh mengubah PIN lama maupun
  membuang komputasi. Tahap (`verifyingPassword`, `savingPin`) wajib
  ditampilkan sebagai teks loading yang berbeda.
- **Dialog PIN staf auto-submit pada batas panjang.** Saat input mencapai
  `kPinMaxLength` (6 digit), verifikasi langsung dipicu tanpa menekan tombol.
  Wajib ada guard sekali-jalan agar rebuild tidak mengirim ganda; guard direset
  saat isian dikosongkan atau verifikasi gagal. Format tetap divalidasi
  `PinService` (4-6 angka) sebelum verifikasi.
- PIN staf tetap **otorisasi UI + jejak audit**, bukan enkripsi, dan tunduk
  pada `failed_attempts`/`locked_until` (§17).

### 17.3 Prasyarat build Windows

`flutter_secure_storage_windows 4.2.2` (transitif dari
`flutter_secure_storage`) membutuhkan komponen **C++ ATL** (`atlmfc`) pada
Visual Studio Build Tools 2022; tanpa `atlbase.h`/`atlstr.h`/`atls.lib`,
`flutter build windows --release` gagal `C1083`. Ini prasyarat toolchain, bukan
izin menambah kode native kustom ke proyek.

### 17.4 Format `auth_meta.json` v2 (ADR `0006`)

- Format v2 = `schema_version: 2` dengan **daftar slot** per akun pembuka DEK
  (`owner`, `admin`) + slot `recovery`. Semua slot membungkus **DEK yang
  sama**, dengan PBKDF2-HMAC-SHA256 600.000 + HKDF berlabel + AES-256-GCM
  nonce 12 byte acak seperti v1.
- **Ganti kredensial tidak sama dengan `rekey`.** Ganti kata sandi = bungkus
  ulang slot akun itu saja (DEK tetap). `PRAGMA rekey` hanya lewat aksi
  eksplisit Pemilik "Putar Kunci Data" yang membungkus ulang **semua** slot
  dalam satu alur + `integrity_check`, dan wajib memberi tahu bahwa backup lama
  tidak bisa dibuka lagi.
- Lockout akun non-pemegang-slot hidup di `auth_meta.json` (plaintext) dan
  bisa direset siapa pun yang memegang berkas; lockout pemegang slot dibaca
  dari DB. Keduanya batas jujur, bukan pagar kriptografis.
- Berkas v1 dibaca sebagai satu slot `owner` lalu ditulis ulang sebagai v2.
  Aplikasi belum dirilis publik, jadi tidak ada beban kompatibilitas cadangan
  lama; manifest `.enc` tetap wajib mencatat versi format slot yang dipakai.

## 18. Invariant DB yang harus dijaga

- `stock_movements` append-only.
- `products.stock_value >= 0`; qty `<= 0` => nilai `0` (dijaga domain + audit).
- `product_units`: satu unit dasar per produk, `conversion_factor = 1`.
- `transactions`: `paid_amount = total_amount + change_amount`; status void
  wajib punya `approved_by`, `voided_at`, dan `void_reason` non-kosong; invoice
  unik dan sesuai format.
- `stock_transfers`: asal != tujuan; item `qty > 0`.
- `transaction_items.value_applied >= 0` dan disimpan permanen.
- Dokumen & log append-only: `transactions` hanya boleh `completed -> voided`
  (kolom historis terkunci), `transaction_items` tidak bisa diubah/dihapus,
  header/item transfer `completed` terkunci, `audit_log` tidak bisa
  diubah/dihapus.
- Semua FK memakai `ON DELETE RESTRICT` kecuali yang eksplisit di skema
  (`product_units` -> produk `CASCADE`, `transactions.customer_id` -> customer
  `SET NULL`). `stock_transfer_items` -> transfer memakai `RESTRICT`.

## 19. Versi aplikasi: cek dan perbarui sebelum merge/rilis

- **Wajib** sebelum merge fitur ke `main` atau membuat build rilis baru:
  cek dan perbarui versi aplikasi sampai sinkron di `version:` di
  `pubspec.yaml`, `kAppVersion` di `lib/domain/services/app_bootstrap.dart`,
  serta tes/dokumen yang menyebut versi. Jangan merge/build dengan versi
  yang basi atau tidak sinkron.
- **Perubahan besar** (fitur baru yang mengubah alur pengguna, penambahan
  dependensi inti, atau perubahan arsitektur/format): naikkan angka **titik
  ke-2** lalu reset angka titik ke-3 ke `0`. Contoh:
  `0.9.1-alpha+8` -> `0.10.0-alpha+9`.
- **Perubahan minor** (perbaikan bug, penyesuaian UI/teks, atau peningkatan
  kecil tanpa mengubah alur inti): naikkan angka **titik ke-3**. Contoh:
  `0.9.1-alpha+8` -> `0.9.2-alpha+9`.
- **Build number (`+N`)** selalu naik pada setiap build/rilis baru agar
  `versionCode` Android tidak bentrok. Angka titik ke-1 (`n.0.0`) hanya
  berubah untuk rilis besar/stabil atau perubahan tidak kompatibel yang
  disetujui pemilik.
- Kenaikan versi menunggu keputusan pemilik: agen hanya mengaudit dan
  mengusulkan, tidak menaikkan versi diam-diam.

## 20. Pemisahan 2 aplikasi (`O&A` & `C&W`) — ADR `0006`

Aturan di bawah berlaku sebagai target track **Pemisahan 2 Aplikasi**
(`docs/PROGRESS.md`). Fase A (dokumen), Fase B (skema v005 + lapisan
kripto `Ed25519`/`PSREV01`), Fase C (mesin replay + audit ulang + rollback di
`lib/domain/sync/`), Fase D (berkas temp + POS offline `C&W`), Fase E (Menu
Audit/Tutup Buku `O&A`), dan Fase F (pairing `PSRPAIR1/2` + dua entry point)
sudah selesai di repo; sisa Fase F = build dua aplikasi + uji fisik.
Kode/skema v005 hanya boleh ada sejak Fase B; pemanggil alur impor/closing
(entry point `O&A`/`C&W`, UI) baru ada sejak Fase D-F.

### 20.1 Topologi dan batas data

- Buku besar (`stock_movements`, `transactions`), nilai persediaan
  (`stock_value`, `last_cost`, `cost_known`), master resmi, laporan, cadangan
  `.enc`, dan Pengaturan **hanya** di DB Utama aplikasi `O&A`.
- Aplikasi `C&W` memakai **2 berkas DB temp terpisah** (`cashier.db`,
  `warehouse.db`), masing-masing DEK lokal, akun, dan `catalog_version`
  sendiri. Berkas kasir **tidak pernah** memuat harga beli/modal.
- Satu perangkat `C&W` boleh bergantian peran **asal beda akun**: ganti peran =
  tutup berkas aktif lalu buka berkas lain.
- `C&W` tidak pernah menerima DEK DB Utama dan tidak pernah menulis langsung
  ke master/buku besar.

### 20.2 Pairing dan kunci perangkat

- Tanda tangan paket: **Ed25519**; privat di perangkat, publik (32 byte hex) di
  `paired_devices`. Implementasi memakai `cryptography ^2.9.0` (`DartEd25519`),
  tanpa dependensi baru.
- Pairing offline dua berkas: `PSRPAIR1` (dibuat `O&A`, memuat `device_id`,
  `device_code`, `allowed_role`, `warehouse_id`, `pairing_secret`) ->
  `PSRPAIR2` (dibuat perangkat, memuat kunci publik + HMAC atas payload dengan
  `pairing_secret`) -> diimpor `O&A`, isi `paired_at`.
- `device_code` tepat 4 alfanumerik, unik antar-perangkat dan terhadap
  `settings.device_code` perangkat `O&A`.
- Pencabutan hanya menolak impor berikutnya: paket dengan
  `created_at <= revoked_at` tetap diterima, setelah itu masuk karantina
  `device_revoked`.

### 20.3 Amplop `PSREV01`

- Magic `PSREV01` + header JSON (<= 1 MiB) + nonce 12 byte + ciphertext
  AES-256-GCM + signature Ed25519.
- Kunci amplop `HKDF-SHA256(pairing_secret, info="posarus.sync.envelope.v1")`;
  AAD mengikat header kanonik.
- Header wajib: versi format, `device_id`, `device_code`, `allowed_role`,
  `warehouse_id`, `business_date`, `event_count`, `schema_version` berkas temp,
  `app_version`, `cipher_version`, `created_at`, `payload_sha256`.
- Validasi impor berhenti di kegagalan pertama: ukuran berkas (<= 64 MiB) ->
  header -> signature -> tag GCM -> perangkat dikenal/belum dicabut ->
  izin peran atas jenis event -> bentuk event -> dedup -> karantina. Gagal satu
  langkah = tidak ada yang ditulis.

### 20.4 Karantina dan dedup

- Paket masuk ke `staging_events` + `staging_event_lines`,
  `staging_products` + `staging_product_units`; **tidak pernah** langsung ke
  `products`/`stock_movements`.
- `new_product` bukan event terpisah: barang baru masuk sebagai event
  `purchase` dengan `product_ref` sementara. Satu nota fisik = satu event.
- `event_id` (UUIDv7) unik dan **idempoten**: impor ganda aman. Registry
  `applied_events` bersifat **permanen dan append-only**; jangan dipangkas
  retensi atau hilang saat restore.
- `staging_events` tidak boleh di-`DELETE`; penolakan/karantina wajib alasan +
  `audit_log`.

### 20.5 Urutan replay dan audit ulang

- Total order replay: `(business_date, created_at, type_priority, device_id,
  event_id)`; barang masuk sebelum penjualan, `void_sale` tepat setelah
  penjualan yang dibatalkan. Urutan menentukan nilai (lihat AT-08).
- Paket dengan `|created_at - received_at| > 15 menit` masuk karantina
  `clock_skew`.
- Replay wajib memakai `costing.dart` dan `rules.md` §4 apa adanya.
- Eksekusi satu DB transaction, lalu audit ulang **sebelum** `COMMIT`:
  `SUM(qty_delta)`, `SUM(value_delta)`, `PRAGMA foreign_key_check`, unik
  barcode, `qty <= 0 => stock_value = 0`, `stock_value >= 0`,
  `paid = total + change`, format invoice. Gagal satu cek = rollback seluruh
  batch.

### 20.6 Batch Closing dan 3 keputusan

- Peristiwa resmi menunggu aksi **Tutup Buku / Proses Batch Closing**; tidak
  masuk otomatis per berkas yang tiba lebih dulu.
- Keputusan per item: **konfirmasi jadi barang baru** (boleh mengedit salah
  ketik sebelum masuk, karena buku besar append-only), **gabungkan ke barang
  resmi** (`temp_entity_aliases`), atau **tolak/karantina** (alasan +
  `audit_log`).
- **Hanya `warehouse` boleh menambah barang baru**, dan barang baru baru boleh
  dijual setelah closing + konfirmasi admin di DB Utama. Tidak ada sync
  katalog tengah hari.

### 20.7 Sinkron balik katalog

- Setelah batch `applied`, DB Utama menaikkan `settings.catalog_version` dan
  mengirim katalog resmi + `temp_entity_aliases` + daftar `event_id` diterima.
- Perangkat memperbarui `catalog` (`local_temp` -> `synced`), menerapkan
  koreksi admin, lalu **menghapus** baris event yang sudah terkonfirmasi (Q7).
  Registry ringan `sent_events` (tanpa uang) tetap disimpan untuk idempotensi.

### 20.8 Berkas temp `C&W`: skema minimum

- Tabel wajib per berkas: `catalog_products`/`catalog_items`,
  `pending_events` + lines, `sent_events`, `local_staff`, `local_settings`
  (`store_timezone`, identitas struk, `device_code`, `role`,
  `catalog_version`, `last_invoice_seq`), plus snapshot qty dan
  `customers.phone` baca-saja.
- Seluruh tabel `STRICT` dan wajib memakai `CHECK` yang sama dengan DB Utama:
  format invoice, `paid = total + change`, `qty > 0`, `factor > 0`,
  `is_base_unit => factor = 1`, uang/qty `INTEGER`.
- `pending_events` append-only (trigger menolak `UPDATE`/`DELETE`); diberi
  header + lines agar satu nota multi-item tidak kehilangan header.

### 20.9 Autentikasi dan sesi `C&W`

- Berkas temp dibuka sekali saat buka toko (Android: Buka Cepat Keystore bila
  tersedia; Windows: kata sandi perangkat, PBKDF2 600.000 hanya sekali).
- Ganti shift memakai akun lokal perangkat (`local_staff`, `staff_id` resmi +
  PIN) dengan KDF cepat. Konstanta **dikunci 25.000** iterasi
  (`kCwPinPbkdf2Iterations`, lihat ADR `0006` §8) setelah pengukuran rilis di
  Infinix Hot 40i `X6528B` (25k = 949 ms, 50k = 1.900 ms, 100k = 3.803 ms;
  spike `spike/pin_kdf_bench.dart`), pita diterima **500-2.000 ms**. DEK DB
  Utama tetap 600.000 dan tidak ikut berubah.
- `failed_attempts` + `locked_until` wajib (ambang 5, backoff 5-60 menit,
  update atomik seperti §17). Durasi sesi diatur Admin/Pemilik
  (`settings.cw_session_timeout_minutes`, default 15) dan wajib ditutup pada
  `closing_cutoff`.

### 20.10 Batas jujur track ini

- Satu perangkat `C&W` memegang dua berkas temp; pemisahan nilai persediaan
  adalah batas berkas + akun, bukan batas kriptografis.
- Pencabutan perangkat tidak menghentikan perangkat tanpa jaringan.
- Admin memegang slot pembuka DEK DB Utama yang sama dengan Pemilik.
- Kasir bisa membatalkan penjualannya sendiri; kontrolnya audit + konfirmasi
  closing.
- `applied_events` dan `audit_log` adalah jejak aplikasi, bukan anti-tamper
  kriptografis terhadap pemegang DB + DEK.
