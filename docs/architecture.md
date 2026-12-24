# Arsitektur posarus (`kasir_app`)

Status: **draf Bagian 2**, menunggu audit model kuat. Dokumen ini, bersama
`docs/rules.md`, `docs/schema_v2.sql`, dan `docs/schema_v2.md`, adalah sumber
keputusan teknis proyek. `docs/spec.md` tidak dipakai.

## 1. Prinsip

- Local-first dan offline-strict. Buku besar toko hidup hanya di aplikasi
  `O&A` (Pemilik/Admin); aplikasi `C&W` (Kasir/Gudang) memegang katalog +
  antrean peristiwa. Keduanya tanpa server dan tanpa akun cloud. Sinkronisasi
  antre-peristiwa memakai berkas fisik pada fase 1 (ADR `0006`), lalu LAN
  lokal, lalu cloud pada fase terpisah yang butuh izin jaringan + ADR baru.
- Flutter untuk Android dan Windows. Tanpa kode native kustom milik proyek
  (tanpa C++, Kotlin, CMake, NDK). Satu-satunya pemakaian `MethodChannel` di
  Dart adalah channel resmi plugin `flutter_secure_storage` untuk probe
  kesiapan Buka Cepat; tidak ada channel atau kode native baru.
- SQLCipher 4 lewat `package:sqlite3` 3.x dan build hooks.
- Uang dan qty adalah integer. Semua waktu disimpan UTC.
- Buku besar append-only. Koreksi dilakukan dengan mutasi baru, bukan edit/hapus.
- Satu peristiwa bisnis = satu DB transaction yang menulis dokumen, mutasi, dan
  cache sekaligus.

## 2. Struktur folder

```text
lib/
  core/
    crypto/        # KDF, HKDF, AES-256-GCM, key slot, recovery key, PIN,
                   # Ed25519 tanda tangan perangkat + amplop PSREV01,
                   # abstraksi DeviceKeyVault (murni Dart)
    db/            # SATU-SATUNYA tempat SQL tulis; open/pragma/migrasi/audit
    errors.dart
    utils/         # clock UTC, UUIDv7, generator nomor invoice
  domain/
    backup/        # snapshot, paket .enc, manifest, restore
    queries/       # query baca khusus (lihat §4)
    sync/          # amplop PSREV01, tanda tangan perangkat, replay +
                   # audit ulang Batch Closing (ADR 0006, Fase C/D)
    services/      # costing + post_sale/post_purchase/post_void/...
                   # + adapter vault perangkat & state tawaran Buka Cepat
  features/        # UI per fitur; TIDAK boleh impor core/db
  main_owner.dart  # entry point aplikasi O&A (Pemilik/Admin), DB Utama
  main_cw.dart     # entry point aplikasi C&W (Kasir/Gudang), 2 berkas temp DB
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
    ├────────>  domain/backup/  ─────────┤
    │                                    │
    └────────>  domain/sync/  ───────────┘
                     │
                     └────────>  core/crypto/  (Ed25519, HKDF, AES-256-GCM)

features/  ──>  domain/services/  ──>  core/crypto/  (DeviceKeyVault)
features/  ──>  domain/queries/  ──>  core/db/
```

Aturan arah:

- `core/crypto/` tidak bergantung pada UI maupun DB. Murni Dart + primitif
  kripto, termasuk antarmuka `DeviceKeyVault`.
- Adapter platform `flutter_secure_storage_device_key_vault.dart` berada di
  `domain/services/` dan mengimplementasikan `DeviceKeyVault`, sehingga
  `core/crypto/` tidak pernah mengimpor plugin platform.
- `core/db/` tidak bergantung pada `domain/` atau `features/`.
- `domain/services/` memakai `core/db/` dan fungsi murni `costing.dart`.
- `domain/backup/` memakai `core/crypto/` dan `core/db/`.
- `domain/sync/` memakai `core/crypto/` (tanda tangan Ed25519 + amplop
  `PSREV01`) dan `core/db/` (tulis karantina). Replay wajib memakai
  `costing.dart`; aturan pembulatan tidak boleh diduplikasi.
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
   ditunda. Sejak skema **v006**, `staff_users` dan `paired_devices` memakai
   hapus permanen lunak (`deleted_at` sekali isi): baris tetap tersimpan untuk
   riwayat transaksi/audit, tidak muncul di UI, dan UUID maupun kode perangkat
   tidak pernah dipakai ulang. `DELETE` fisik ditolak trigger.
2. **Buku besar (append-only)** — `stock_movements`. Trigger menolak `UPDATE`
   dan `DELETE`. `qty_delta` dan `value_delta` adalah sumber kebenaran stok dan
   nilai persediaan.
3. **Dokumen** — `transactions`, `transaction_items`, `stock_transfers`,
   `stock_transfer_items`, `audit_log`.
4. **Karantina (Track Pemisahan 2 Aplikasi, ADR `0006`)** — `staging_events` +
   `staging_event_lines`, `staging_products` + `staging_product_units`,
   `temp_entity_aliases`, `applied_events`, `paired_devices`,
   `batch_closings`. Paket `C&W` hanya boleh menulis ke lapisan ini. Buku besar
   dan master resmi ditulis oleh prosedur Batch Closing dalam **satu** DB
   transaction, setelah audit ulang. DDL v005 sudah masuk migrator (Fase B),
   mesin replay/audit/rollback ada di `lib/domain/sync/` (Fase C), berkas temp
   + POS offline `C&W` ada sejak Fase D, Menu Audit/Tutup Buku `O&A` sejak Fase
   E, dan pairing perangkat + dua entry point (`main_owner.dart`, `main_cw.dart`)
   sejak Fase F. Sisa Fase F: `flutter build` dua aplikasi + uji fisik.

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

### 5.1 Peran dan kapabilitas (RBAC)

- `staff_users.role` memakai token `owner`, `admin`, `warehouse`, `cashier`
  (label UI: Pemilik, Admin, Gudang, Kasir). Sumber kebenaran matriks ada di
  `lib/domain/services/staff_roles.dart`.
- `AppSession` menyimpan `activeStaffId`/`activeStaffName`/`activeStaffRole`.
  Bila tepat satu staf aktif, sesi langsung memilihnya; bila dua atau lebih,
  staf aktif `null` sampai pengguna memilih. `adminStaffId` tetap menandai
  pemegang DEK (kata sandi/recovery/Buka Cepat) dan dipakai untuk aksi yang
  diotorisasi PIN owner/admin, seperti persetujuan void.
- `requireCapability(session, capability)` di
  `lib/domain/services/session_guard.dart` menolak dengan
  `DomainAuthorizationException` bila belum ada staf aktif atau peran tidak
  berwenang (deny by default). Guard dipanggil di `PosService`,
  `ProductService`, `StockService`, `ReportsService`, `StoreSettingsService`,
  `StoreBackupService`, `StaffDirectoryService`, dan `AuditService`.
- `StaffDirectoryService` mengelola staf/peran/PIN khusus Pemilik, menjaga
  minimal satu Pemilik aktif, dan mencegah staf menonaktifkan dirinya sendiri
  saat bertugas.
- DEK tetap hanya di RAM dan tidak pernah diturunkan dari PIN staf. PIN adalah
  otorisasi UI + jejak audit. Rincian keputusan di
  `docs/adr/0005-rbac-4-beranda.md`.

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

`auth_meta.json` mendukung dua slot pada format v1:

- `admin` — dibuka dengan password admin.
- `recovery` — dibuka dengan recovery key acak yang ditampilkan sekali saat
  setup dan disimpan pengguna di luar aplikasi.

Kedua slot membungkus DEK yang sama. Menghapus/mengganti salah satu slot tidak
mengubah data. Verifikasi password = proses unwrap slot `admin`; tag GCM gagal
berarti password salah. Tidak ada `password_hash` Bcrypt terpisah.

**Format v2 (ADR `0006`, Fase B):** `schema_version: 2` berisi **daftar slot**
(satu slot per akun pembuka DEK: Pemilik, Admin) + slot `recovery`. Semua slot
membungkus DEK yang sama dengan parameter KDF/HKDF/AES-GCM yang identik.
Batas jujur: Admin memegang slot pembuka DEK yang sama, sehingga pembatasan
fitur khusus Pemilik tetap RBAC + `audit_log`, bukan batas kriptografis.
`PRAGMA rekey` dipisah dari ganti kredensial: ganti kata sandi hanya membungkus
ulang slot akun itu, sedangkan rekey adalah aksi eksplisit Pemilik
("Putar Kunci Data") yang membungkus ulang semua slot.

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

### 6.5 Buka Cepat (vault harian `os_keystore`, Android)

Buka Cepat adalah opt-in eksplisit untuk membuka sesi harian **tanpa PBKDF2
600.000** dengan memindahkan proteksi lokal ke kunci layar/biometrik OS.
Implementasinya sudah masuk ke `main` (`333cb7f`, basis `0.9.1-alpha+8`)
sebagai vault terpisah, bukan slot baru di `auth_meta.json`.

- **Abstraksi murni Dart:** `DeviceKeyVault` di
  `lib/core/crypto/device_key_vault.dart` berisi kontrak `isSupported`,
  `probe`, `isOptedIn`, `setOptedIn`, `hasEntry`, `store`, `read`, `clear`,
  `DisabledDeviceKeyVault`, `DeviceVaultRecord` (JSON versi 1, pengikat 64 hex,
  DEK 32 byte, di-zero saat `dispose`), dan `deviceVaultBindingForAuthMeta()`.
- **Adapter platform:** `FlutterSecureStorageDeviceKeyVault` di
  `lib/domain/services/flutter_secure_storage_device_key_vault.dart` memakai
  `flutter_secure_storage ^11.2.0` (resolusi 11.2.0).
- **Layanan domain:** `AppBootstrap.deviceVaultStatus()`,
  `setDeviceVaultEnabled()`, `setFastUnlockWithPassword()`, dan
  `unlockWithDeviceVault()` (Stopwatch -> event diagnostik
  `vault_unlock_timing`, tanpa `unwrapDek`) mengembalikan `DeviceVaultStatus`
  dan `FastUnlockOutcome`; DEK tidak pernah melewati lapisan UI.
- **Probe:** `MethodChannel('plugins.it_nomads.com/flutter_secure_storage')`
  memanggil `isBiometricAvailable` lalu `isDeviceSecure` memakai opsi metadata
  non-enforcing; plugin 11.2.0 mengekspos kedua metode itu. Kegagalan dipetakan
  ke allowlist `DeviceVaultUnavailableCode`, bukan pesan mentah.
- **Pemisahan total:** `auth_meta.json` tidak berubah bentuk
  (`schema_version: 1`, slot tetap `admin` dan `recovery`), header/paket `.enc`
  tidak berubah, dan entri DEK tidak ikut keduanya.
- **Namespace berbeda:** entri DEK berbiometrik di `posarus_device_vault_v1`
  (kunci `posarus.device_vault.entry.v1`); status opt-in non-rahasia dan
  penanda keberadaan di `posarus_device_vault_meta_v1` (kunci
  `posarus.device_vault.enabled.v1` dan `posarus.device_vault.present.v1`).
  Pemeriksaan status tidak membuka namespace biometrik saat opt-in mati.
- **Pengikat:** setiap entri menyimpan SHA-256 byte mentah `auth_meta.json`.
  Ganti kata sandi admin, setup toko baru, atau restore `.enc` mengubah
  fingerprint sehingga entri lama otomatis tidak cocok.
- **State tawaran lokal:** `fast_unlock_offer_state.json` (`schema_version: 1`,
  `offers_shown`, `done`) di folder data aplikasi, di luar `auth_meta.json` dan
  `.enc`. Tawaran #1 tampil sebagai halaman penuh setelah rangkaian setup toko
  baru (formulir, PIN opsional, kunci pemulihan), **sebelum** beranda; tawaran
  #2 tampil sekali sebagai dialog di beranda pada login kata sandi berikutnya
  bila #1 dilewati.
- **Kontrol tunggal:** hanya satu sakelar ON/OFF di Pengaturan dan setiap
  perubahan wajib dikonfirmasi kata sandi admin. Tidak ada tombol reset manual
  terpisah; entri rusak dibersihkan otomatis di jalur buka cepat
  (`unlockWithDeviceVault`).
- **Non-Android:** adapter mengembalikan
  `DeviceVaultProbe.unavailable(DeviceVaultUnavailableCode.platform)`, vault
  nonaktif, dan login tetap memakai kata sandi admin.

Prasyarat build Windows: `flutter_secure_storage_windows 4.2.2` (transitif)
membutuhkan komponen **C++ ATL** (`atlmfc`) dari Visual Studio Build Tools
2022. Mesin build terverifikasi memakai VS Build Tools 2022 `17.14.47` (MSVC
`14.44.35207`) dengan `atlbase.h`, `atlstr.h`, dan `atls.lib`; tanpa komponen
itu `flutter build windows --release` gagal di `atlstr.h`. Kode proyek tetap
tanpa native kustom; `MethodChannel` hanya dipakai untuk memanggil channel
resmi plugin (probe), bukan channel buatan sendiri.

Ekspor `.enc` ke luar folder aplikasi **sudah tersedia** (§8.3). Belum
diimplementasikan (backlog): deteksi Windows Hello, Better Auth/multi-role,
dan cloud sync.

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

### 8.3 Ekspor `.enc` ke luar direktori aplikasi

1. Pilih berkas `.enc` dari folder cadangan aplikasi, lalu validasi sumber
   **sebelum** dialog dibuka: berkas ada, ukuran <= `kMaxBackupFileBytes`
   (128 MiB), dan header paket dibaca lewat
   `StoreBackupService.readBackupHeaderAuthMeta` (magic `PSRBAK01`, versi
   format, header <= 1 MiB, `auth_meta`). Hanya awalan berkas yang dibaca,
   bukan seluruh isi.
2. Android: `flutter_file_dialog: ^3.3.8` membuka SAF
   (`ACTION_CREATE_DOCUMENT`) dengan `sourceFilePath` + `fileName`; plugin
   menyalin langsung dari berkas sumber ke URI pilihan pengguna lewat stream
   native, jadi paket tidak dimuat ke RAM. Manifest plugin kosong: tidak ada
   izin baru. Plugin hanya untuk Android/iOS; Windows memakai jalur lain.
3. Windows: `file_selector` `getSaveLocation` (filter `enc`) memilih tujuan,
   lalu `copyBackupStream` menyalin lewat `source.openRead()` ->
   `RandomAccessFile.writeFrom` dengan pagar ukuran yang sama. Tujuan yang
   menunjuk berkas sumber yang sama ditolak (`kBackupExportSamePathMessage`)
   agar cadangan tidak tertimpa.
4. Berkas sumber hanya dibaca; berkas tujuan parsial dihapus bila gagal.
   Abstraksi `BackupExportSaver`/`PlatformBackupExportSaver` dan plugin dialog
   hidup di `lib/features/backup/backup_export_saver.dart`, sehingga
   `lib/domain/` tetap bebas impor plugin UI. Manifest Android tetap tanpa
   izin penyimpanan lama maupun jaringan.

## 9. Migrasi

- Versi skema disimpan di `PRAGMA user_version`.
- Migrasi bernomor di `lib/core/db/migrations/`, dengan pola
  **buat tabel baru -> salin -> ganti nama**.
- Saat rebuild: matikan `foreign_keys`, buat/salin, ganti nama, nyalakan
  `foreign_keys`, lalu `PRAGMA foreign_key_check`.
- Migrasi dan perubahan skema harus memperbarui `docs/schema_v2.sql` dan
  `docs/schema_v2.md` dalam commit yang sama.
- Berkas temp `C&W` (`cashier.db`, `warehouse.db`) punya jalur skema sendiri di
  `lib/core/db/temp/` dengan `PRAGMA user_version` terpisah; `docs/schema_v2.sql`
  tetap sumber utama **DB Utama** saja.

## 10. Fitur/modul yang ditunda

Ditunda sampai keputusan baru; jangan dikerjakan diam-diam:

- FIFO / lapisan biaya per batch.
- UI multi-satuan lanjutan dan decimal place (DP) unbounded. Skema hanya
  menyimpan `conversion_factor` integer.
- Windows Hello dan Buka Cepat di luar Android. `os_keystore` **sudah
  diimplementasikan** sebagai Opsi C terbatas Android (`DeviceKeyVault`, lihat
  §6.5), bukan lagi slot `auth_meta.json`.
- Cloud sync (fase lanjut ADR `0006`): butuh izin `INTERNET` + notifikasi
  otomatis, sehingga wajib ADR baru + revisi `threat_model.md` saat itu.
- Mode LAN lokal antar-perangkat (fase 2 ADR `0006`), setelah transport berkas
  terbukti di tes.
- Utang/piutang, retur, dan UI `customers` (tabelnya sudah ada).
- `catalog_templates`.
- Argon2id dan distribusi Play Store.

## 11. Batas keamanan yang jujur

- Enkripsi melindungi file DB saat aplikasi tertutup dan backup. Setelah DB
  terbuka, data ada di memori proses.
- PIN staf bukan enkripsi; ia mengatur alur otorisasi dan audit.
- Recovery key yang hilang tidak bisa dipulihkan. Tidak ada backdoor.
- Buka Cepat memindahkan pagar ke kunci layar/biometrik OS: siapa pun yang bisa
  membuka kunci layar perangkat dapat membuka data toko tanpa kata sandi admin.
  Kunci harian tidak ikut cadangan, tidak disinkronkan, dan dihapus saat kata
  sandi admin diganti atau data dipulihkan. Di luar Android fitur tidak aktif,
  sehingga login selalu memakai PBKDF2 600.000.
- Perlindungan terhadap malware/perangkat yang sudah di-root di luar lingkup
  aplikasi.
- Aplikasi `C&W` tidak pernah memegang DEK DB Utama, `stock_value`/`last_cost`,
  laba, laporan omzet, cadangan `.enc`, atau Pengaturan toko. Nilai persediaan
  hanya ada di perangkat `O&A`.
- Satu perangkat `C&W` boleh memegang dua berkas temp DB (kasir dan gudang)
  dengan akun terpisah; berkas kasir tidak pernah memuat harga beli/modal.
  Pemisahan ini adalah batas berkas + akun, bukan batas kriptografis terhadap
  pemegang perangkat.
- Pencabutan perangkat (`paired_devices.revoked_at`) hanya menolak impor paket
  berikutnya; tanpa jaringan ia tidak menghentikan perangkat yang sudah diputus.
- Hapus permanen staf/perangkat (`deleted_at`, skema v006) hanya menyembunyikan
  baris dari daftar hidup; perangkat yang masih memegang kunci lama tetap bisa
  membuat paket, tetapi impornya ditolak sebagai "perangkat tidak dikenal".
- Selama Admin memegang slot pembuka DEK DB Utama yang sama, pembatasan fitur
  khusus Pemilik adalah RBAC + `audit_log`, bukan batas kriptografis.
- Kasir dapat membatalkan penjualan hari itu dengan PIN sendiri (ADR `0006`
  §8); kontrolnya adalah jejak audit + konfirmasi admin saat closing, bukan
  pencegahan seketika.
