# PROGRESS: posarus (kasir UMKM) - Flutter + SQLCipher

Dokumen ini adalah SATU-SATUNYA sumber status proyek. Disimpan di
`docs/PROGRESS.md`, encoding UTF-8 tanpa BOM, dan di-track Git (tidak lagi
di-ignore). Jangan membuat salinan kedua di root repo.

## Aturan kerja (untuk pemilik dan agen AI)
1. Baca file ini dulu. Kerjakan **hanya bagian bertanda ▶**.
2. Bagian berikutnya baru dimulai setelah **Pintu keluar** bagian sebelumnya terpenuhi.
3. Satu bagian = satu commit (atau satu rangkaian commit) dan satu laporan singkat.
4. Di akhir sesi: ubah tanda, isi Catatan, jangan menyentuh file di luar bagian aktif.
5. Jika menemukan masalah di bagian lain, catat di "Temuan", jangan diperbaiki diam-diam.
6. **Aturan transisi bagian:** saat Bagian N ditutup, ubah Bagian N menjadi ✅
   dan tandai Bagian N+1 menjadi ▶ **dalam commit yang sama**.
7. Item ⛔ di Bagian 1 adalah **gerbang tertunda**: tidak menahan
   Bagian 2-6, tetapi **WAJIB ✅ sebelum Bagian 7** (`lib/features/` UI) dimulai.
   Status 19 Des 2026: **tidak ada item ⛔ tersisa** (1c-app-windows dan
   1d-android sudah ✅), jadi syarat masuk Bagian 7 terpenuhi.

Legenda: ✅ selesai | ▶ sedang dikerjakan | ⏭ berikutnya | ⬜ nanti | ⛔ terblokir

## Ringkasan

| # | Bagian | Status | Pintu keluar |
|---|---|---|---|
| 0 | Scaffold proyek, folder, dependensi | ✅ | `flutter pub get` sukses |
| 1 | Spike SQLCipher | ✅ | Laporan lengkap + keputusan metode snapshot |
| 2 | Dokumen: `architecture.md`, `rules.md`, `schema_v2.sql`, `schema_v2.md`, `acceptance_tests.md` | ✅ | Skema SQL lolos dijalankan di SQLite, tes penerimaan tertulis |
| 3 | `lib/core/db/`: open_db, pragma, migrasi bernomor, `db_audit.dart` | ✅ | `test/db/` lolos (buka DB, migrasi, audit cache) |
| 4 | `lib/core/crypto/`: KDF, HKDF, AES-256-GCM, key slot, recovery key, PIN | ✅ | `test/crypto/` lolos, ganti password tanpa enkripsi ulang |
| 5 | `lib/domain/services/`: `costing.dart`, `post_sale`, `post_purchase`, `post_void`, `post_adjustment`, `post_transfer` | ✅ | `test/domain/` lolos (invarian nilai persediaan) |
| 6 | `lib/domain/backup/`: audit cache, snapshot `VACUUM INTO`, `.enc`, manifest, restore | ✅ | `test/backup/` lolos (backup, restore, integrity_check) |
| 7 | Fitur UI `lib/features/`: setup, auth, products, pos, stock, reports, backup, settings | ✅ | Tiap fitur: tes penerimaan terkait lolos |
| 8 | Tes integrasi (5 kriteria) dan build APK + exe | ✅ | 5 kriteria lolos di Android dan Windows |

### Riwayat rilis setelah Bagian 8

| Versi | Fokus | Status | Bukti |
|---|---|---|---|
| `0.8-alpha`–`0.8.5-alpha+5` | Gelombang 1–4, polish UI/UX, identitas & native Windows | ✅ | 420/420 tes; detail di Backlog Lanjutan (Gelombang 1–4, P2) |
| `0.9.0-alpha` | Fondasi rilis signed & offline-strict | ✅ | 420/420; `f0b7cb9`; APK arm64 30.752.958 byte + EXE |
| `0.9.1-alpha+8` | Pemilih berkas `.enc` + restore Android SAF | ✅ | 444/444; `dd91582` + `518bc4c`; APK arm64 30.757.123 byte |
| `0.10.0-alpha+9` | Buka Cepat (vault harian) + ekspor `.enc` | ✅ | 550/550; `333cb7f` + `b910fec` + `c3e128f`; APK arm64 30.922.300 byte |
| `0.11.0-alpha+10` | Skema v003 (nomor HP pelanggan) + struk WhatsApp | ✅ di branch, uji fisik ✅ | 563/563; `8302f9c` + branch `feat/wa-receipt`; APK arm64 30.923.301 byte (`versionCode` 2010) |
| `0.12.0-alpha+11` | RBAC 4 peran, 4 beranda, Kelola Staf + pemisahan Pengaturan/Cadangan | ✅ di branch, uji lapangan lewat `1.1.0` | 613/613; `feat/rbac-role-home`; APK arm64 31.055.433 byte (`versionCode` 2011) |
| `0.16.0-alpha+16` | Bagian 8.5 struk PNG + berbagi WhatsApp; POS/katalog `C&W`; hapus lunak staf/perangkat (v006) | ✅ di branch, diuji lewat `1.1.0` | 755/756 (flake lama `auth_meta`); `5b815b7` + `26547a3` + `839fbd4` + `d77ca86` (versi); APK arm64 owner 31.672.609 byte, cw 29.627.657 byte (`versionCode` 2016) |
| `1.0.0+17` | Bagian 8.6 polish pra-1.0 (7 butir) + kustomisasi struk + Bantuan | ✅ (digantikan `1.1.0+18`) | 772/773 (flake lama `auth_meta`: timeout KDF 30 dtk, lolos sendiri); `351047d`; APK arm64 owner 31.655.942 byte, cw 29.610.178 byte (`versionCode` 2017) |
| `1.1.0+18` | Bagian 8.7 polish beranda/laci/pemisahan halaman + Bantuan penuh + installer Windows | ✅ dirilis 25 Des 2026 | 778/778; tag `v1.1.0` (`7eb7907`); APK arm64 owner 31.721.858 byte, cw 29.610.174 byte (`versionCode` 2018); installer 13.879.792 byte |
| `1.1.1+19` | Tombol **Kirim Data ke O&A** di beranda `C&W`, paket katalog balik bertanda tangan `O&A`, **Katalog terkini**, scan barcode kamera di layar Kasir/Gudang `C&W`, dan perbaikan zona waktu toko | ✅ dirilis 25 Des 2026 sebagai `1.2.0+20` | 808/808; `954eee7` + `4dec9b2`; build uji terakhir `versionCode` 2019 |
| `1.2.0+20` | Rilis fondasi `O&A` + `C&W`: kunci tanda tangan instalasi `O&A`, paket katalog balik `PSREV01` bertanda tangan, **Katalog terkini**, nama berkas ekspor + ganti berkas, scan barcode kamera `C&W`, dan propagasi zona waktu toko | ✅ dirilis 25 Des 2026 (uji lapangan) | 808/808; tag `v1.2.0` (`bb05062`); APK arm64 owner 31.721.862 byte, cw 29.872.690 byte (`versionCode` 2020) + Windows `1.2.0+20`; isi `D:\Posarus-dist\1.2.0+20\` |
| `1.3.0+21` | Katalog mandiri `C&W` (kategori + cari nama/kategori/barcode), batch restok wajib pemasok dengan skema v007 (`suppliers`/`purchases`/`purchase_items`) + riwayat batch, QRIS/transfer di POS `O&A`, struk `C&W` setara `O&A` (identitas toko + urutan baru, catatan kaki kosong bersih), barcode + kamera di "Usul barang baru" | ⏳ diinstal ke Android 25 Des 2026, menunggu uji pemilik sebelum rilis GitHub `v1.3` | 817/817; APK arm64 owner 31.852.934 byte, cw 29.873.314 byte (`versionCode` 2021) |
| `1.4.1+23` | Perbaikan pasca-`1.4.0+22`: umpan balik langsung di kustomisasi struk (+ penanda belum disimpan), perataan hanya untuk header, tombol **Batalkan batch** di Gudang `C&W` | ✅ dirilis 26 Des 2026 | 836/836; APK arm64 owner 32.049.782 byte, cw 30.070.110 byte (`versionCode` 2023, `versionName` 1.4.1) + Windows `1.4.1+23`; isi `D:\Posarus-dist\1.4.1+23\` |

**Versi `1.2.0+20` (disetujui pemilik 25 Des 2026):** kunci tanda tangan
instalasi `O&A` + paket katalog balik `O&A -> C&W` (+ scan barcode dan
perbaikan zona waktu) adalah perubahan besar yang mengubah alur pengguna, jadi
angka titik ke-2 naik dan build number naik. `pubspec.yaml`, `kAppVersion`,
tes info sistem, README, dan artefak rilis disinkronkan pada commit versi.

**Versi `1.3.0+21` (disetujui pemilik 25 Des 2026):** katalog mandiri `C&W`,
batch restok wajib pemasok + dokumen pembelian (skema v007), riwayat batch,
pembayaran QRIS/transfer, dan struk `C&W` yang setara `O&A` juga perubahan
besar, jadi angka titik ke-2 naik dan build number naik. `pubspec.yaml`,
`kAppVersion`, tes info sistem, fixture paket, dan README disinkronkan. APK
arm64 owner/cw dipasang langsung ke perangkat pemilik untuk uji. Rilis
`1.4.0+22` menggantikan versi ini sebelum ada tag, jadi tag dan rilis GitHub
`v1.3` tidak dibuat.

**Versi `1.4.0+22` (disetujui dan lulus uji pemilik 26 Des 2026):** batch 8
butir (uang cepat `C&W`, riwayat `C&W` setara `O&A`, pairing dua halaman,
centang PIN baru, dropdown Supplier/Kategori, Android potret, halaman Audit
berkelompok) mengubah alur pengguna, jadi angka titik ke-2 naik dan build
number naik. `pubspec.yaml`, `kAppVersion`, tes info sistem, dan README
disinkronkan. Build Android + Windows dirilis lewat tag `v1.4` (commit
`6bffa9c`) dan rilis GitHub dengan kedua APK arm64 serta zip Windows.

**Versi `1.4.1+23` (disetujui pemilik 26 Des 2026):** perbaikan minor
(umpan balik kustomisasi struk, perataan khusus header, tombol **Batalkan
batch** di Gudang `C&W`) tanpa perubahan alur inti atau skema, jadi angka titik
ke-3 naik dan build number naik. `pubspec.yaml`, `kAppVersion`, tes info
sistem, dan README disinkronkan. Build Android + Windows dirilis lewat tag
`v1.4.1`; ukuran artefak dan hash dicatat di bagian tindak lanjut di bawah.

## Bagian 0: Scaffold proyek, folder, dependensi ✅
- Proyek Flutter `kasir_app`: folder `docs/ spike/ lib/core lib/domain lib/features test/`.
- Dependensi aktif: `sqlite3 ^3.9.3`, `path_provider ^2.1.7`, `material_ui ^1.1.0`.
- `sqlcipher_flutter_libs` **dihapus** (paket EOL tanpa kode).
- Pintu keluar: `flutter pub get` sukses. ✅

## Bagian 1: Spike SQLCipher ✅
Pintu keluar: laporan lengkap + keputusan metode snapshot. **Terpenuhi.**

| Langkah | Status | Bukti |
|---|---|---|
| 1a. Audit versi paket + perbaikan konfigurasi enkripsi | ✅ | `sqlcipher_flutter_libs` 0.7.0+eol dihapus; `hooks: user_defines: sqlite3: source: sqlcipher` di `pubspec.yaml` |
| 1b. `flutter analyze spike/sqlcipher_check.dart spike/android_main.dart` bersih | ✅ | No issues found! |
| 1b. `dart format --set-exit-if-changed` | ✅ | 0 changed |
| 1c-pure-dart. Jalan di Windows tanpa runner | ✅ | `dart run spike/sqlcipher_check.dart` -> exit 0, 25 pemeriksaan lolos |
| 1c-app-windows. `flutter run -d windows` | ✅ | Build Windows debug 11,4 dtk + `spike/android_main.dart` jalan; 4x log `hmac check failed` = tes negatif yang diharapkan |
| 1d-android. `flutter run -d android -t spike/android_main.dart` | ✅ | Infinix X6528B, SDK Platform 35 + NDK 28.2.13676358; build APK debug 323,7 dtk + `spike/android_main.dart` jalan; 4x log `hmac check failed` = tes negatif yang diharapkan |
| 1e. Laporan akhir + keputusan metode snapshot | ✅ | Snapshot = `VACUUM INTO ?` (lihat Keputusan terkunci) |

**Hasil terverifikasi (Windows 10, pure Dart, `dart run`):**
- Binary aktif: SQLCipher `4.21.0 community` di atas SQLite `3.54.1`
  (SHA-256 DLL hook = entri `sqlcipher.x64.windows.dll` di `asset_hashes.dart`).
- Pagar anti-fallback bekerja: `PRAGMA cipher_version` kosong -> exit 10, tanpa fallback.
- Raw hex key 32 byte diterima; `journal_mode = WAL` aktif pada DB terenkripsi.
- Header file bukan `SQLite format 3` (ciphertext + salt).
- Tanpa kunci dan dengan kunci salah -> `SQLITE_NOTADB (26)`.
- `foreign_keys = ON` menolak `INSERT` anak tanpa induk (`787`).
- `VACUUM INTO ?`: terenkripsi, menolak kunci salah, `user_version 7 -> 7`,
  `parents` & `children` sama, 2 trigger append-only ikut dan menolak `UPDATE`.
- `sqlcipher_export()`: `user_version` langsung terbaca 0 (perilaku 7 -> 0);
  setelah `PRAGMA snap.user_version = 7` sebelum `DETACH`, snapshot terbaca 7
  dan seluruh pemeriksaan lain sama dengan `VACUUM INTO`.
- `PRAGMA rekey` saat WAL aktif: kunci lama ditolak, kunci baru membuka data,
  `integrity_check = ok`.
- [INFO] Salin file `.db` mentah saat WAL aktif & belum checkpoint: 1 baris
  terbaru HILANG (12288 byte vs -wal 4152 byte). Backup wajib `VACUUM INTO`,
  bukan salin file.

**Uji ulang di Android** (gerbang 1d sudah ✅): `flutter run -d android -t
spike/android_main.dart` dijalankan pada Infinix X6528B (SDK Platform 35, NDK
28.2.13676358) dan layar menampilkan `LULUS: SQLCipher aktif, semua gate lolos.`
dengan `exitCode = 0`. Log `hmac check failed` yang muncul 4x adalah bagian dari
tes negatif (uji kunci salah) yang memang diharapkan, bukan kegagalan.
## Bagian 2: Dokumen ✅
Pintu keluar: skema SQL lolos dijalankan di SQLite + tes penerimaan tertulis.
**Terpenuhi** (audit Kimi K3.1 Pro diterapkan; 41/41 pemeriksaan PASS).

- `docs/architecture.md`: struktur folder, lapisan (master / buku besar / dokumen),
  pintu tulis tunggal (`features/` dilarang impor `core/db/` langsung), daftar
  layanan di `domain/services/`.
- `docs/rules.md`: aturan bisnis + seluruh isi "Keputusan terkunci" di bawah.
- `docs/schema_v2.sql`: **sumber utama** skema DB dan **dijalankan di tes**
  (dibuka dengan `sqlite3` + dijalankan lewat migrasi Bagian 3).
- `docs/schema_v2.md`: penjelasan selaras dengan `schema_v2.sql` (tidak boleh
  menyimpang; kalau berubah, ubah keduanya dalam satu commit).
- `docs/acceptance_tests.md`: 5 kriteria (bayar dua kali, listrik mati, dua kasir,
  restore, role).
- `spec.md` **tidak dipakai** (isi spesifikasi masuk ke `architecture.md` + `rules.md`).
- `docs/architecture.md`, `docs/rules.md`, `docs/schema_v2.md`,
  `docs/schema_v2.sql`, dan `docs/acceptance_tests.md` sudah terisi (bukan stub
  0 byte). `docs/schema_v2.sql` diverifikasi dengan `package:sqlite3` in-memory.

## Bagian 3: `lib/core/db/` ✅
Pintu keluar: `test/db/` lolos.

- `open_db`: buka DB + `PRAGMA key = "x'<64 hex dek>'"`, `foreign_keys = ON`,
  `journal_mode = WAL` (urutan ini wajib, lihat Keputusan terkunci).
- Verifikasi `PRAGMA cipher_version` non-kosong setiap buka DB; kosong = berhenti.
- Migrasi bernomor lewat `PRAGMA user_version` dengan pola buat-salin-ganti-nama
  (matikan `foreign_keys` sementara -> salin -> nyalakan -> `PRAGMA foreign_key_check`).
- `db_audit.dart`: cocokkan cache stok/`stock_value` dengan `SUM(qty_delta)` dan
  `SUM(value_delta)`.
- Indeks wajib: `transaction_items(transaction_id)`, `transaction_items(product_id)`,
  `stock_movements(product_id, warehouse_id, created_at)`, `stock_movements(ref_id)`,
  `transactions(created_at, status)`.

**Status implementasi (19 Des 2026, ✅):**
- `errors.dart`: exception tanpa membocorkan kunci; `database.dart`:
  `openDb` memvalidasi 64 hex SEBELUM membuka file, `key` -> `cipher_version`
  (anti-fallback) -> `foreign_keys = ON` -> `journal_mode = WAL` -> baca
  `sqlite_master` untuk memunculkan `SQLITE_NOTADB`; koneksi ditutup bila gagal.
  `Database.inTransaction` (`BEGIN IMMEDIATE`, rollback saat error, tolak nested).
- DDL: `tables/{master,ledger,docs}.dart` + `migrations/v001_init.dart`
  (36 statement: 12 tabel STRICT, 11 indeks, 13 trigger pada v001; v003
  menambah `idx_customers_phone`). Tes membandingkan
  statement Dart dengan `docs/schema_v2.sql` setelah normalisasi spasi/komentar.
- `migrations/migrator.dart`: `user_version` 0 -> 1, idempoten, tolak downgrade.
  `migrations/rebuild.dart`: pola buat-salin-ganti-nama + rollback saat
  `PRAGMA foreign_key_check` menemukan pelanggaran; `foreign_keys` dipulihkan ON.
- `db_audit.dart`: `auditStockCache` mengembalikan `StockCacheMismatch` (qty/nilai
  cache vs `SUM` buku besar); `isStockCacheConsistent` untuk backup.
- Tes `test/db/` (60 tes): openDb/SQLCipher, kunci salah `SQLITE_NOTADB`,
  format hex invalid, FK ON, WAL, header terenkripsi, `inTransaction`,
  41 kontrak skema (12 tabel/11 indeks/13 trigger/FK/CHECK saat v001), migrasi, rebuild,
  audit cache sinkron vs dirusak, serta sanitasi pesan error agar DEK/SQL
  `PRAGMA key` tidak bocor.
- Ringkasan audit: temuan **KRITIS** pada eksekusi `PRAGMA key` sudah di-patch
  dengan exception aman tanpa exception asli/DEK; temuan **SEDANG** pada
  `cipher_version` sudah di-patch agar hasil kosong maupun kegagalan pembacaan
  sama-sama melempar `SqlCipherUnavailableException`.
- Verifikasi akhir: `flutter analyze` = No issues found!;
  `flutter test test/db` = All tests passed! (60).

## Bagian 4: `lib/core/crypto/` ✅
Pintu keluar: `test/crypto/` lolos, ganti password tanpa enkripsi ulang.

- `kdf.dart` (PBKDF2-HMAC-SHA256, 600.000 iterasi), `hkdf.dart` (label terpisah
  untuk KEK dan Auth Key), `aead.dart` (AES-256-GCM, nonce 12 byte acak baru
  setiap enkripsi), `auth_meta.dart`, `recovery_key.dart`, `pin_service.dart`.
- Tanpa `password_hash` Bcrypt: verifikasi password = buka `wrapped_dek`
  (tag GCM gagal = password salah).
- PIN staf: hash + salt per user + `failed_attempts` & `locked_until` (backoff).
  Batas jujur: otorisasi UI + jejak audit, bukan pagar keamanan.
- **Catatan dependensi:** paket `cryptography: ^2.9.0` sudah tercantum di
  `pubspec.yaml` (tidak diubah pada sesi ini).

**Status implementasi (19 Desember 2026, kripto inti selesai; ✅):**
- `kdf.dart`: PBKDF2-HMAC-SHA256 `package:cryptography`, default 600.000
  iterasi/output 32 byte, salt CSPRNG, varian `Isolate.run` lewat fungsi
  top-level, validasi asynchronous, dan zeroing buffer password byte sementara.
- `hkdf.dart`: HKDF-SHA256 RFC 5869 dengan label terpisah untuk KEK/Auth Key,
  validasi panjang output, dan zeroing PRK/block sementara.
- `aead.dart`: AES-256-GCM, nonce acak baru 12 byte, tag 16 byte, AAD, validasi
  format, serta exception autentikasi generik tanpa detail rahasia.
- `auth_meta.dart`: wrap/unwrap DEK pada slot admin/recovery, ganti password
  dengan DEK tetap, rotasi dengan DEK baru setelah kedua kredensial valid,
  perbandingan constant-time, serta AAD yang mengikat `schema_version` dan nama
  slot tanpa mengubah format JSON. Simpan atomik memakai temp + `flush: true` +
  `rename`; target lama tidak dihapus/dipindahkan sebelum rename berhasil dan
  temp dibersihkan saat gagal.
- `recovery_key.dart`: generator CSPRNG dengan bitmask alfabet 32 karakter
  (tanpa modulo bias), normalisasi, dan checksum SHA-256 sesuai vektor.
- `pin_service.dart`: salt acak per user, PBKDF2 di background isolate,
  verifikasi constant-time, validasi 4-6 digit, dan backoff 5/10/20/40/60
  menit.
- Koreksi tes atas izin pemilik: hanya input IKM RFC 5869 di dua lokasi dari 21
  menjadi 22 byte. Expected PRK/OKM, vektor Python `hashlib`, dan checksum
  SHA-256 tidak diubah. `kdf_test.dart` hanya ditambah Stopwatch/cetak durasi.
- Verifikasi akhir Windows: `flutter analyze` = No issues found!;
  `flutter test test/crypto` = **79/79 lulus** (sekitar 1 menit 39 detik).
  PBKDF2-HMAC-SHA256 600.000 iterasi = **7.231 ms** pada run akhir
  (run sebelumnya 7.043 ms), diukur dengan Stopwatch pada pemanggilan langsung.
- Cek statis `lib/core/crypto/`: tidak ada impor UI/`core/db`, `print(`,
  `debugPrint(`, atau sisa `UnimplementedError`.
- Bagian 4 **✅** ditutup sesuai verifikasi pemilik; Bagian 5 (`lib/domain/services/`) menjadi ▶.

## Bagian 5: `lib/domain/services/` ✅
Pintu keluar: `test/domain/` lolos.

- `costing.dart` (fungsi murni, memakai `divRoundHalfUp`), lalu `post_sale`,
  `post_purchase`, `post_void`, `post_adjustment`, `post_transfer`.
- Setiap peristiwa = satu DB transaction (dokumen + mutasi + cache).
- Void = mutasi cermin; nilai dikembalikan tepat sebesar `value_applied`.

## Bagian 6: `lib/domain/backup/` ✅
Pintu keluar: `test/backup/` lolos. **Terpenuhi** (20/20 tes backup,
termasuk cross-header transplant test).

- Urutan: audit cache -> snapshot `VACUUM INTO ?` -> paket `.enc` +
  `auth_meta.json` + manifest (versi skema, versi app, hash, jumlah transaksi,
  `cipher_version`).
- Restore: file sementara -> `PRAGMA integrity_check` -> cocokkan manifest ->
  backup DB lama otomatis -> baru swap.
- `VACUUM INTO` gagal bila file tujuan sudah ada: hapus/beri nama unik dulu.

## Bagian 7: Fitur UI `lib/features/` ✅
**DITUTUP ✅ (20 Des 2026): Gelombang 1-4 selesai dan sudah ter-commit —
`setup`, `auth`, `products`, `pos`, `stock`, `reports`, `backup`, `settings`
semua berfungsi di `HomeShell`, dan audit read-only Gelombang 4 berstatus
**SIAP COMMIT** — ditambah polish pra-v0.8 (batas baca berkas cadangan 128 MiB
di `prepareRestore` dan anotasi `@internal` pada `AppSession.withDekHex()`).
Verifikasi: suite penuh pra-polish **342/342** (`--timeout 120s`); pasca-polish
`dart format` **0 changed**, `flutter analyze` bersih,
`store_backup_service_test` **8/8**, dan `backup_screen_test` **4/4**. Pintu
keluar Bagian 7 (tiap fitur: tes penerimaan terkait lolos) terpenuhi. Backlog
`### Polish pra-v0.8` (mapping `BackupException` I/O ke `formatInvalid` saat
itu masih terbuka) **ditutup ✅ pada 20 Des 2026** — lihat catatan Bagian 8.**

**Catatan penutupan 20 Des 2026:** setelah polish `createBackup` selesai,
`store_backup_service_test` menjadi **10/10**, tes integrasi Bagian 8 ditambah
**1**, dan suite penuh menjadi **346/346** dengan `--timeout 120s`.

**Syarat masuk TERPENUHI (19 Des 2026): kedua gerbang tertunda Bagian 1 sudah ✅
— `1c-app-windows` (`flutter run -d windows`, build debug 11,4 dtk) dan
`1d-android` (`flutter run -d android -t spike/android_main.dart`, Infinix
X6528B, build APK debug 323,7 dtk). Tidak ada item ⛔ tersisa di Bagian 1, jadi
UI Bagian 7 boleh dimulai.**
Urutan: setup, auth, products, pos, stock, reports, backup, settings.
`features/` tidak boleh impor `core/db/` langsung (wajib lewat `domain/services/`).

**Status Gelombang 3 (20 Des 2026, ▶ saat itu): `products`, `pos`, `stock`, dan
`reports` selesai; sisa `backup` dan `settings` belum dikerjakan.**

**Status Gelombang 4 (20 Des 2026, ▶ saat itu): `backup` dan `settings` selesai;
keenam menu `HomeShell` sudah aktif. Bagian 7 tetap ▶ menunggu verifikasi pemilik
pada saat itu; status akhirnya ✅ lihat catatan penutupan di atas.**

- Migrasi `v002_product_price.dart`: `ALTER TABLE product_units ADD COLUMN
  sell_price INTEGER NOT NULL DEFAULT 0 CHECK (sell_price >= 0)`. Alasan:
  harga jual default per satuan harus `INTEGER` dan dijaga DB; menyimpannya di
  `settings` akan jadi JSON tanpa constraint dan rawan yatim. `v001` tidak
  diubah; `docs/schema_v2.sql` + `docs/schema_v2.md` disinkronkan.
  `currentSchemaVersion` sekarang mengikuti `v002Version` (2), dan
  `test/backup/` memakai `currentSchemaVersion` (bukan angka `1` hardcoded).
- Lapisan baca `lib/domain/queries/product_queries.dart` &
  `pos_queries.dart`; facade tulis `lib/domain/services/product_service.dart`
  & `pos_service.dart` menerima `AppSession`, sehingga `lib/features/` nol
  impor `core/db/`.
- `products`: daftar/cari, tambah/ubah (nama, kategori, satuan, barcode unik,
  harga jual, aktif/nonaktif), stok awal + total modal lewat `postOpeningStock`
  (mutasi `opening`, gudang default), hapus permanen hanya bila belum dirujuk
  `stock_movements`/`transaction_items`/item transfer — selain itu ditolak
  dengan saran nonaktifkan. Barcode duplikat dipetakan ke pesan ramah.
- `pos`: scan barcode/Enter (USB scanner Windows) atau ketik nama (Android),
  keranjang multi-item dengan pilih satuan, qty integer >= 1, ubah harga baris,
  hapus baris, total/kembalian integer, tolak uang kurang, opsi "tolak jika
  stok kurang" mengikuti kontrak `postSale` (`rejectIfInsufficientStock` +
  `stockShortage`). Satu UUIDv7 per draft; draft diganti setiap keranjang
  berubah dan setelah sukses, sehingga retry payload identik aman (idempoten)
  dan `IdempotencyConflictException` dipetakan ke pesan "keranjang berubah".
  Struk ringkas menampilkan nomor invoice, item, total, dibayar, kembalian.
- Riwayat transaksi + void: alasan wajib, verifikasi PIN admin Gelombang 1
  (`showStaffPinDialog` → `StaffPinService`, `Isolate.run`/backoff/lockout),
  lalu `postVoid`; `VoidInvariantConflictException` dipetakan ke pesan "void
  transaksi yang lebih baru dulu".
- `HomeShell`: menu Kasir/POS dan Produk membuka layar baru; menu lain tetap
  placeholder.
- Verifikasi: `dart format --set-exit-if-changed` (0 changed), `flutter
  analyze` (No issues), `flutter test test/features` (42/42), `flutter test
  --timeout 120s` (288/288). Cek statis: tidak ada impor `core/db/` di
  `lib/features/`, tidak ada `assert(`/`print(`/`debugPrint(`/
  `UnimplementedError`/`double`/`REAL` di fitur baru.
- Temuan: `docs/architecture.md` menaruh SQL tulis di `core/db/`, tetapi
  `post_*` yang sudah ada memang memuat SQL tulis; facade baru mengikuti pola
  tersebut dan menaruh SQL di `domain/services/`. Perlu keputusan pemilik bila
  ingin menormalkan lokasi SQL tulis nanti.
- Tindak lanjut audit Gelombang 2 (tetap ▶): 2 patch diterapkan.
  1. Atomisitas `createProduct` + stok awal: `post_adjustment.dart` mengekstrak
     `postOpeningStockInTransaction` (inti tanpa `inTransaction`, guard
     `StateError` bila dipanggil di luar transaksi) dan `postOpeningStock` kini
     hanya mendelegasikan di dalam `inTransaction` sehingga perilaku publiknya
     sama. `product_service.dart` menulis `products` + `product_units` + audit
     `product_create` + stok awal dalam SATU transaksi; kompensasi
     `_deleteProductRow()` beserta `catch (_) {}` dihapus, jadi tidak ada lagi
     audit yatim atau produk tanpa stok awal.
  2. Tes: `products_service_test.dart` menambah uji rollback penuh (exception
     tetap dilempar; `products`/`product_units`/`stock_movements`/`audit_log`
     tidak bertambah, termasuk tidak ada `product_create` yatim);
     `migrator_test.dart` menambah upgrade nyata v001 berisi data (produk,
     satuan, transaksi, item, ledger) -> v002 yang memastikan data lama identik,
     `sell_price` unit lama `0`, dan `CHECK (sell_price >= 0)` menolak negatif.
  Verifikasi patch: `dart format --set-exit-if-changed` (0 changed), `flutter
  analyze` (No issues), `flutter test test/db/migrator_test.dart
  test/features/products_service_test.dart --timeout 120s` (13/13), `flutter
  test --timeout 120s` (288/288).

- Gelombang 3 `stock` + `reports` (20 Des 2026, saat itu Bagian 7 masih ▶):
  - Query baca baru di `lib/domain/queries/stock_queries.dart`: daftar gudang,
    total nilai modal, stok habis/minus, produk `cost_known = 0`, qty per
    (produk, gudang), riwayat `stock_movements` dengan filter produk + rentang
    UTC, dan cek transfer duplikat. `sales_queries.dart` menambah total rentang
    per hari-zona toko (omzet/modal dari `transaction_items.value_applied` +
    hitung item `cost_known = 0`), produk terlaris, dan daftar transaksi void.
    Semua lewat `selectQuery`, sehingga overflow integer menjadi
    `QueryOverflowException`.
  - Facade `lib/domain/services/stock_service.dart` membungkus `postPurchase`,
    `postAdjustment`, dan `postTransfer(complete: true)`;
    `reports_service.dart` membungkus query dengan
    `StoreOffset.parse(session.storeTimezone)`, jadi batas hari mengikuti zona
    toko (bukan UTC mentah). `lib/features/` tetap nol impor `core/db/`.
  - `stock`: tab ringkasan (qty global + per gudang, `stock_value`, modal
    terakhir, tanda habis/minus dan `cost_known = 0`), riwayat mutasi (filter
    produk + rentang tanggal toko), restok (produk, satuan, gudang tujuan
    wajib, qty + total rupiah integer), koreksi (tambah/kurang, alasan wajib,
    modal opsional hanya saat menambah), dan transfer (gudang asal != tujuan,
    qty integer). Satu UUIDv7 per draft: dipertahankan saat gagal, diganti saat
    payload berubah/setelah sukses, dan tombol simpan terkunci selama proses.
    Retry transfer dengan ID sama ditampilkan "sudah tercatat" (bukan error
    fatal); `DomainValidationException('Transfer sudah ada.')` dari
    `post_transfer.dart` dipetakan ke hasil itu.
  - `reports`: ringkasan omzet/modal/laba kotor + jumlah transaksi untuk satu
    hari atau rentang, rincian per hari toko, peringatan item tanpa modal,
    nilai persediaan + daftar habis/minus + daftar `cost_known = 0`, produk
    terlaris, dan daftar transaksi void. `QueryOverflowException` dipetakan ke
    pesan "angka terlalu besar, persempit rentang".
  - `HomeShell`: menu Stok & Gudang dan Laporan aktif; Backup & Pengaturan
    tetap placeholder.
  - PIN: `docs/rules.md` §9 hanya mewajibkan PIN admin untuk void penjualan,
    jadi koreksi stok dan transfer tidak meminta PIN (tidak menambah aturan
    baru). Void tetap dari layar Kasir dengan PIN yang sudah ada; laporan hanya
    menampilkan daftar void.
  - Gudang: belum ada CRUD gudang dan tidak ada perubahan skema. Toko baru
    hanya punya `Gudang Utama`, sehingga tab Transfer menampilkan penjelasan
    ramah tanpa form; `settings` tidak diubah.
  - Tes baru `test/features/`: `stock_service_test.dart` (9),
    `stock_screen_test.dart` (4), `reports_service_test.dart` (5),
    `reports_screen_test.dart` (2), `home_shell_test.dart` (3), termasuk batas
    hari WIB `16:59Z` vs `17:00Z`, `cost_known = 0`, overflow, retry transfer
    "sudah tercatat", dan skenario satu gudang.
  - Verifikasi: `dart format --set-exit-if-changed` pada file yang diubah
    (0 changed), `flutter analyze` (No issues), `flutter test test/features`
    (**65/65**), `flutter test --timeout 120s` (**311/311**). Cek statis:
    tidak ada impor `core/db/`, SQL, `assert(`, `print(`, `debugPrint(`,
    `UnimplementedError`, maupun tipe `double`/`REAL` di `lib/features/stock`
    dan `lib/features/reports` (satu-satunya kecocokan `double` adalah kata
    "double-submit" di komentar).
  - Temuan: (1) `postPurchase` hanya menerima `unitCost` integer, jadi total
    restok yang tidak habis dibagi qty direkam sebagai `unitCost * qty`
    (selisih < qty/2 rupiah); UI menampilkan nilai yang benar-benar tercatat.
    (2) Peringatan modal di laporan memakai `products.cost_known` saat ini,
    bukan snapshot historis, sehingga bisa hilang setelah modal produk diisi.
    (3) Daftar void difilter `transactions.created_at`, bukan `voided_at`;
    void yang dilakukan belakangan untuk transaksi di luar rentang tidak ikut
    tampil. (4) Ketegangan lokasi SQL tulis tetap seperti Temuan Gelombang 2:
    SQL tulis `post_*` berada di `domain/services/`, bukan `core/db/`.

- Gelombang 4 `backup` + `settings` (20 Des 2026, saat itu Bagian 7 masih ▶):
  - Layanan baru di `lib/domain/services/`: `store_backup_service.dart`
    (buat `.enc` lewat `BackupService`, daftar berkas folder cadangan, pratinjau
    manifest, cadangan pengaman `pre_restore_`, eksekusi restore lewat
    `RestoreService`, pemetaan error ramah) dan `store_settings_service.dart`
    (profil toko, nomor HP `628...`, catatan kaki struk, status cadangan,
    ganti kata sandi, PIN admin). `diagnostic_log_service.dart` menulis log
    NDJSON allowlist (maks 256 KiB, satu rotasi) dan ekspor JSON tersanitasi;
    `app_bootstrap.dart` menambah path folder cadangan, profil toko yang bisa
    diubah, dan `withDekHex()` agar UI tidak pernah menerima DEK.
    `staff_pin_service.dart` menambah status PIN + buka kunci.
  - `backup`: status cadangan terakhir + peringatan bila belum pernah atau
    lebih dari 7 hari, tombol buat cadangan (memakai `BackupService`, mencatat
    durasi), daftar `.enc` di folder cadangan + input path manual, pratinjau
    manifest non-rahasia, konfirmasi tegas (checkbox) sebelum mengganti data,
    pemulihan dengan kata sandi admin atau kunci pemulihan, cadangan pengaman
    otomatis sebelum restore, dan checkbox "sadar risiko" bila cadangan
    pengaman gagal. Restore menutup DB, menghapus DEK dari sesi, lalu kembali
    ke layar masuk. Paket dengan skema lebih baru ditolak dengan pesan
    "Perbarui aplikasi dulu".
  - `settings`: profil toko (nama, zona waktu), identitas struk opsional
    (nomor HP dinormalkan `08...`/`+628...` -> `628...`, catatan kaki maks 200
    karakter), ganti kata sandi admin, atur/ganti PIN admin, status kunci PIN
    dan tombol **Buka Kunci PIN** yang hanya mereset `failed_attempts = 0`
    serta `locked_until = NULL` tanpa mengubah PIN, ekspor diagnostik
    tersanitasi, dan info sistem read-only (folder data/cadangan, versi
    skema/aplikasi, `device_id` UUIDv7 stabil). Perubahan profil langsung
    tercermin di `AppSession`/`HomeShell`.
  - `HomeShell` kini menerima `AppDataPaths` + `onRestoreComplete`; keenam menu
    (Kasir, Produk, Stok, Laporan, Backup, Pengaturan) membuka layar aslinya.
    `main.dart` meneruskan path dan mengembalikan aplikasi ke layar masuk
    setelah restore.
  - Tidak ada perubahan skema: `settings` tidak punya `CHECK` pada `key`, jadi
    kunci `store_phone`, `receipt_footer`, `last_backup_at`,
    `last_backup_file`, dan `device_id` cukup ditulis lewat `upsertSetting`.
  - Tes baru/ubah `test/features/`: `diagnostic_log_service_test.dart` (6),
    `store_settings_service_test.dart` (7), `store_backup_service_test.dart`
    (7), `backup_screen_test.dart` (4), `settings_screen_test.dart` (6), dan
    `home_shell_test.dart` diperbarui (4, termasuk Backup & Pengaturan).
  - Verifikasi: `dart format --set-exit-if-changed` pada file yang diubah
    (0 changed), `flutter analyze` (No issues), `flutter test test/features`
    (**96/96**), `flutter test --timeout 120s` (**342/342**). Cek statis:
    tidak ada impor `core/db/`, SQL, `assert(`, `print(`, `debugPrint(`,
    `UnimplementedError`, maupun `double`/`REAL` di `lib/features/backup`,
    `lib/features/settings`, dan menu baru `HomeShell`.
  - Temuan: (1) Belum ada paket pemilih berkas, jadi pemulihan memakai daftar
    `.enc` di folder cadangan aplikasi + input path manual; pengguna yang
    menyimpan cadangan di luar folder aplikasi harus menempel path sendiri.
    (2) `BackupPackageCodec.open` hanya membuka slot admin, sehingga jalur
    kunci pemulihan membaca header `auth_meta` lalu membuka slot `recovery`
    lebih dulu. (3) Restore memakai `BackupService` untuk cadangan pengaman,
    jadi bila pembuatan cadangan pengaman gagal, sesi sengaja dibiarkan terbuka
    sampai pengguna menyetujui risiko. (4) Ketegangan lokasi SQL tulis tetap
    seperti Gelombang 2/3: SQL tulis `post_*` berada di `domain/services/`.

- Polish pra-v0.8 (20 Des 2026; saat itu Bagian 7 masih ▶, kini ✅):
  - `StoreBackupService.prepareRestore` menolak berkas cadangan yang lebih besar
    dari `kMaxBackupFileBytes` (**128 MiB**) lewat `file.length()` sebelum
    `readAsBytes()`, dengan pesan tersanitasi "Ukuran berkas cadangan melebihi
    batas 128 MiB. Pilih berkas lain." dan kode `formatInvalid`. Penolakan
    dicatat ke log diagnostik allowlist (`restore_fail` + `format_invalid`) bila
    `prepareRestore(paths: ...)` diisi; `BackupController.prepareRestore`
    meneruskan `paths`. Batas dapat diinjeksi (`maxBackupFileBytes`) agar tes
    tidak membuat berkas raksasa; default tetap 128 MiB dan cek memakai `>`.
  - `AppSession.withDekHex()` diberi anotasi `@internal` dari
    `package:meta/meta.dart` (dependensi transitif Flutter SDK; `pubspec.yaml`
    **tidak** diubah), tanpa mengubah perilaku `withDekHex()` maupun `lock()`.
    `invalid_internal_annotation` diabaikan karena seluruh kode proyek berada di
    `lib/` tanpa `lib/src/`; pemakaian nyata tetap hanya lewat facade domain
    (`StoreBackupService`).
  - Tes: `test/features/store_backup_service_test.dart` menambah 1 kasus (berkas
    di atas batas ditolak sebelum dibaca + log `restore_fail`/`format_invalid`
    tersanitasi tanpa path/password) -> **8/8 lulus**; fake
    `store_backup_service_test`/`backup_screen_test` disesuaikan dengan
    parameter `paths` (4/4 lulus untuk layar backup).
  - Verifikasi: `dart format --output=none --set-exit-if-changed` pada file yang
    disentuh (0 changed), `flutter analyze` (No issues), `flutter test
    test/features/store_backup_service_test.dart --timeout 120s` (8/8).

## Bagian 8: Tes integrasi dan build ✅
Pintu keluar: 5 kriteria `acceptance_tests.md` lolos di Android dan Windows,
APK + exe terbangun. **Terpenuhi.**

**Progres 20 Des 2026 (otomatis, saat itu Bagian 8 belum ditutup):**
- `test/integration/one_device_acceptance_test.dart` — 1 tes end-to-end
  Acceptance A+B: setup + recovery key, produk + stok awal atomik (cache =
  buku besar), restok idempoten, jual multi-satuan, double-submit tidak
  menggandakan baris/mutasi (AT-01), payload bentrok ditolak
  `IdempotencyConflictException`, void lewat PIN admin (PIN salah ditolak,
  backoff 1; PIN benar lolos; void ulang ditolak), batas hari WIB (16:59Z vs
  17:01Z) pada nomor invoice + laporan, hapus permanen produk berriwayat
  ditolak `ProductInUseException`, backup `.enc`, mutasi data pasca-backup,
  restore negatif (password salah & paket rusak tidak menyentuh DB/sesi),
  restore valid + cadangan pengaman pra-restore, login ulang, lalu seluruh
  state kanonik kembali ke titik backup dengan `PRAGMA cipher_version` aktif,
  `integrity_check` ok, tanpa pelanggaran FK, dan audit cache bersih (AT-04,
  AT-DB). Log diagnostik diperiksa hanya berisi allowlist dan tanpa
  password/nama toko.
- Verifikasi: `dart format --output=none --set-exit-if-changed` pada 3 file
  yang disentuh (0 changed), `flutter analyze` (No issues found!),
  `flutter test --timeout 120s` = **346/346 lulus**, `dart run
  spike/sqlcipher_check.dart` = **LULUS** (25 pemeriksaan),
  `flutter build windows` = **sukses** (76,5 dtk;
  `build\windows\x64\runner\Release\kasir_app.exe`, total folder 32,9 MB,
  `sqlcipher.dll` 4,64 MB), dan `flutter build apk --debug` = **sukses**
  (180,2 dtk; `build\app\outputs\flutter-apk\app-debug.apk`, 185,12 MB).
- **Uji manual fisik (20 Des 2026) — gerbang terakhir ✅:**
  - **Android — Infinix X6528B, `app-debug.apk` (185,12 MB):** cold start
    ~8 dtk (bias build debug; harus diukur ulang di build release), login
    PBKDF2 ~6 dtk (> 3 dtk sesuai catatan `os_keystore` yang ditunda ke branch
    terpisah), backup **997 ms**, backup pengaman pra-restore **286 ms**,
    restore **949 ms**. Ekspor diagnostik tersanitasi bersih
    (`diagnostics.json`, schema v2).
  - **Windows — `kasir_app.exe` Release (total folder 32,9 MB):** cold start
    < 6 dtk, login PBKDF2 ~4 dtk, backup **53 ms**, backup pengaman pra-restore
    **87 ms**, restore **286 ms**. Ekspor diagnostik tersanitasi bersih
    (`diagnostics_20261220014332213.json`, schema v2).
  - **Seluruh skenario manual A+B dikonfirmasi lolos oleh pemilik:** mode
    pesawat, idempotensi double-tap, void/PIN salah, restore negatif, serta cek
    header DB non-plain dan tanpa `-wal` sisa.
- Bagian 8 **ditutup ✅ (20 Des 2026)** setelah uji manual fisik di kedua
  platform di atas selesai dan dikonfirmasi pemilik. Catatan jujur: angka cold
  start Android masih dari build debug, dan durasi KDF Android ~6 dtk melewati
  target 3 dtk karena `os_keystore` masih ditunda (lihat Backlog
  pasca-Bagian 8 dan `docs/architecture.md` §10).

## ✅ 0.9.0-alpha — Pondasi Rilis (Signed & Offline-Strict)

Status 21 Des 2026: **dikerjakan** di branch `feat/release-foundation`, lalu
di-commit sebagai `f0b7cb9` (feat(release): establish signed offline
foundation) **dan ditutup ✅**. Seluruh perubahan diverifikasi di Windows 10;
uji APK signed & `VersionInfo` EXE tercatat di bawah.

- **Identitas rilis:** `namespace` & `applicationId` Android menjadi
  `com.posarus.app`; `MainActivity.kt` dipindah ke
  `android/app/src/main/kotlin/com/posarus/app/MainActivity.kt` (`package
  com.posarus.app`), direktori lama `com/example/kasir_app` dihapus. Grep
  `com.example.kasir_app` di `android/`, `lib/`, `test/` bersih.
- **Signing rilis:** `android/app/build.gradle.kts` memuat `android/key.properties`
  (di-ignore, tidak dibaca/dicetak/di-commit) ke `signingConfigs.create("release")`
  dan `buildTypes.release` memakai `signingConfigs.getByName("release")` tanpa
  fallback ke debug. `storeFile` mendukung path absolut di luar repo
  (`C:/posarus-keys/posarus-release.jks`); bila `key.properties` atau file
  keystore tidak ada saat task rilis (`assembleRelease`/`bundleRelease`)
  dijalankan, Gradle melempar `GradleException` yang jelas. Root `.gitignore`
  ditambah `*.jks` dan `*.keystore` (selain `key.properties` yang sudah ada).
- **Manifest offline-strict:** `android/app/src/release/AndroidManifest.xml`
  dibuat dengan `tools:node="remove"` untuk `android.permission.INTERNET` dan
  `android.permission.ACCESS_NETWORK_STATE`; manifest `main/` tetap bersih
  (`CAMERA` + `uses-feature required="false"`), sehingga debug/hot-reload tetap
  berjalan. `aapt dump badging` APK arm64: `name='com.posarus.app'`,
  `versionCode='6'`, `versionName='0.9.0-alpha'`, `application-label:'Posarus'`,
  `uses-permission` hanya `android.permission.CAMERA` plus izin internal
  signature `com.posarus.app.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION` dari
  AndroidX; nol `INTERNET`, nol `ACCESS_NETWORK_STATE`.
- **Versi:** `pubspec.yaml` `0.9.0-alpha+6`; `kAppVersion = '0.9.0-alpha'` di
  `app_bootstrap.dart`; ekspektasi `0.9.0-alpha` di `settings_screen_test.dart`.
- **Branding `Posarus`:** label Android `Posarus`; `windows/runner/Runner.rc`
  (`CompanyName`, `LegalCopyright`, `FileDescription`, `InternalName`,
  `ProductName` = `Posarus`; `OriginalFilename` tetap `posarus.exe`);
  `windows/runner/main.cpp` judul jendela `L"Posarus"`; `MaterialApp.title`;
  teks landing screen; pesan izin kamera (`barcode_scan_sheet.dart`,
  `continuous_scan_screen.dart`); `README.md`; `description:` di `pubspec.yaml`.
  Identifier teknis dipertahankan: `name: kasir_app`, `com.posarus.app`,
  `BINARY_NAME posarus`/`posarus.exe`, prefiks cadangan `posarus_`, format
  diagnostik `posarus.diagnostic.export`, folder data lokal `posarus`, dan
  alias keystore.
- **Ikon:** dibuat dari `C:\posarus-keys\posarus_icon_1024.png` memakai
  Python 3.14.6 + Pillow 13.0.0 (master 1772x1771, center-crop 1771x1771).
  Android: 5 `ic_launcher.png` 48/72/96/144/192 px (4.512 / 7.293 / 10.194 /
  16.071 / 21.964 byte). Windows: `app_icon.ico` multi-size 7 entri
  16/24/32/48/64/128/256 px, 61.385 byte (SHA-256
  `0B87DEDFE54F40C998CE6CC0F9AD2DF9B2E892A19FD94F6EB679307BE2D39463`).
  Seluruh hash/ukuran berubah dari ikon template Flutter.
- **Verifikasi:** `dart format --output=none --set-exit-if-changed .` =
  **Formatted 148 files (0 changed)**; `flutter analyze` = **No issues
  found!**; `flutter test --timeout 120s` = **420/420 lulus**.
- **APK release signed:** `build\app\outputs\flutter-apk\app-armeabi-v7a-release.apk`
  **25.885.488 byte (24,69 MB)**;
  `app-arm64-v8a-release.apk` **30.752.958 byte (29,33 MB)**;
  `app-x86_64-release.apk` **33.931.449 byte (32,36 MB)**.
  `apksigner verify --print-certs` arm64: ditandatangani sertifikat rilis
  (bukan `Android Debug`), DN `CN=Posarus, OU=Development, O=Posarus,
  L=SouthEast Aceh Regency, ST=Aceh, C=ID`, SHA-256
  `165825910530adddb0021b6f81a29094b69ee0a08a9da50b5c5ca6f7fe0b283d`.
  Catatan build: percobaan pertama OOM pada Gradle daemon (`-Xmx8G` gagal mmap
  karena RAM bebas mesin ~4 GB); build berhasil setelah heap sementara
  diturunkan ke `-Xmx3G`, lalu `android/gradle.properties` dikembalikan ke
  nilai semula. Karena `--split-per-abi` bawaan Flutter menambah offset
  1000×ABI (arm64 menjadi `2006`), `versionCode='6'` dipenuhi dengan flag
  terdokumentasi `--android-project-arg=force-version-code-ignoring-abi=true`.
- **Windows Release:** `flutter build windows --release` sukses **75,9 dtk**;
  `build\windows\x64\runner\Release\posarus.exe` **118.784 byte**; folder
  `Release` **15 file, 34.855.732 byte (33,24 MB)**. `VersionInfo`:
  `ProductName`/`FileDescription`/`CompanyName`/`InternalName` = `Posarus`,
  `OriginalFilename` = `posarus.exe`, `FileVersion`/`ProductVersion` =
  `0.9.0-alpha+6`, `LegalCopyright` = `Copyright (C) 2026 Posarus. All rights
  reserved.`.
- **Temuan performa rilis (prioritas sesi berikutnya):** ekspor diagnostik
  perangkat Android `diagnostics_20261221062656305.json` (build rilis
  `0.9.0-alpha`) mencatat `kdf_pin_timing` **12669 ms (~12,7 dtk)** dan
  `kdf_pwd_timing` **12839 ms (~12,8 dtk)**. Angka ini ~2,5× lebih lambat dari
  catatan debug (~6 dtk) dan jauh dari teks UI "sekitar 5 detik", sehingga
  masuk daftar temuan performa prioritas: konsistensi login/PIN di perangkat
  nyata, penyesuaian teks tunggu, dan rencana slot `os_keystore`. Iterasi
  PBKDF2 **tidak** diturunkan secara sepihak; keputusan menunggu pengukuran
  lanjutan.
- **Batas sesi:** tidak ada `git add`/`git commit`/`git push`;
  `android/key.properties` maupun file `.jks`/`.keystore` tidak muncul di
  `git status`. Bagian ini ditutup setelah commit `f0b7cb9` dan verifikasi
  pemilik.

## ✅ 0.9.1-alpha+8 — Pemilih Berkas `.enc` + Restore Android SAF (`content://`)

Status 22 Des 2026: **selesai dan sudah di-commit** di branch
`feat/backup-file-picker` (`dd91582`, koreksi nomor rilis `518bc4c`). Entri
lama `0.9.1-alpha+7` (pemilih berkas) dan
`0.9.2-alpha+8` (perbaikan restore Android SAF) **dikonsolidasikan menjadi satu
rilis `0.9.1-alpha+8`**: nomor build `+8` dipertahankan, nomor rilis kembali ke
`0.9.1` karena keduanya belum pernah dikirim ke pilot dan perbaikan SAF baru
digabung setelah lulus uji perangkat. Fokus: pengguna bisa memilih satu berkas
cadangan `.enc` lewat dialog resmi (bukan hanya menempel path manual), dan
berkas `.enc` asli yang lolos di Windows tidak lagi ditolak di Android.

- **Plugin:** `file_selector: ^1.1.0` (resolusi `file_selector 1.1.0`,
  `file_selector_android 0.5.2+13`, `file_selector_windows 0.9.3+6`).
  Kompatibel dengan Flutter `3.50.3` / Dart `3.14.3`; tidak ada dependensi lain
  yang dinaikkan. Plugin Android tidak menambah izin apa pun (manifest
  `file_selector_android` kosong) sehingga APK rilis tetap tanpa
  `INTERNET`/`ACCESS_NETWORK_STATE` dan tanpa izin penyimpanan lama.
- **Abstraksi:** `lib/features/backup/backup_file_picker.dart` berisi
  `BackupFilePicker` (antarmuka), `PlatformBackupFilePicker` (implementasi
  `file_selector`), dan `stageBackupStream` (salinan stream). Widget test
  memakai `FakeBackupFilePicker` sehingga tidak pernah memanggil channel
  platform asli.
- **Filter per platform:** Windows memakai `extensions: ['enc']`; Android
  memakai `mimeTypes: ['*/*']` karena banyak pengelola berkas Android
  mematikan (abu-abu) berkas bermime tak dikenal seperti `.enc`. Validasi
  ekstensi + header tetap dilakukan jalur restore yang sudah ada, dengan pesan
  Indonesia sederhana.
- **Alur berkas:** berkas pilihan dibaca lewat `openRead()` lalu disalin ke
  `posarus_restore/stage_<micros>/picked_backup.enc` di folder temp aplikasi
  sambil menghitung byte (tanpa memuat seluruh berkas ke RAM dan tanpa
  bergantung pada path mentah). Bila total melebihi **128 MiB**
  (`kMaxBackupFileBytes`), stream dihentikan dan folder staging dihapus. Folder
  staging selalu dihapus di blok `finally`/`delete()` (sukses, gagal, maupun
  batal); tidak ada salinan `.enc` tertinggal dan tidak ada path/isi berkas yang
  dilog. Dua pilihan berurutan tidak saling menimpa karena tiap pilihan punya
  folder staging sendiri.
- **Akar masalah Android SAF (dibuktikan, bukan dugaan):**
  1. `lib/features/backup/backup_file_picker.dart:143-146` (versi
     `0.9.1-alpha+7`) menolak pilihan berdasarkan `_fileNameOf(selected)` lalu
     `fileName.toLowerCase().endsWith('.enc')`. `_fileNameOf` memakai
     `file.name`/`file.path`, dan di Android `file_selector_android` membangun
     `XFile.fromData(..., path: uri)`:
     `cross_file-0.3.5+5/lib/src/types/io.dart:103` mendefinisikan
     `XFile.name => _file.path.split(Platform.pathSeparator).last`, sementara
     `file_selector_android-0.5.2+13/lib/src/file_selector_android.dart:59-67`
     mengirim path berupa URI SAF dan parameter `name` diabaikan (komentar
     plugin sendiri menyebut "name parameter is not used by XFile"). Jadi nama
     yang diperiksa adalah `msf%3A1234` / `document%3A56`, **bukan** nama asli
     `.enc` → penolakan prematur. Di Windows path berupa `/…/posarus_….enc`
     sehingga lolos.
  2. `StoreBackupService.prepareRestore`
     (`lib/domain/services/store_backup_service.dart:717-852`) tidak memeriksa
     ekstensi sama sekali — hanya header `.enc`, `integrity_check`/manifest, dan
     batas 128 MiB. Artinya penyebab tunggal ada di pemeriksaan nama langkah 1.
- **Perbaikan `lib/features/backup/backup_file_picker.dart`:**
  - `isLoosePickedSelection(platform, path)` (tabel kebenaran: Android → true;
    path URI ber-skema seperti `content://`/`file://` → true; path lokal
    Windows → false) sehingga pilihan SAF tidak ditolak karena nama; keputusan
    valid akhir tetap di `prepareRestore()` (header terenkripsi, manifest, AEAD,
    128 MiB — semuanya tidak diubah).
  - `backupPickedName(XFile)` men-decode persen (`%3A`, `%2E`, `%2F`) lalu
    mengambil segmen terakhir; `backupPickedDisplayName` memakai hasil itu hanya
    bila berakhiran `.enc` (peka huruf) dan selain itu jatuh ke
    `kStagedBackupFileName = 'picked_backup.enc'`; nama URI mentah tidak pernah
    tampil.
  - Stream tetap dihentikan seketika saat total byte melewati 128 MiB dan
    `openRead()` tetap dipakai sehingga `XFile.fromData` Android (byte dari SAF)
    terbaca tanpa `File(content://)`. Nama/path dari SAF tidak pernah dilog.
- **UI:** tombol ikon folder yang sebelumnya mati di `backup_screen.dart`
  sekarang menjadi tombol "Pilih berkas `.enc`" yang menjalankan alur restore;
  daftar cadangan otomatis dan input path manual tetap ada. Di
  `restore_from_backup_screen.dart` ditambah tombol "Pilih berkas `.enc`" yang
  mengisi path dengan berkas sementara, tanpa menghapus daftar default dan input
  manual. Membatalkan dialog = tanpa error dan tanpa perubahan state.
- **Input path manual:** tetap tanpa penolakan ekstensi prematur (sama seperti
  `0.9.1`); validasi format dilakukan header `.enc` di `prepareRestore()`
  dengan pesan Indonesia sederhana ("Berkas ini bukan paket cadangan posarus.").
  Filter dialog tetap `extensions: ['enc']` di Windows dan `mimeTypes: ['*/*']`
  di Android.
- **Versi:** `pubspec.yaml` `0.9.1-alpha+8` (build number `+8` dipertahankan);
  `kAppVersion = '0.9.1-alpha'`; ekspektasi `settings_screen_test.dart`
  diperbarui ke `'0.9.1-alpha'`. Grep `'0.9.2-alpha'`/`'0.9.2'` di `lib/`,
  `test/`, `android/`, dan `windows/` bersih. Tidak ada dependensi yang
  ditambah/diubah.
- **Tes baru:** `test/features/backup_file_picker_test.dart` (salinan stream,
  penolakan > 128 MiB + pembersihan staging, filter per platform, ekstensi
  salah, batal; grup "Android SAF (content://)": URI `…/document/msf%3A1234`
  tanpa `.enc` → salinan `picked_backup.enc`, nama berakhiran aneh
  (`backup.enc.bin`) tidak ditolak prematur, `%2Eenc` ter-decode, `.ENC` huruf
  besar, dua pilihan tidak saling menimpa, isi bukan cadangan → staging bersih,
  batas ukuran tetap berlaku, path lokal Windows `.ENC`, dan tabel
  `isLoosePickedSelection`),
  `test/features/restore_from_backup_screen_test.dart` (pilih berkas masuk alur
  restore, batal tanpa error, berkas kebesaran ditolak ramah, berkas tanpa
  akhiran `.enc` diteruskan ke `prepareRestore` + temp terhapus), dan tambahan
  `backup_screen_test.dart` (pilih berkas → alur restore + temp terhapus, batal
  tanpa error, kasus tanpa akhiran `.enc`, tata letak `1280×720` tanpa
  overflow).
- **Verifikasi:** `dart format --output=none --set-exit-if-changed .` =
  **Formatted 151 files (0 changed)** (exit 0); `flutter analyze` =
  **No issues found!** (4,8 dtk); `flutter test --timeout 120s` =
  **444/444 lulus**.
- **APK release signed:** `app-armeabi-v7a-release.apk`
  **25.955.189 byte (24,75 MB)**; `app-arm64-v8a-release.apk`
  **30.757.123 byte (29,33 MB)**; `app-x86_64-release.apk`
  **34.001.150 byte (32,43 MB)** (Gradle `assembleRelease` **128,4 dtk**, heap
  `-Xmx8G` berhasil tanpa OOM sehingga `android/gradle.properties` tidak
  diubah). Ukuran identik dengan build `+7` karena panjang `versionName` sama
  dan snapshot AOT selaras halaman. `aapt dump badging` (build-tools 36.0.0)
  arm64: `name='com.posarus.app'`, `versionCode='8'`,
  `versionName='0.9.1-alpha'`, `application-label:'Posarus'`,
  `uses-permission` hanya `android.permission.CAMERA` +
  `com.posarus.app.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION` (nol
  `INTERNET`/`ACCESS_NETWORK_STATE`/izin penyimpanan lama).
  `apksigner verify --print-certs`: sertifikat rilis DN `CN=Posarus,
  OU=Development, O=Posarus, L=SouthEast Aceh Regency, ST=Aceh, C=ID`,
  SHA-256 `165825910530adddb0021b6f81a29094b69ee0a08a9da50b5c5ca6f7fe0b283d`.
- **Windows Release:** `flutter build windows --release` sukses **54,2 dtk**
  (tanpa `LNK1104`; dicek lebih dulu bahwa tidak ada proses `posarus.exe`
  berjalan). `posarus.exe` **119.808 byte**; folder `Release` **16 file,
  35.034.447 byte (33,41 MB)**, termasuk `file_selector_windows_plugin.dll`
  (111.616 byte). `VersionInfo`: `FileVersion`/`ProductVersion` =
  `0.9.1-alpha+8`, `ProductName`/`FileDescription`/`CompanyName`/`InternalName`
  = `Posarus`, `OriginalFilename` = `posarus.exe`, `LegalCopyright` =
  `Copyright (C) 2026 Posarus. All rights reserved.`.
- **Batas sesi:** tidak ada `git add`/`git commit`/`git push`;
  `android/key.properties` maupun `.jks`/`.keystore` tidak dibaca, tidak
  disentuh, dan tidak muncul di `git status`.

## ✅ Ekspor `.enc` ke luar direktori aplikasi (branch `feat/backup-export-enc`, 22 Des 2026)

Status 22 Des 2026: **selesai dan sudah di-commit** di branch
`feat/backup-export-enc` (`b910fec`, "export .enc via Android SAF and Windows
save dialog"), berbasis `main` `333cb7f` dengan versi `0.9.1-alpha+8`. Fokus:
pengguna bisa menyimpan salinan berkas cadangan `.enc` ke folder pilihan
(mis. `Download`) tanpa membuka isinya, tanpa izin penyimpanan legacy, dan
tanpa memuat paket 128 MiB ke RAM.

- **Abstraksi & implementasi:** `lib/features/backup/backup_export_saver.dart`
  berisi `BackupExportSaver` (antarmuka), `PlatformBackupExportSaver`,
  `BackupExportException`/`BackupExportResult`, dan fungsi salin/validasi.
  Plugin dialog hanya diimpor di `lib/features/backup/`; `lib/domain/` tetap
  bebas impor plugin UI. Widget/unit test memakai saver palsu sehingga tidak
  memanggil channel platform asli.
- **Validasi sumber sebelum dialog:** berkas ada, ukuran <=
  `kMaxBackupFileBytes` (128 MiB), lalu header paket dibaca lewat
  `StoreBackupService.readBackupHeaderAuthMeta` (sumber aturan header yang
  sama dengan alur pemulihan: magic `PSRBAK01`, versi format, header <=
  `kBackupMaxHeaderBytes` 1 MiB, `auth_meta`). Hanya awalan berkas (magic +
  versi + panjang header + header JSON + nonce body) yang dibaca, bukan
  seluruh isi.
- **Android SAF:** `flutter_file_dialog: ^3.3.8` dipanggil
  `FlutterFileDialog.saveFile(SaveFileDialogParams(sourceFilePath, fileName))`
  sehingga dialog `ACTION_CREATE_DOCUMENT` menyalin langsung dari berkas
  sumber ke URI pilihan pengguna lewat stream native (input stream ->
  `contentResolver`), bukan dari RAM. Manifest plugin kosong: **0 izin baru**
  (tetap `CAMERA`, `USE_BIOMETRIC`, dan izin signature
  `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION` di APK). Plugin hanya untuk
  Android/iOS; Windows memakai jalur lain.
- **Windows:** `file_selector` `getSaveLocation` dengan filter ekstensi
  `['enc']`, lalu `copyBackupStream` menyalin lewat
  `source.openRead()` -> `RandomAccessFile.writeFrom` dengan pagar ukuran yang
  sama (berkas sumber yang tumbuh melewati batas tetap ditolak). Tujuan yang
  menunjuk berkas sumber yang sama ditolak lewat `isSameBackupFile`
  (resolusi symlink; perbandingan tidak peka huruf di Windows) dengan pesan
  "Berkas tujuan sama dengan berkas cadangan di aplikasi." agar cadangan
  tidak tertimpa. Berkas tujuan parsial dihapus bila penulisan gagal.
- **UI:** `lib/features/backup/backup_screen.dart` menambah tombol
  **Ekspor (.enc)** (`backup-export-<nama berkas>`) pada setiap berkas
  cadangan di folder aplikasi, plus teks penjelas bahwa salinan disimpan ke
  folder pilihan tanpa membuka isinya. Tombol nonaktif selama operasi sibuk;
  nama berkas hasil dialog Android di-decode dan diambil sebagai segmen
  terakhir, dengan fallback `posarus_cadangan.enc` bila nama URI tidak layak.
- **Verifikasi:** `dart format` **164 file (0 changed)**; `flutter analyze`
  **No issues found!**; `flutter test` **550/550 lulus**; APK release signed
  `arm64-v8a` **30.922.300 byte** (**+309 byte** dari `30.921.991`);
  `flutter build windows` (`posarus.exe`) **hijau**; `aapt dump badging`
  menunjukkan izin manifest tepat 3 (`CAMERA`, `USE_BIOMETRIC`,
  `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`); uji fisik di Infinix X6528B
  dan Windows aman tanpa error maupun temuan backlog baru.
- **Pengingat evaluasi versi:** sejak `0.9.1-alpha+8` sudah ada perubahan
  besar: **Buka Cepat** (vault harian Android) di `main` `333cb7f` dan
  **Ekspor `.enc`** di branch ini. Menurut `docs/rules.md` §19 keduanya
  tergolong perubahan besar, sehingga perlu keputusan pemilik untuk naik ke
  **`0.10.0-alpha+9`** (titik ke-2 naik, titik ke-3 reset, build number +1).
  Saat branch dikerjakan versi masih `0.9.1-alpha+8`; keputusan pemilik lalu
  menaikkannya ke `0.10.0-alpha+9` sebelum merge ke `main` (`pubspec.yaml` +
  `kAppVersion '0.10.0-alpha'`, commit `c3e128f`, 22 Des 2026) sesuai
  `docs/rules.md` §19. Audit lokasi literal versi lama ada di `### Temuan`.

## ✅ 0.10.0-alpha+9 — Buka Cepat + Ekspor `.enc` (22 Des 2026)

Status 22 Des 2026: **selesai, sudah di-commit, dan menjadi versi aktif di
`main`**. Rilis ini menggabungkan dua perubahan besar yang sudah diverifikasi
sebelum merge; menurut `docs/rules.md` §19 titik ke-2 naik, titik ke-3 reset,
dan build number naik satu (`0.9.1-alpha+8` -> `0.10.0-alpha+9`).

- **Buka Cepat (vault harian Android):** `DeviceKeyVault` terpisah dari
  `auth_meta.json`, opt-in dengan konfirmasi kata sandi admin, dan login
  harian tanpa PBKDF2 600k. Masuk `main` lewat merge `333cb7f` (PR #2).
  Rancangan dan batas keamanannya ada di `docs/architecture.md` §6.5,
  `docs/adr/0003-auth-dek-and-backup-format.md`, dan `docs/threat_model.md`
  (revisi `23048e1`).
- **Ekspor `.enc`:** tombol **Ekspor (.enc)** memakai SAF Android
  (`ACTION_CREATE_DOCUMENT`) dan dialog simpan Windows; detail di bagian
  **Ekspor `.enc` ke luar direktori aplikasi** (`b910fec`).
- **Versi:** `pubspec.yaml` `0.10.0-alpha+9`, `kAppVersion '0.10.0-alpha'`,
  tes versi dan README disinkronkan lewat `c3e128f`.
- **Verifikasi rilis:** `dart format` 164 file (0 changed), `flutter analyze`
  bersih, `flutter test` **550/550**, APK release signed `arm64-v8a`
  **30.922.300 byte** (+309 byte dari `30.921.991`), build Windows
  `posarus.exe` hijau, dan manifest tepat 3 izin (`CAMERA`,
  `USE_BIOMETRIC`, `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`).
- **Sisa terbuka yang tidak menahan rilis:** cold start release belum diukur
  (`⬜` di bagian `Polish pasca-Bagian 8`; ✅ ditutup 22 Des 2026), teks tunggu
  login masih memakai
  angka lama (~5 dtk) padahal pengukuran rilis ~12,7 dtk, prompt biometrik
  3x masih perlu diukur di perangkat, dan bug Buka Cepat 1st-run/2nd-run
  ditunda ke fase RBAC.
- **Batas sesi:** hanya `docs/PROGRESS.md`, `README.md`, `pubspec.yaml`,
  `kAppVersion`, dan tes versi yang berubah; tidak ada perubahan skema.

## ✅ 0.11.0-alpha+10 — Skema v003 + Struk WhatsApp (22 Des 2026)

Status 22 Des 2026: **selesai di branch `feat/wa-receipt`, belum di-commit**
(HEAD `8302f9c`). Uji fisik Infinix untuk `wa.me` **✅ lulus 22 Des 2026** dan
cold start APK rilis **✅ diukur 22 Des 2026** (lihat
`### Polish pasca-Bagian 8`). Perubahan skema + dependensi baru tergolong
perubahan besar menurut `docs/rules.md` §19, sehingga titik ke-2 naik dan build
number +1 (`0.10.0-alpha+9` -> `0.11.0-alpha+10`).

- **Skema v003 (nomor HP pelanggan):** `8302f9c`. `normalizePhoneNumber`
  (`lib/core/utils/phone_norm.dart`) membakukan `0812...`/`812...`/`+62...`
  menjadi `628...`; `customers` dibangun ulang dengan `CHECK` format (10-15
  digit, hanya angka) + indeks unik parsial `idx_customers_phone`; migrasi
  menormalkan data lama (tidak valid/duplikat -> `NULL`, `rowid` terkecil
  dipertahankan). `docs/schema_v2.sql` + `docs/schema_v2.md` sinkron.
- **Struk WhatsApp:** `url_launcher: ^6.3.3` (tanpa izin baru, tanpa
  `<queries>`, tanpa `canLaunchUrl`) membuka
  `https://wa.me/<628...>?text=...` dari dialog struk
  (`lib/features/pos/wa_receipt.dart`, `receipt_dialog.dart`). Nomor diisi
  manual per transaksi, **tidak disimpan** ke DB.
- **Fallback Salin struk:** tombol `Clipboard` tanpa dependensi, dipakai bila
  WhatsApp tidak terpasang, tautan gagal dibuka, atau struk melebihi
  `kMaxWhatsAppUrlLength` (1.900 karakter) agar kasir tidak menunggu tautan
  yang pasti ditolak.
- **Privasi struk:** hanya nama toko, invoice, item, total, dibayar, dan
  kembalian. Peringatan `stockShortage`, `value_applied`/`cost_known`, serta ID
  staf tidak ikut terkirim (diuji).
- **Tes restore `.enc` v2 -> v3:** `test/backup/restore_service_test.dart`
  memulihkan paket ber-`user_version` 2, membuka sesi (`openDb` + `migrate`),
  lalu memastikan `user_version` 3, `phone` ternormalisasi, FK bersih, dan
  nomor duplikat ditolak indeks unik.
- **Versi:** `pubspec.yaml` `0.11.0-alpha+10`, `kAppVersion '0.11.0-alpha'`,
  tes Pengaturan disesuaikan. `README.md` **tidak diubah** pada sesi ini
  (dikelola manual pemilik di GitHub).
- **Verifikasi rilis:** `dart format` 168 file (0 changed), `flutter analyze`
  bersih, `flutter test` **563/563**, APK release signed `arm64-v8a`
  **30.923.301 byte** (+1.001 dari `30.922.300`), `aapt` tetap 3 izin
  (`CAMERA`, `USE_BIOMETRIC`, `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`),
  build Windows `posarus.exe` + `url_launcher_windows_plugin.dll`
  (98.304 byte) hijau offline tanpa NuGet.
- **`versionCode` APK arm64 = `2010` (bukan `10`):** terkonfirmasi silang di
  `aapt dump badging` dan `adb shell dumpsys package com.posarus.app`
  (`versionCode=2010 minSdk=24 targetSdk=36`, `versionName=0.11.0-alpha`).
  Angka itu adalah offset ABI bawaan `--split-per-abi` (arm64 `2000` + build
  number `10`).
- **Pengingat perintah build:** ke depan cukup
  `flutter build apk --release --split-per-abi` **tanpa**
  `--android-project-arg=force-version-code-ignoring-abi=true`, agar update
  `0.11.x+11` (`versionCode` `2011`) diterima sebagai upgrade oleh
  `adb install -r`. Memakai flag itu akan memaksa `versionCode='11'` dan
  ditolak sebagai downgrade di atas `2010` yang terpasang.
- **Uji fisik Android (Infinix Hot 40i `X6528B`, SDK 33, 22 Des 2026):**
  tombol **Kirim via WhatsApp** membuka `wa.me` dan struk terkirim, fallback
  **Salin struk** tersedia bila WhatsApp tidak terpasang; tidak ada izin
  aplikasi baru dan tidak ada temuan backlog baru — **lulus dan aman**.
- **Sisa terbuka:** UI pelanggan (form + daftar) belum ada. Uji fisik `wa.me`
  dan cold start APK rilis sudah ✅ 22 Des 2026 (cold start: lihat
  `### Polish pasca-Bagian 8`).

## ✅ 0.12.0-alpha+11 — RBAC 4 peran, 4 beranda, Kelola Staf (Slice 1–4 repo ✅, uji lapangan lewat 1.1.0) (22 Des 2026)

Status 22 Des 2026: **Slice 1 (fondasi domain + skema v004)**, **Slice 2
(pemilih operator, Ganti Staf vs Kunci Toko, perbaikan Buka Cepat)**, dan
**Slice 3 (beranda tunggal 4 peran)** selesai di sisi repo; **Slice 4 (layar
Kelola Staf, pemisahan Pengaturan/Cadangan/Produk, naik versi)** juga selesai
di sisi repo. Semua perubahan ada di branch `feat/rbac-role-home` dan menunggu
verifikasi pemilik. Perbaikan Buka Cepat **belum boleh dinyatakan tuntas**
sampai diuji di perangkat Infinix Hot 40i `X6528B`.
Versi rilis ini `0.12.0-alpha+11` (`versionName='0.12.0-alpha'`,
`versionCode` arm64 `2011`). Rincian keputusan di
`docs/adr/0005-rbac-4-beranda.md` (`0004` sudah dipakai ADR idempotency).

**Ditutup 25 Des 2026:** gerbang "uji lapangan menyeluruh sebelum v1.0"
terpenuhi oleh rilis `1.1.0+18` (uji fisik pemilik lulus tanpa temuan); kode
sudah masuk `main` lewat merge 24 Des 2026.

- **Skema v004:** token peran `owner`/`admin`/`warehouse`/`cashier` dengan
  `CHECK` baru; data lama `admin -> owner`, `cashier` tetap; nama staf
  `'Admin'` diganti `'Pemilik'` hanya bila belum ada `'Pemilik'` (guard
  `UNIQUE(name)`); toko baru menanam `'Pemilik'`/`owner`.
  `docs/schema_v2.sql` + `docs/schema_v2.md` sinkron; migrator berakhir di
  v004.
- **Matriks kapabilitas:** `lib/domain/services/staff_roles.dart`
  (`StaffRole`, `Capability`, deny by default) +
  `lib/domain/services/session_guard.dart`
  (`requireCapability`/`requireStaffCapability` ->
  `DomainAuthorizationException`). Guard dipanggil di `PosService`,
  `ProductService`, `StockService`, `ReportsService`,
  `StoreSettingsService`, `StoreBackupService`, dan `StaffDirectoryService`.
- **Sesi & operator:** `AppSession` menambah `activeStaffId`/
  `activeStaffName`/`activeStaffRole`, `activateStaff()`,
  `clearActiveStaff()`, dan `effectiveStaffId`. Sesi dengan tepat satu staf
  aktif otomatis memilihnya; dua atau lebih tetap `null` sampai dipilih.
  `_readAdminStaffId` memprioritaskan `owner` sebelum `admin` secara
  deterministik. `lock()` ikut membersihkan staf aktif.
- **Aktor penulisan:** checkout/produk/stok memakai
  `activeStaffId ?? adminStaffId`. Void yang diajukan Kasir diotorisasi PIN
  owner/admin pemegang sesi (`adminStaffId`), sehingga `approved_by` tetap
  staf pemegang sesi, bukan kasir.
- **Kelola staf:** `StaffDirectoryService` (`listStaff`, `createStaff`,
  `renameStaff`, `changeRole`, `setActive`, `resetPin`, `unlockPin`) khusus
  Pemilik (`manageStaff`/`resetStaffPin`), menjaga minimal satu Pemilik aktif,
  mencegah staf menonaktifkan diri saat bertugas, dan memetakan nama duplikat
  ke pesan ramah. Daftar nama tetap boleh dibaca untuk pemilih "Ganti Staf".
- **Batas peran lain:** Admin tanpa pulihkan/retensi/ganti kata sandi toko/
  hapus produk permanen/kelola staf/reset PIN staf lain; Gudang tanpa POS/
  void/laporan penjualan/cadangan/pengaturan/staf/Buka Cepat; Kasir tanpa
  menyetujui void/kelola produk/stok/laporan/cadangan/pengaturan/staf/Buka
  Cepat. Restore dengan sesi (`prepareRestore(session:)`/`executeRestore`)
  khusus Pemilik; jalur restore sebelum sesi tetap memakai kata sandi/kunci
  pemulihan paket.
- **Buka Cepat:** penawaran otomatis dan toggle Pengaturan diperiksa dengan
  `quickUnlock` (Pemilik/Admin).
- **Slice 2 — pemilih operator:** `OperatorGateScreen`
  (`lib/features/auth/operator_gate_screen.dart`) tampil setelah DEK terbuka
  bila sesi belum punya operator (≥2 staf aktif). Staf dipilih dari daftar,
  PIN diverifikasi lewat `StaffPinService.verifyPin` (pesan salah/backoff
  ramah), lalu `AppSession.activateStaff`. Staf tanpa PIN mendapat panduan
  untuk meminta Pemilik mengatur PIN di Kelola Staf, dengan tombol **Pilih
  Staf Lain** dan **Kunci Toko**. Satu staf aktif tetap langsung dipilih dan
  melewati layar ini (sama dengan aturan pembukaan sesi).
- **Slice 2 — Ganti Staf vs Kunci Toko:** `RoleHomeShell` memisahkan **Ganti
  Staf** (`clearActiveStaff()`: DB tetap terbuka, DEK tidak dinolkan, pemilih
  operator tampil, transaksi berikutnya mencatat `staff_id` baru) dari
  **Kunci Toko** (`session.lock()`: DB ditutup, DEK dinolkan, kembali ke layar
  masuk). Ikon bilah atas dan tombol di badan beranda memakai aksi yang sama.
- **Slice 2 — Buka Cepat 1st-run/2nd-run:** `AuthScreen` menerima
  `autoPrompt`; gerbang mengirim `false` setelah **Kunci Toko** manual
  (termasuk penutupan dari Tawaran #1/#2) sehingga prompt biometrik otomatis
  tidak muncul ulang, sementara tombol sidik jari tetap manual. Prompt
  otomatis hanya untuk start aplikasi sebenarnya (dan sekali lagi setelah
  kembali dari latar belakang pada start normal). Login kata sandi tidak lagi
  menulis ulang DEK ke vault bila entri ada dan fingerprint binding
  (`posarus.device_vault.binding.v1`) cocok.
- **Slice 2 — audit `kDeviceVaultClearAndroidOptions`:** penyebab ditemukan
  di `flutter_secure_storage 11.2.0` — `initialize()` early-return saat
  preferensi sudah ada dan `getOrCreateStorage()` meng-cache satu instance per
  `namespace|keyPrefix`, sehingga konfigurasi pertama (termasuk `clear()` yang
  dulu `enforceBiometrics: false`) menempel untuk operasi `store()`/`read()`
  berikutnya. Perbaikan: `clear()` memakai opsi biometrik penuh yang sama
  dengan `store()`/`read()`, plus penanda kehadiran/binding di namespace
  metadata. Format entri vault dan `auth_meta.json` tidak berubah. **Bukti
  teknis + perbaikan menunggu uji fisik Infinix Hot 40i; belum diklaim ✅.**
- **Slice 3 — satu shell untuk 4 beranda:** `HomeShell` diubah menjadi
  `RoleHomeShell` (`lib/features/auth/home_shell.dart`) yang membaca
  `session.activeStaffRole`. Konfigurasi menu + kartu ringkasan per peran ada
  di `lib/features/dashboard/role_home_config.dart`, pemuat angkanya di
  `lib/features/dashboard/role_home_data.dart`. Tidak ada jalur izin baru:
  menu tetap disaring `role.can(...)` dan layanan domain tetap memanggil
  `requireCapability`.
  - **Pemilik:** omzet hari ini, laba kotor, nilai persediaan, stok kritis,
    void terakhir, cadangan terakhir; menu Kasir, Produk, Stok, Laporan,
    Cadangan, Pengaturan.
  - **Admin:** stok kritis, produk bermodal belum diketahui, void terakhir,
    cadangan terakhir; menu sama dengan Pemilik tanpa kartu omzet/laba.
  - **Gudang:** stok kritis, nilai persediaan, jumlah gudang; menu hanya
    Produk dan Stok (tanpa Kasir, laporan penjualan, Cadangan, Pengaturan).
  - **Kasir:** tombol utama **Mulai Jualan** ke POS plus pintasan Riwayat
    Transaksi dan Ajukan Void; tanpa Produk/Stok/Laporan/Cadangan/Pengaturan.
  - **Tanpa operator:** tidak ada menu atau ringkasan, hanya kartu pemilih
    staf (deny by default).
- **Slice 3 — pembatas navigasi di UI:** setiap pembuka menu memeriksa
  kapabilitas lebih dulu dan menolak dengan pesan Indonesia ramah
  ("Menu ini tidak tersedia untuk peran …"), lalu memuat ulang ringkasan saat
  kembali. Bilah atas menampilkan nama operator + badge label peran dan zona
  waktu toko. **Ganti Staf** dan **Kunci Toko** (dari Slice 2), ganti kata
  sandi (khusus Pemilik), penawaran Buka Cepat (`quickUnlock`), serta
  pemeriksaan cadangan otomatis (`createBackup`) tetap berjalan seperti
  sebelumnya.
- **Slice 3 — tes:** `test/features/home_shell_test.dart` diperluas menjadi
  tes per peran (kartu KPI, menu tampil/sembunyi, penolakan lintas peran,
  fallback tanpa operator, penawaran Buka Cepat), dan
  `test/features/gate_session_flow_test.dart` menambah bukti bahwa checkout
  setelah **Ganti Staf** ke kasir kedua mencatat `staff_id` kasir kedua.
- **Slice 4 — layar Kelola Staf:** `lib/features/staff/staff_directory_screen.dart`
  (alias `staff_screen.dart`) menampilkan staf aktif/nonaktif beserta label
  peran dan status PIN (sudah diatur/belum/terkunci, tanpa hash/salt/PIN),
  tombol **Tambah Staf**, **Ubah** (nama + peran), **Reset PIN**, **Buka
  Kunci**, dan **Aktifkan/Nonaktifkan**. Tambah staf memakai `PinDotField`
  4-6 angka; pesan duplikat nama, Pemilik aktif terakhir, dan staf yang
  menonaktifkan diri saat bertugas tampil ramah dari
  `StaffDirectoryService`. Layar menolak peran non-Pemilik walau dibuka
  langsung, dan pintu masuknya ada di Pengaturan (`settings-manage-staff`,
  hanya `manageStaff`).
- **Slice 4 — pemisahan Pengaturan:** `settings_screen.dart` menyembunyikan
  **Ganti Kata Sandi Admin** dan **Kelola Staf** untuk Admin, menampilkan
  **Buka Cepat** hanya untuk `quickUnlock`, serta mengikuti matriks untuk
  Profil Toko, Identitas Struk, PIN sendiri, Diagnostik, dan Info Sistem.
- **Slice 4 — pemisahan Cadangan:** `backup_screen.dart` menyembunyikan
  **Pulihkan** (berkas, path manual, pemilih `.enc`) dan **Retensi/hapus
  cadangan lama** untuk Admin; **Buat/Ekspor/Jadwal** tetap tersedia untuk
  Pemilik dan Admin. Label persetujuan retensi kini **Pemilik** (bukan
  `Admin`), termasuk judul dialog PIN `PIN Pemilik`.
- **Slice 4 — hapus produk permanen:** `products_screen.dart` hanya
  meneruskan `canDeletePermanently` (dari `deleteProductPermanently`) ke
  `product_form_screen.dart` untuk Pemilik; Admin/Gudang tidak melihat bagian
  **Hapus Produk** sama sekali.
- **Slice 4 — tes:** `test/features/staff_screen_test.dart` (tambah, ubah
  peran, reset PIN, buka kunci, nama duplikat, Pemilik terakhir, nonaktif
  diri, peran non-Pemilik), pemisahan Pengaturan untuk Admin
  (`settings_screen_test.dart`), pemisahan Cadangan + label Pemilik
  (`backup_screen_test.dart`), dan hapus permanen tersembunyi untuk
  Admin/Gudang (`products_screen_test.dart`).
- **Dokumen:** `docs/architecture.md` §5.1, `docs/rules.md` §9.1,
  `docs/acceptance_tests.md` AT-06 + matriks bukti, `docs/threat_model.md`
  (mitigasi RBAC + label rilis `0.12.0`), dan ADR
  `0005-rbac-4-beranda.md`. `README.md`, `docs/adr/0003-*`, dan format
  `auth_meta.json`/vault tidak diubah.
- **Tes:** matriks kapabilitas 4 peran (`test/domain/staff_roles_test.dart`) +
  penegakan lintas layanan, deny by default, auto-aktivasi, aktor/approver
  void, dan direktori staf (`test/features/rbac_guards_test.dart`). Slice 2:
  `test/features/operator_gate_screen_test.dart` (pilih staf, PIN salah/benar,
  staf tanpa PIN, satu staf), `test/features/gate_session_flow_test.dart`
  (login → pemilih operator → beranda, Ganti Staf menjaga `isOpen`, Kunci Toko
  menutup DB/menolkan DEK, kunci manual tidak memicu prompt otomatis),
  `test/features/auth_fast_unlock_screen_test.dart` (`autoPrompt: false`),
  dan `test/features/device_key_vault_*` (opsi `clear()` penuh, tanpa tulis
  ulang vault saat binding cocok).
- **Sisa:** verifikasi pemilik + **uji fisik Infinix Hot 40i** untuk (a) bug
  Buka Cepat 1st-run/2nd-run dan `clear()` vault (repo-side sudah diperbaiki,
  belum diklaim ✅), serta (b) alur multi-staf + 4 beranda + Kelola Staf di
  perangkat (belum diuji fisik). Build rilis `0.12.0-alpha+11` (APK
  `--split-per-abi` + Windows) sudah dibuat di repo.

## ▶ Track Pemisahan 2 Aplikasi (`feat/q-Version`) — O&A + C&W (Fase A–F ✅, pairing + pemutusan teruji fisik; ekspor amplop `PSREV01` dari beranda `C&W` + paket katalog balik bertanda tangan `O&A` selesai 25 Des 2026 di repo; sisa uji alur penuh di perangkat) (23 Des 2026)

Status: **▶ Fase A (dokumen) + Fase B (skema v005 + lapisan kripto + tes) +
Fase C (mesin replay + audit ulang + rollback) + Fase D (berkas temp `C&W` +
POS offline + staf lokal) + Fase E (Menu Audit `O&A` + impor amplop + Batch
Closing + sinkron balik katalog) + Fase F (pairing Ed25519 `PSRPAIR1/2`,
dua entry point, layar pairing/PIN `C&W`, dialog undangan `O&A`, putuskan
perangkat + hapus petugas lokal) selesai di repo dan diuji fisik di Windows
(build rilis) serta Android Infinix Hot 40i. Rilis berjalan:
`0.13.0-alpha+12` -> `0.14.0-alpha+13` -> `0.14.1-alpha+14` ->
**`0.15.0-alpha+15`** (`eaa9f1c`) -> **`0.16.0-alpha+16`** (branch
`feat/finishing-pre-v1.0`, 24 Des 2026). Layar POS/katalog `C&W` (backlog
butir 5) dan Bagian 8.5 (struk gambar PNG) sudah ada di branch itu. Ekspor
amplop `PSREV01` dari beranda `C&W` **selesai 25 Des 2026** (`1.1.1+19`).
**Fase G (kunci tanda tangan instalasi `O&A` + paket katalog balik
`O&A -> C&W`) selesai 25 Des 2026 dan dirilis sebagai `1.2.0+20`.**
Sisa track: uji alur penuh di perangkat (jual -> kirim -> impor `O&A` ->
closing -> impor katalog balik di `C&W`), termasuk pemulihan zona waktu
lewat **Katalog terkini**. Track ini
**terpisah dari Bagian 0–10** dan **tidak memakai nomor Bagian**.
`0.12.0-alpha+11` sudah **✅** (uji lapangan menyeluruh terpenuhi oleh
`1.1.0+18`); kodenya sudah masuk `main` lewat merge 24 Des 2026. **Pekerjaan
aktif (▶) sejak 25 Des 2026:** sisa track di atas — uji alur penuh.
**Keputusan pemilik 24 Des 2026:** Bagian 9 (Sistem hutang/kasbon)
**dibatalkan**; Bagian 8.5 (cetak struk) dikerjakan sebelum v1.0; Bagian 10+
(cloud sync) setelah v1.0.

Keputusan pemilik 23 Des 2026: dokumen terkunci boleh direvisi lewat ADR
`0006-dual-app-sync.md`. Topologi: 1 DB Utama (`O&A`) + 2 berkas DB temp
terpisah (`cashier.db`, `warehouse.db`), sinkronisasi bertahap (berkas `.enc`
manual → LAN → cloud), kunci perangkat Ed25519, void kasir dengan konfirmasi
admin saat closing.

#### Fase A — hasil yang sudah ditulis (23 Des 2026, dokumen saja)

- `docs/adr/0006-dual-app-sync.md` — ADR lengkap: topologi, pairing Ed25519 +
  `PSRPAIR1/2`, amplop `PSREV01`, lapisan karantina, total order replay +
  audit ulang (rollback total), Batch Closing 3 keputusan, sinkron balik
  katalog, void 2 langkah, `auth_meta.json` v2 + `rekey`, sesi `C&W`, tabel
  fase A–F, plus **Lampiran A: DDL v005** (kini sudah diterapkan di Fase B).
- `architecture.md` §1/§2/§3/§10/§11 — dua entry point (`main_owner.dart`,
  `main_cw.dart`), `domain/sync/`, lapisan karantina, batas jujur baru.
- `rules.md` §9 (void 2 langkah), §9.1 (Gudang tanpa nilai persediaan),
  §12 (`device_code` dari `paired_devices`), §17.4 (`auth_meta.json` v2 +
  `rekey`), dan **§20 baru** (aturan lengkap track).
- `acceptance_tests.md` — AT-07/AT-08/AT-09 + baris matriks bukti minimal.
- `threat_model.md` — aset baru, §3a mitigasi (belum aktif di 0.12.0), risiko
  KDF PIN diperbarui (pita 500–2.000 ms) + 4 risiko batas jujur.
- `docs/schema_v2.sql`/`.md` **tidak diubah** pada Fase A; v005 baru masuk
  Fase B bersama migrator, karena `schema_contract_test` membandingkan berkas
  itu dengan statement migrator v001–v005.

#### Fase B — hasil yang sudah ditulis (23 Des 2026, skema + kripto + tes)

- `lib/core/db/migrations/v005_sync_staging.dart` — 19 statement DDL baru:
  8 tabel (`paired_devices`, `batch_closings`, `staging_events`,
  `staging_event_lines`, `staging_products`, `staging_product_units`,
  `temp_entity_aliases`, `applied_events`), 5 indeks baru (2 unik parsial
  barcode/unit dasar + 3 pencarian), 6 trigger baru.
- `docs/schema_v2.sql` bagian v005 + `docs/schema_v2.md` bagian "Lapisan
  karantina v005" (kolom, CONSTRAINT, indeks, trigger, relasi).
- `migrator.dart`: `currentSchemaVersion = v005Version`; migrasi 0/1/2/3 -> 5
  lulus, data v001 tidak berubah. `schema_contract_test`: 20 tabel / 17 indeks /
  19 trigger + 6 tes karantina baru (42–47).
- `lib/core/crypto/hex_codec.dart`, `device_signing.dart` (Ed25519 dari
  `cryptography ^2.9.0`, seed 32 byte, publik 64 hex, `destroy()`),
  `sync_envelope.dart` (`PSREV01`: magic + versi + u32 header + header JSON +
  nonce/ciphertext/tag + signature; AAD mengikat header; batas 1 MiB header /
  64 MiB berkas; HKDF info `posarus.sync.envelope.v1`).
- `spike/pin_kdf_bench.dart` + `spike/pin_kdf_bench_android.dart` — mengukur
  PBKDF2 25k/50k/100k (CLI dan layar Flutter). **Sudah diukur 23 Des 2026 di
  Infinix Hot 40i `X6528B`** (release): 949 ms / 1.900 ms / 3.803 ms; pemilik
  mengunci **25.000 iterasi** (`kCwPinPbkdf2Iterations`).
- Tes baru `test/crypto/device_signing_test.dart`, `sync_envelope_test.dart`
  (pemalsuan header/body/signature/secret ditolak pada langkah pertama).
- Total suite 624 tes (11 tes baru). `test/db` 69 tes + `test/crypto` lolos;
  `flutter analyze` bersih. `auth_meta_test` "rotasi DEK" yang timeout 30 dtk
  saat suite paralel lolos sendiri (beban mesin, bukan regresi kode).
- **Versi `0.13.0-alpha+12`** (perubahan besar, build number +1) —
  **dikunci pemilik 23 Des 2026**; `pubspec.yaml` dan `kAppVersion` naik di
  commit terpisah sebelum Fase D.

#### Fase C — hasil yang sudah ditulis (23 Des 2026, mesin replay domain)

- `lib/domain/sync/staging_store.dart` — `stageEvent` idempoten per `event_id`
  (impor ganda tidak menggandakan baris), menyimpan header + lines + usulan
  produk/unit temp, dan mengarantina langsung dengan `audit_log` bila
  `device_revoked`, `role_violation`, atau `clock_skew` (`|created_at −
  received_at| > 15 menit`).
- `replay_order.dart` — total order
  `(business_date, created_at, type_priority, device_id, event_id)`;
  prioritas barang masuk `purchase`/`adjustment`/`transfer` = 0, `sale` = 1,
  `void_sale` = 2 (tabrakan jam diputuskan deterministik). Fase 1 hanya
  `sale`, `purchase`, `void_sale`; jenis lain dikarantina
  `phase_not_enabled`.
- `replay_engine.dart` — `loadStagedEvents`, `resolveStagedLines`,
  `replayStagedEvent`, `isVoidReplayable`. Faktor satuan **master** yang
  berwenang (koreksi admin 12 -> 10 mengubah `qty_base`, bukan ditolak);
  pembelian memakai `total_bayar` nota sebagai otoritas lalu dibagi
  proporsional ke baris (baris terakhir menyerap pembulatan, karena
  3 × 66.666 ≠ 200.000); baris penjualan wajib ID resmi (tanpa usulan baru).
- `reaudit.dart` — `runBatchReaudit` sebelum commit: `PRAGMA
  foreign_key_check`, cache produk = `SUM` mutasi (`sum_qty`, `sum_value`),
  invarian `stock_value`/`last_cost`/`cost_known`, barcode unik + unit
  staging tercermin 1:1 di `product_units`, bentuk event (`paid = total +
  change`, `total = Σ line_total`, invoice, qty/faktor > 0), dan
  `replay_seq` unik berurutan per batch.
- `batch_closing.dart` — `runBatchClosing` dalam **satu transaksi**:
  memakai `batch_closings` `open` untuk tanggal kerja (dibuat bila belum
  ada; menolak bila tanggal itu sudah `applied`), 3 keputusan admin
  (`confirm` produk baru, `merge` ke produk resmi + alias unit, `reject` +
  alasan), event yang ditolak admin atau otomatis (`phase_not_enabled`,
  `product_rejected`, `void_ref_unavailable`) menyimpan `reject_reason` +
  `audit_log`, lalu replay berurutan, audit ulang, `applied_events`
  `replay_seq` unik, `catalog_version` +1, rilis karantina. **Satu cek gagal
  -> `ROLLBACK` total** (barcode duplikat, `UNIQUE` unit bentrok, cache
  tidak sama dengan `SUM`), tanpa baris tertinggal.
- Refactor: `postSaleInTransaction`, `postPurchaseInTransaction`,
  `postVoidInTransaction` diekstrak dari `post_sale`/`post_purchase`/
  `post_void` agar replay memakai jalur posting yang sama (wrapper publik
  tetap membuka `db.inTransaction`; inti melempar `StateError` bila
  `db.autocommit`).
- Tes baru `test/domain/sync/` (12 tes): AT-08 — impor ganda tidak
  menggandakan, urutan berkas GDG/KSR tidak mengubah hasil, vektor terkunci
  35 pcs / nilai 107.333 / laba kotor 10.833, Kopi 30 bks / nilai 200.000 /
  `last_cost` 6.667, total persediaan 307.333, pembanding negatif urutan
  salah 108.500 / laba 27.500, koreksi faktor 12 -> 10; AT-09 — sukses
  atomik + `replay_seq` unik + katalog +1, rollback barcode duplikat,
  rollback cache != `SUM`, rollback bentuk event, alasan penolakan + audit,
  karantina jenis fase 2, replay `void_sale`, dan merge via alias.
- `flutter analyze` bersih; total suite **636 tes** (12 tes baru). `flutter test`
  penuh: 635 lolos + 1 timeout `auth_meta_test` "rotasi DEK" yang sama seperti
  sebelumnya (lolos sendiri 21 dtk; beban suite paralel, bukan regresi Fase C).
- **Versi `0.13.0-alpha+12`** (perubahan besar, build number +1) —
  **dikunci pemilik 23 Des 2026**; commit `1221c71` menaikkan `pubspec.yaml`
  (`0.13.0-alpha+12`), `kAppVersion` (`0.13.0-alpha`), dan tes layar Pengaturan.

#### Fase D — hasil yang sudah ditulis (23 Des 2026, berkas temp + POS offline)

- `lib/core/db/temp/temp_schema.dart` — skema berkas temp v1 (8 tabel, 4
  indeks, 4 trigger): `local_settings`, `local_staff`, `catalog_products`,
  `catalog_items` (satu unit dasar per produk + indeks pencarian),
  `catalog_customers`, `pending_events` + `pending_event_lines` (append-only,
  purge hanya setelah `sent_events`), `sent_events`. Seluruh tabel `STRICT` dan
  memakai `CHECK` bentuk nota yang sama dengan DB Utama; tidak ada
  `stock_value`, `last_cost`, `transactions`, atau `staff_users`.
- `lib/core/db/temp/temp_database.dart` — `openTemporaryDb` (SQLCipher, FK ON,
  WAL, cek `foreign_key_check`) + `migrateTemporaryDb` (`user_version` temp
  terpisah, tolak downgrade) + `readTemporarySetting`/`writeTemporarySetting`.
- `lib/core/db/database.dart` — `inAsyncTransaction` untuk badan transaksi
  `async` (hash payload di tengah transaksi), semantik sama dengan
  `inTransaction`.
- `lib/domain/services/cw_temp_db_service.dart` — DEK **per berkas**:
  `openCwTempWithKeystore` (Android, namespace Keystore per peran, DEK acak
  tidak ditulis ulang bila cocok) dan `openCwTempWithPassword` (Windows,
  PBKDF2 600.000 + salt berkas `<role>.salt`, hanya sekali saat buka toko).
  Penyemaian `allowed_role` + `catalog_version`; berkas berperan lain ditolak.
- `lib/domain/services/cw_local_staff_service.dart` — `local_staff` + PIN KDF
  cepat `kCwPinPbkdf2Iterations` (25.000), backoff atomik (ambang 5, 5-60
  menit), `unlockPin`, dan kebijakan sesi (`cw_session_timeout_minutes`,
  baku 15). Peran staf wajib sama dengan berkas aktif.
- `lib/domain/services/cw_pos_service.dart` — `postCwSale`,
  `postCwPurchase` (+ satu usulan barang baru `local_temp`), `postCwVoidSale`.
  Hanya menulis `pending_events` + lines; nomor invoice dari kode perangkat +
  zona toko + `last_invoice_seq`; `payload_sha256` kanonik; berkas kasir
  menolak pembelian dan berkas Gudang menolak penjualan; void hanya untuk
  penjualan hari kerja yang sama dan faktor satuan sementara wajib cocok
  dengan usulan barang baru.
- `lib/core/crypto/pin_service.dart` — `createPin`/`verifyPin` menerima
  `iterations` (baku 600.000) agar PIN `C&W` bisa memakai 25.000.
- Tes baru 28: `test/db/temp_database_test.dart` (8),
  `test/domain/cw_pos_test.dart` (7), `test/domain/cw_local_staff_test.dart`
  (7), `test/domain/cw_temp_db_service_test.dart` (6). `flutter analyze`
  bersih; seluruh tes baru lolos.
- Suite penuh **663 tes**: 662 lolos + 1 timeout `auth_meta_test` (tes KDF
  600.000 yang sama seperti Fase C; lolos sendiri 90 dtk, beban suite paralel,
  bukan regresi Fase D).

#### Fase E — hasil yang sudah ditulis (23 Des 2026, Menu Audit `O&A` + sinkron balik)

- `lib/core/crypto/sync_envelope.dart` — `readSyncEnvelopeHeader`: membaca
  magic/versi/panjang header + JSON header **tanpa** verifikasi tanda tangan,
  hanya untuk menemukan perangkat pemilik paket; `null` bila berkas bukan
  amplop `PSREV01`. Verifikasi Ed25519 + GCM tetap wajib di langkah berikut.
- `lib/domain/sync/sync_import.dart` — `openDeviceSyncEnvelope` mencari
  `paired_devices` lewat header, membuka `pairing_secret`, lalu memverifikasi
  tanda tangan + GCM; `importSyncEnvelope` (transaksi sendiri) dan
  `importSyncInTransaction` menulis **hanya** `staging_*` + `audit_log` lewat
  `stageEventInTransaction` (tidak menyentuh buku besar). Paket rusak/tanda
  tangan salah/`device_code` asing/`pairing_secret` salah/`event_count`
  tidak cocok ditolak **sebelum** satu baris staging ditulis.
  `encodeSyncPayload`/`decodeSyncPayload` memakai JSON kanonik yang sama dengan
  `payload_sha256`.
- `lib/domain/sync/sync_export.dart` — `sealPendingDevicePacket` menyegel
  `pending_events` + lines satu perangkat menjadi amplop `PSREV01` (sign
  Ed25519 perangkat, GCM `pairing_secret`, `payload_sha256` kanonik), termasuk
  usulan barang baru (`local_temp`) sebagai `product_ref` temp. Menolak berkas
  tanpa `device_code`/`allowed_role` dan antrean kosong.
- `lib/domain/sync/catalog_sync.dart` — `buildCatalogSnapshot` (katalog resmi +
  `sent_events` batch + `catalog_version`, **tanpa** `stock_value`/`last_cost`/
  `cost_known`/transaksi), `sealCatalogSnapshot` + `applyCatalogPayload`:
  mengganti `catalog_products`/`catalog_items` temp, **tidak** menimpa usulan
  `local_temp`, memangkas `pending_events` hanya untuk `event_id` yang tercatat
  di `sent_events` batch itu (trigger append-only tetap dihormati), lalu
  `catalog_version` temp = versi snapshot. Batch asing/di luar urutan ditolak.
- `lib/domain/queries/audit_queries.dart` — query baca Menu Audit:
  `listAuditDays`, `listAuditEvents` (+ lines), `listAuditProductProposals`
  (+ satuan usulan), `listAuditDevices`. Read-only; keputusan tetap ditulis
  `batch_closing.dart`; tidak membaca modal/nilai persediaan.
- `lib/domain/services/audit_service.dart` — facade UI: `importPacket`
  (`SyncImportSummary`), `days`/`events`/`proposals`/`devices`, keputusan
  `AuditProductDecision` (`confirm`/`merge`/`reject`) dipetakan ke
  `StagingProductDecision`, penolakan/rilis karantina per event, dan
  `closeBatch` (`AuditClosingSummary`). Semua lewat `requireCapability(...,
  Capability.auditBatchClosing)`; `AuditServiceException` menerjemahkan
  `Sync*Exception` + `CoreException` amplop rusak jadi pesan Indonesia.
- `lib/domain/services/staff_roles.dart` — kapabilitas baru
  `auditBatchClosing` (Pemilik + Admin; Gudang/Kasir ditolak), dipakai guard
  `AuditService`.
- `lib/features/audit/audit_controller.dart` + `audit_screen.dart` — layar
  "Audit & Tutup Buku": pemilih hari kerja, impor berkas `.enc` lewat
  `PlatformBackupFilePicker(maxBytes: kSyncMaxEnvelopeBytes)` (pesan khusus
  berkas > 64 MiB), kartu hasil impor, ringkasan hari, 3 keputusan usulan
  barang (dialog nama/kategori, dialog gabung + peta satuan, dialog alasan
  tolak), daftar peristiwa karantina (tolak/batalkan tolak/setujui
  karantina), dan Tutup Buku dengan dialog konfirmasi. `lib/features/` tetap
  tidak menyentuh `lib/core/db/` maupun `lib/domain/sync/`.
- `lib/features/backup/backup_file_picker.dart` — `maxBytes` +
  `tooLargeMessage` dipakai ulang untuk paket sync; berkas sementara selalu
  dihapus walau impor gagal.
- `lib/features/dashboard/role_home_config.dart` + `home_shell.dart` —
  `HomeMenuKind.audit` (label "Audit & Tutup Buku", ikon `fact_check`) untuk
  beranda Pemilik/Admin dan rute `_openMenu`/`_menuPresentation`.
- Tes baru 22: `test/domain/sync/sync_import_test.dart` (9 — staging tanpa
  buku besar, impor ganda, tanda tangan/`device_code` asing, `pairing_secret`
  lain gagal di tag GCM, `role_violation`, `revoked` setelah/`created_at`,
  `clock_skew`, payload cacat, `event_count` beda),
  `test/domain/sync/catalog_sync_test.dart` (6 — tanpa nilai persediaan,
  terapkan + versi naik, purge `sent_events`, `local_temp` tidak ditimpa,
  batch asing ditolak, payload rusak), `test/domain/sync/sync_cycle_test.dart`
  (2 — AT-07 siklus penuh: beli Gudang 1 dus + jual Kasir 25 pcs → 2 amplop →
  impor → Tutup Buku → 35 pcs / nilai 107.333 / laba kotor 10.833 / katalog
  temp v2 + antrean terpangkas; pembuat paket menolak berkas tanpa identitas
  dan antrean kosong), `test/domain/audit_service_test.dart` (3) dan
  `test/features/audit_screen_test.dart` (2 — layar menampilkan karantina lalu
  menjalankan Tutup Buku; paket rusak mengisi galat tanpa menutup batch).
- `flutter analyze` bersih. Matriks kapabilitas di `staff_roles_test.dart`
  diperbarui untuk `auditBatchClosing` (Admin boleh, Gudang/Kasir ditolak).
- Suite penuh **686 tes**: 683 lolos + 3 timeout `auth_meta_test` (`slot
  recovery`, `password lama gagal`, `rotasi DEK` — tes KDF 600.000 yang sama
  seperti Fase C/D; lolos sendiri 94 dtk, beban suite paralel, bukan regresi
  Fase E). `flutter analyze` bersih.

#### Fase F — hasil yang sudah ditulis (23 Des 2026, pairing + dua entry point)

- `lib/core/crypto/pairing_envelope.dart` — berkas pasangan `PSRPAIR1`
  (undangan: `device_id`, `device_code`, `allowed_role`, `warehouse_id`,
  `device_label`, `pairing_secret` 32 byte heks, `created_at`, `staff[]`,
  `session_timeout_minutes`, verifier `pairing_pin`) dan `PSRPAIR2` (balasan:
  kunci publik Ed25519 + HMAC-SHA256 atas body kanonik tanpa `hmac_sha256`).
  Batas berkas 256 KiB; magic/versi/panjang/hex/HMAC divalidasi sebelum body
  dipakai. `readPairingFileBody` hanya membaca body tanpa mempercayainya.
- `lib/core/crypto/signing_key_store.dart` — antarmuka `DeviceSigningKeyStore`
  (`readSeedHex`/`writeSeed`/`clear`) + `readDeviceSigningKey`/
  `writeDeviceSigningKey`; seed 32 byte hanya ada di perangkat. Adapter
  `lib/domain/services/flutter_secure_storage_device_signing_store.dart`
  memakai `flutter_secure_storage` (namespace `posarus.device.signing.seed.v1`).
- `lib/domain/sync/pairing.dart` — `createPairingInvitation` (baris
  `paired_devices` baru + audit `device_invited`, kunci publik masih NULL;
  menolak kode/peran/gudang tidak sah) dan `importPairingConfirmation`
  (verifikasi HMAC, perangkat asing/dicabut ditolak, simpan
  `sign_public_key` + `paired_at` + audit `device_paired`; impor ganda
  `alreadyPaired` tanpa baris audit baru).
- `lib/domain/sync/cw_pairing.dart` — `pairCwDevice` membuat kunci Ed25519
  (atau memakai seed yang ada), memverifikasi peran berkas = peran undangan,
  menulis identitas ke `local_settings` temp (`device_id`, `device_code`,
  `warehouse_id`, `sign_public_key`, `pairing_secret`, `allowed_role`,
  `paired_at`), lalu menyegel `PSRPAIR2`. `readCwDeviceIdentity`/
  `readCwPairingSecretHex` dipakai layar `C&W`.
- `lib/domain/services/cw_device_service.dart` + `cw_environment.dart` —
  facade `C&W`: `device()`, `pair()`, `staff()`, `sessionPolicy()`,
  `catalogVersion()`, `verifyPin`, `setStaffPin`, plus
  `loadDefaultCwEnvironment`/`openCwTemp` (Keystore bila tersedia, kata sandi
  bila tidak). `lib/features/` hanya impor `domain/services/`.
- `lib/features/pairing/pairing_file_io.dart` — abstraksi `PairingFileIo`
  (`file_selector`, batas 256 KiB, nama berkas Android SAF ditampilkan
  sebagai nama pendek) dan `device_invitation_dialog.dart` — dialog kode 4
  huruf/angka, peran Kasir/Gudang, gudang aktif, nama perangkat.
- `lib/features/audit/audit_screen.dart` — kartu "Perangkat" dengan tombol
  "Pasangkan perangkat" (buat `PSRPAIR1` lalu simpan berkas) dan "Impor
  balasan" (`PSRPAIR2`); `audit_queries.listActiveWarehouses` menyuplai
  pilihan gudang. Kunci privat tidak pernah dibuat di aplikasi `O&A`.
- `lib/features/cw/cw_gate.dart` — aplikasi `C&W`: pilih peran -> buka berkas
  temp (Keystore/kata sandi) -> pairing bila belum -> PIN staf lokal -> beranda
  peran (staf, kode perangkat, katalog, batas sesi; Ganti Staf/Kunci) -> layar
  POS Kasir atau Gudang. Setiap peran memakai berkas temp sendiri; DB Utama
  tidak pernah dibuka.
- `lib/features/cw/cw_pos_screen.dart` — katalog + keranjang + pembayaran tunai/
  QRIS/transfer, struk ringkas, dan void penjualan hari yang sama.
- `lib/features/cw/cw_warehouse_screen.dart` — katalog Gudang, stok masuk, dan
  usul barang baru (barang baru tetap `local_temp` sampai closing).
- `lib/domain/services/cw_pos_facade.dart` — facade baca/tulis katalog dan
  antrean untuk layar `C&W`; `lib/features/` tidak menyentuh `Database`.
- `lib/main_owner.dart` + `lib/main_cw.dart` — dua entry point Flutter.
  `lib/main.dart` tetap mengekspor `main_owner.dart` agar `flutter run`/
  `flutter build` tanpa `-t` membangun aplikasi Pemilik.
- Konfigurasi dua aplikasi (disetujui pemilik 23 Des 2026):
  - Android: flavor `owner` (`applicationId com.posarus.app`, label
    "Posarus") dan `cw` (`com.posarus.cw`, label "Posarus Kasir dan Gudang");
    `default-flavor: owner` di `pubspec.yaml` membuat perintah tanpa
    `--flavor` tetap membangun O&A.
  - Windows: **tetap satu aplikasi** (`posarus.exe`); flavor hanya memisahkan
    scheme + root build (`build/windows/x64/owner` vs
    `build/windows/x64/cw`), bukan nama executable. Tidak ada perubahan
    CMake/native proyek.
  - Perintah build: `flutter build apk --flavor owner -t lib/main_owner.dart`,
    `flutter build apk --flavor cw -t lib/main_cw.dart`,
    `flutter build windows -t lib/main_owner.dart`,
    `flutter build windows --flavor cw -t lib/main_cw.dart`.
- Tes baru 21: `test/crypto/pairing_envelope_test.dart` (7),
  `test/domain/sync/pairing_test.dart` (7), `test/domain/device_signing_store_test.dart`
  (4), `test/features/cw_gate_test.dart` (2 — pilih peran/buka berkas/pairing,
  pairing lalu PIN staf -> beranda -> Ganti Staf), dan
  `test/features/pairing_ui_test.dart` (1 — Menu Audit membuat undangan,
  perangkat `C&W` membalas, Audit mengimpor balasan).
- Suite penuh **707 tes**: 704 lolos + 3 timeout `auth_meta_test` (`slot
  recovery`, `password lama gagal`, `rotasi DEK` — tes KDF 600.000 yang sama
  seperti Fase C/D/E; lolos sendiri 14/14 dalam 86 dtk, beban suite paralel,
  bukan regresi Fase F). `flutter analyze` bersih.
- Build debug berhasil 23 Des 2026:
  `flutter build apk --debug --flavor owner -t lib/main_owner.dart` ->
  `build/app/outputs/flutter-apk/app-owner-debug.apk`;
  `flutter build apk --debug --flavor cw -t lib/main_cw.dart` ->
  `app-cw-debug.apk`; `flutter build windows --debug -t lib/main_owner.dart`
  -> `build/windows/x64/owner/runner/Debug/posarus.exe`;
  `flutter build windows --debug --flavor cw -t lib/main_cw.dart` ->
  `build/windows/x64/cw/runner/Debug/posarus.exe` (satu nama aplikasi Windows,
  scheme/root berbeda).
- Verifikasi akhir 23 Des 2026: `flutter analyze` bersih; suite penuh **707
  tes lolos** (`flutter test --timeout 120s`) setelah artefak build lama
  dibersihkan (disk C: sempat penuh, bukan regresi kode).
- **Versi `0.14.0-alpha+13`** (perubahan besar, build number +1) —
  **disetujui pemilik 23 Des 2026**; `pubspec.yaml` (`0.14.0-alpha+13`),
  `kAppVersion` (`0.14.0-alpha`), dan tes versi terkait disinkronkan.
- **Belum:** uji fisik Infinix Hot 40i (pemilik memilih build + uji fisik
  sebelum layar POS `C&W`).
- **Koreksi kata sandi perangkat `C&W` (23 Des 2026, saat uji fisik):** berkas
  baru meminta "buat kata sandi perangkat" dua isian (minimal 8 karakter) dan
  layar buka menuliskan bahwa kata sandi perangkat `C&W` terpisah dari kata
  sandi database/admin `O&A`. Windows memakai PBKDF2-HMAC-SHA256 600.000 + salt
  16 byte **per berkas** (`cw/<role>.salt`) dan DEK 32 byte; Android memakai
  DEK acak 32 byte di Keystore (tanpa kata sandi). DB Utama tetap DEK acak yang
  dibungkus `auth_meta.json`; PIN staf `C&W` tetap 25.000 iterasi. Tes
  `cw_gate_test` menjadi 4 (2 tes baru untuk berkas baru vs berkas lama).
- **Perbaikan alur pairing + PIN pribadi (23 Des 2026, UX `C&W`):**
  - `PSRPAIR1` v1 sekarang membawa `staff[]` (roster Kelola Staf; id/nama unik,
    peran wajib = `allowed_role`), `session_timeout_minutes`, dan verifier
    `pairing_pin` (`algo` PBKDF2-HMAC-SHA256, iterasi dikunci 25.000, salt 16
    byte, hash 32 byte). Undangan lama tanpa field itu ditolak saat dibaca
    (`PairingFormatException`, pesan "Buat undangan baru").
  - `O&A`: dialog undangan menampilkan pratinjau staf per peran, meminta PIN
    pairing dua isian, dan menampilkan batas sesi dari Pengaturan. Kartu
    Perangkat bisa ekspor ulang undangan (PIN pairing baru + roster terbaru)
    untuk perangkat yang belum memasang kunci publik; daftar perangkat belum
    terpasang menampilkan tombol `audit-pair-reexport-<KODE>`.
  - `C&W`: layar pairing meminta PIN pairing sebelum menulis apa pun. Setelah
    pairing, staf roster membuat **PIN pribadi** (dua isian, 4-6 angka) dan
    PIN yang sama dengan verifier pairing ditolak. `CwDeviceService` kini
    `pair(bytes, pairingPin:)`, `exportResponse(pairingPin:)`, dan
    `setPersonalPin(staffId, pin)` (pengganti `setStaffPin`).
  - Tombol kembali di layar pairing/login menutup berkas temp dan kembali ke
    pemilih peran.
  - Pengaturan `O&A` menambah kartu "Perangkat Kasir/Gudang" untuk mengatur
    `settings.cw_session_timeout_minutes` (1-720 menit, baku 15); nilai ini
    dibawa undangan berikutnya.
  - Bug diperbaiki: `createPairingInvitation` mengosongkan buffer hash PIN
    sebelum hash disalin ke undangan, sehingga PIN pairing yang dibuat tidak
    pernah cocok. Hash kini disalin ke undangan lalu dikosongkan setelah
    undangan tersegel.
  - Tes disesuaikan: `pairing_envelope_test` (helper undangan berisi roster +
    PIN), `pairing_test` (async + `pairingPin`), `cw_gate_test` (PIN pairing
    salah/benar, buat PIN pribadi), `pairing_ui_test` (roster + PIN), 2 tes
    `setPersonalPin` di `cw_local_staff_test`, dan tes kartu batas sesi di
    `settings_screen_test`.
  - **Verifikasi 23 Des 2026:** `flutter analyze` bersih; `flutter test`
    **712/712 lolos**; build debug `app-owner-debug.apk`, `app-cw-debug.apk`,
    `build/windows/x64/owner/runner/Debug/posarus.exe`, dan
    `build/windows/x64/cw/runner/Debug/posarus.exe` sukses.
  - **Versi `0.14.1-alpha+14`** (perubahan minor; alur pengguna berubah tanpa
    mengubah format DB) — disetujui pemilik 23 Des 2026; `pubspec.yaml`,
    `kAppVersion` (`0.14.1-alpha`), README, dan tes versi disinkronkan.
- **Penyesuaian UX pairing + Sinkronisasi Data (23 Des 2026, lanjutan):**
  - `O&A` memilih **satu staf resmi** saat membuat undangan (dropdown
    `pairing-staff-list`); `createPairingInvitation(staffId:)` hanya membawa
    staf itu. Id staf yang tidak aktif untuk peran perangkat ditolak
    `SyncValidationException`, bukan diam-diam dibuang.
  - Ekspor ulang undangan kini berlaku juga untuk perangkat yang **sudah
    memasang kunci publik**: dialog `DeviceExportDialog` memilih staf resmi
    dan PIN pairing baru, lalu `exportPairingInvitation(staffId:)` mengirim
    roster/batas sesi terbaru tanpa mengganti identitas perangkat. Tombol
    `audit-pair-reexport-<KODE>` tampil untuk semua perangkat aktif
    ("Perbarui" bila sudah terpasang).
  - `C&W` menampilkan "Terima Paket Undangan / Sync Data" di login (tombol +
    ikon AppBar) dan menu "Sinkronisasi Data" di beranda. Saat perangkat sudah
    terpasang, layar pairing menampilkan isian PIN + tombol impor undangan
    terbaru serta ekspor ulang balasan. Impor undangan pada perangkat yang sama
    menyegarkan roster/batas sesi lalu kembali ke login dengan notifikasi.
  - Menu utama `O&A` (Pemilik/Admin) menambah **Sinkronisasi Data**
    (`HomeMenuKind.sync`, kapabilitas `auditBatchClosing`). Layar baru
    `lib/features/sync/sync_screen.dart` menyatukan impor paket `PSREV01`,
    impor balasan perangkat, ekspor ulang undangan, dan pengaturan batas sesi
    `C&W` tanpa membuka Menu Audit lebih dulu.
  - Impor paket di Menu Audit maupun Sinkronisasi Data menolak berkas
    `PSRPAIR1`/`PSRPAIR2`. `PairingFileImportException.alreadyRegistered`
    menandai perangkat/staf yang sudah terdaftar; UI menampilkan galat merah
    plus dialog "Berkas pairing tidak bisa dipakai untuk sync".
  - Tes baru: `pairing_test` (pemilihan staf + undangan ulang roster/sesi),
    `audit_service_test` (penolakan berkas pairing di impor sync),
    `sync_screen_test` (galat + dialog, kartu batas sesi), `home_shell_test`
    (menu Sinkronisasi Data), dan `cw_gate_test` (impor undangan saat sudah
    terpasang). **Verifikasi 23 Des 2026:** `flutter analyze` bersih;
    `flutter test --timeout 120s` **718/718 lolos**.

#### Sinkronisasi dokumen terkunci RBAC `auditBatchClosing` (izin pemilik 23 Des 2026)

- Fase E menambah `Capability.auditBatchClosing` (Pemilik + Admin) tetapi tiga
  dokumen terkunci masih memuat daftar kapabilitas lama. Pemilik memberi izin
  eksplisit untuk menyinkronkan teks itu, terpisah dari catatan Fase E:
  - `docs/rules.md` §9.1 — daftar `admin` ditambah "Menu Audit/Tutup Buku
    (`auditBatchClosing`: impor paket perangkat, keputusan usulan barang,
    proses batch)".
  - `docs/architecture.md` §5.1 — daftar service pemanggil guard ditambah
    `AuditService`.
  - `docs/adr/0005-rbac-4-beranda.md` §2 — butir Admin ditambah Menu
    Audit/Tutup Buku; §3 — daftar guard ditambah `AuditService`.
- Sumber kebenaran tetap `lib/domain/services/staff_roles.dart`; dokumen hanya
  menyesuaikan teks, tanpa perubahan perilaku. Tidak ada item lain di dokumen
  terkunci yang tersisa untuk `auditBatchClosing`.

#### Ikon aplikasi + uji fisik pairing `TEST` (23 Des 2026)

- **Ikon baru** (permintaan pemilik): `O&A` memakai logo "P" teal bergaris
  ungu tipis, `C&W` memakai logo "P" teal polos. Sumber
  `posarus_icon_1024.png` dan `posarus_cw_icon_1024.png` di
  `C:\posarus-keys\`. Ditulis ke
  `android/app/src/owner/res/mipmap-*/ic_launcher.png` dan
  `android/app/src/cw/res/mipmap-*/ic_launcher.png` (dua flavor baru),
  `android/app/src/main/res/mipmap-*/ic_launcher.png` (fallback), dan
  `windows/runner/resources/app_icon.ico` (16–256 px). Windows tetap **satu**
  aplikasi, jadi exe `O&A` dan `C&W` memakai ICO yang sama.
- **Tanpa kenaikan versi** (keputusan pemilik 23 Des 2026): build tetap
  `0.14.1-alpha+14`. Ini penyimpangan sadar dari aturan versi karena hanya
  aset gambar yang berubah; nomor versi wajib naik pada perubahan berikutnya.
- **Temuan `versionCode 2011` bukan salah ketik:** `flutter build apk
  --split-per-abi` menambah `1000 × ABI` (arm64 = 2000) pada build number,
  jadi `0.12.0-alpha+11` arm64 = **2011**. Memasang APK debug `+14` di atasnya
  gagal `INSTALL_FAILED_VERSION_DOWNGRADE` (dan beda tanda tangan). Solusi
  tanpa menghapus data: build **release arm64 `0.14.1-alpha+14`**
  (`app-arm64-v8a-owner-release.apk`, versionCode **2014**) lalu
  `adb install -r` → sukses, data lama tetap.
- **Bug diperbaiki — simpan berkas pairing di Android:** `getSaveLocation`
  dari `file_selector` mengembalikan URI `content://`/`/document/...` yang
  tidak bisa ditulis `dart:io`, sehingga "Simpan berkas balasan" gagal di HP.
  `PlatformPairingFileIo.savePairingFile` kini memakai `flutter_file_dialog`
  (`SaveFileDialogParams(data:, fileName:)`) di Android; Windows tetap
  `getSaveLocation`. Helper `pairingSavedLocation()` merapikan URI menjadi
  `Download/nama.pair` untuk ditampilkan. Tes baru
  `test/features/pairing_file_io_test.dart` (4 kasus).
- **Uji fisik pairing berhasil (Infinix Hot 40i, `C&W` `0.14.1-alpha+14`):**
  undangan `TEST` (staf Asep, PIN pairing 6 angka) diimpor di HP → PIN pribadi
  Asep dibuat (wajib berbeda dari PIN pairing, sesuai guard) → login kasir
  menampilkan kode `TEST`, peran Kasir, batas sesi 15 menit → balasan
  `PSRPAIR2` (425 byte) diekspor dan diimpor di `O&A` → "Perangkat TEST
  berhasil dipasangkan" (`paired_devices` 5 terdaftar / 3 punya kunci publik).
- **Verifikasi 23 Des 2026:** `flutter analyze` bersih, 4 tes baru lolos,
  build `app-cw-debug.apk` sukses.

#### Putuskan pairing + hapus petugas lokal `C&W` (Opsi 3 pemilik, 24 Des 2026)

- **Keputusan pemilik:** kerjakan sekarang "Putuskan perangkat" (`O&A`) dan
  "hapus user `C&W`"; hapus permanen staf/perangkat dari DB Utama ditunda ke
  backlog butir 6 di bawah (ingatkan saat rilis v1.0 atau saat skema berubah).
- **`O&A` - putuskan perangkat:** `revokePairingDevice()` di
  `lib/domain/sync/pairing.dart` mengisi `revoked_at` sekali + audit
  `device_revoked`; baris **tidak** dihapus karena dirujuk
  `staging_*`/`applied_*` (`ON DELETE RESTRICT`). Paket setelah pencabutan
  dikarantina `device_revoked`; paket lama tetap diterima. Tombol
  `Putuskan`/`Batalkan` ada di Menu Audit dan Sinkronisasi Data; perangkat
  dicabut tampil sebagai riwayat tanpa aksi.
- **`C&W` - hapus petugas lokal:** `CwLocalStaffService.deleteStaff()`
  menghapus baris `local_staff` + PIN perangkat saja; Kelola Staf `O&A` tidak
  berubah dan undangan berikutnya bisa membawa petugas itu kembali. Minimal
  satu petugas harus tersisa dan petugas yang sedang login tidak bisa dihapus.
- **`C&W` - putuskan pairing:** `forgetCwPairing()` menghapus seed tanda
  tangan, DEK Keystore, `cashier|warehouse.db`, `-wal`/`-shm`, dan `*.salt`,
  lalu kembali ke layar pasang. Wajib mengetik `PUTUSKAN` karena transaksi
  yang belum terkirim ikut hilang.
- **Guard aksi destruktif (pilihan pemilik):** Android meminta kunci
  layar/biometrik lewat `flutter_secure_storage` namespace
  `posarus.sensitive.v1` (`SecureStorageDeviceCredentialGuard`, channel resmi
  plugin, tanpa MethodChannel proyek); Windows memakai kata sandi admin
  (`verifyAdminPassword`) untuk `O&A` dan kata sandi perangkat `C&W`
  (`verifyCwDevicePassword`) untuk `C&W`.
- **Verifikasi 24 Des 2026:** `flutter analyze` bersih; tes baru mencakup
  pencabutan (idempotensi + audit), hapus petugas (aturan minimal 1 +
  konfirmasi), pemutusan pairing (berkas/seed/DEK terhapus, frasa wajib), dan
  guard pada Menu Audit/Sinkronisasi Data/`C&W`.
- **Uji fisik 24 Des 2026 (Windows, build rilis):** kata sandi admin
  `1234rewq` diterima dan salah ditolak pada dialog "Putuskan perangkat";
  `K001` (undangan lama) benar-benar dicabut dan tampil "Dicabut sejak ..."
  tanpa aksi di Menu Audit maupun Sinkronisasi Data. Pemutusan pairing `C&W`
  berhasil menghapus `cw/cashier.db` + salt + DEK setelah frasa `PUTUSKAN`.
- **Temuan uji fisik (sudah diperbaiki):** seed tanda tangan **satu per
  perangkat** sedangkan berkas data terpisah per peran. Versi pertama
  `forgetCwPairing()` menghapus seed walau `warehouse.db` masih terpasang,
  sehingga peran Gudang akan menandatangani amplop dengan kunci baru dan
  ditolak `O&A`. Perbaikan: `forgetCwPairing()` kini mengembalikan
  `CwForgetSummary` dan hanya menghapus seed bila tidak ada peran lain yang
  berkasnya tersisa; dialog menjelaskan bahwa kunci perangkat tetap disimpan
  saat peran lain masih terpasang. Ditambah `CwDeviceService.dropStalePairing()`
  agar berkas yang mengaku terpasang tanpa seed kembali ke layar pasang
  (staf + data lokal tidak dihapus). Catatan: perbaikan ini menyentuh
  `lib/core/db/temp/temp_database.dart` (`deleteTemporarySetting`) dan
  `lib/domain/sync/cw_pairing.dart` (`clearCwPairingIdentity`).
- **Commit:** `eaa9f1c` (24 Des 2026) - memuat temuan seed di atas; build rilis
  Windows (owner + `C&W`) dan Android arm64 dibuat dari commit ini.
- **Versi (keputusan pemilik 24 Des 2026):** `0.14.1-alpha+14` ->
  **`0.15.0-alpha+15`** karena alur pengguna bertambah (fitur baru), sekaligus
  memuat perbaikan simpan berkas pairing Android yang belum dirilis.
  `pubspec.yaml`, `kAppVersion`, README, dan tes info sistem disinkronkan.

### Backlog khusus Track Pemisahan 2 Aplikasi (koreksi audit pemilik, 23 Des 2026)

#### 1. Enkripsi `total_bayar` dengan HKDF(device_key, "purchase-cost") — DITOLAK
- Rancangan awal: satu berkas temp DB + guard peran, harga beli "dikunci"
  dengan subkunci HKDF + AES-256-GCM.
- Alasan ditolak (pemilik): saat sesi kasir aktif, `device_key` sudah terbuka di
  RAM untuk membuka SQLCipher, sehingga subkunci `purchase-cost` bisa diturunkan
  ulang tanpa akun Gudang. Itu kamuflase angka, bukan penguncian.
- Alasan tambahan: mengubah kolom uang menjadi `TEXT` base64 mematikan aturan
  integer murni dan `CHECK (total_bayar >= 0)` di DB temp.
- **Keputusan: kembali ke 2 berkas DB temp terpisah** (`cashier.db`,
  `warehouse.db`), masing-masing DEK + akun + `catalog_version` sendiri. Berkas
  kasir tidak pernah memuat harga beli/modal. Ganti peran = tutup berkas aktif,
  buka berkas lain. Batas jujur tetap ditulis: satu perangkat memegang kedua
  berkas.

#### 2. Ambang performa Q4 `<= 250 ms` — SALAH, diganti 500–2.000 ms
- Bukti rilis `0.9.0-alpha` di Infinix Hot 40i `X6528B`: `kdf_pin_timing`
  **12.669 ms untuk 600.000 iterasi** (lihat Catatan performa). Ambang 250 ms
  tidak mungkin dicapai oleh 25k/50k/100k.
- Model linier dari angka itu: **25k ≈ 528 ms (0,53 dtk)**, **50k ≈ 1.056 ms
  (1,06 dtk)**, **100k ≈ 2.111 ms (2,11 dtk)**.
- **Keputusan: pita diterima 500–2.000 ms.** Konstanta final menunggu spike di
  perangkat (25k/50k/100k). Jalankan lewat Flutter agar angka tampil di layar
  dan log:
  `flutter run -d <id> -t spike/pin_kdf_bench_android.dart` (setara CLI:
  `dart run spike/pin_kdf_bench.dart`). Iterasi tidak boleh diturunkan
  diam-diam sebelum angka perangkat ada.
- **Hasil ukur 23 Des 2026 (release, Infinix Hot 40i `X6528B`, Android 13/SDK
  33, 5 putaran):**

  | Iterasi | Rata-rata | Min | Maks | Pita 500–2.000 ms |
  |---|---|---|---|---|
  | 25.000 | **949,4 ms** | 905 | 966 | ya |
  | 50.000 | **1.900,2 ms** | 1.898 | 1.903 | ya (batas atas) |
  | 100.000 | **3.803,2 ms** | 3.802 | 3.804 | tidak |

  Model linier dari angka `0.9.0-alpha` (600k = 12.669 ms) adalah 528/1.056/
  2.111 ms; perangkat nyata ~1,8× lebih lambat.
- **Dikunci pemilik 23 Des 2026: `kCwPinPbkdf2Iterations = 25000`**
  (`lib/core/crypto/kdf.dart`), ±0,95 dtk di perangkat target. Kunci utama DB
  Utama tetap 600.000.

#### 3. Nama "Bagian 9" dan simbol ⏳ — BENTROK
- "Bagian 9" sudah dipesan `Pasca-v1.0` (Sistem hutang/kasbon), dan legenda
  `PROGRESS.md` tidak memakai ⏳ (hanya ✅ ▶ ⏭ ⬜ ⛔).
- **Keputusan: pakai track terpisah "Track Pemisahan 2 Aplikasi"** dengan status
  **⬜**, tanpa nomor Bagian, dan tanpa mengubah tanda `0.12.0-alpha+11` (tetap ▶).
  *(Diperbarui 25 Des 2026: `0.12.0-alpha+11` sudah ✅ dan track ini menjadi ▶.)*

#### 4. Catatan celah rancangan lain (belum tertutup; tetap di backlog ini)
- `pending_events` wajib **header + lines** (satu nota/struk bisa banyak item;
  `event_id` jadi PK header, bukan per baris).
- `new_product` digabung menjadi **satu event `purchase`** dengan `product_ref`
  temp (hindari stok masuk tanpa produk / produk tanpa stok).
- Urutan replay = kebenaran nilai: total order
  `(business_date, created_at, type_priority, device_id, event_id)`, simpan
  `replay_seq`, karantina bila `|created_at − received_at| > 15 menit`.
- Registry dedup `applied_events` **permanen** di DB Utama (tidak ikut dipangkas
  retensi/cadangan lama).
- Tabel temp minimum (per berkas): `catalog_products`/`catalog_items`,
  `pending_events` + lines, `sent_events`, `local_staff`, `local_settings`
  (`store_timezone`, identitas struk, `device_code` 4 karakter, role,
  `catalog_version`, `last_invoice_seq`), snapshot qty + `customers.phone`
  baca-saja agar indikator sisa stok dan struk WhatsApp tidak regresi.
- `paired_devices` wajib `warehouse_id` + `device_code` 4 alnum (`CHECK`);
  paket dengan `created_at <= revoked_at` tetap diterima saat impor.
- DB temp wajib `STRICT` + `CHECK` yang sama (format invoice,
  `paid = total + change`, `qty > 0`, `factor > 0`, base unit factor 1) +
  trigger append-only pada `pending_events`.
- Backup C&W wajib jalur lokal (perangkat kasir mati = penjualan hari itu
  hilang). Q7: baris event dihapus setelah closing terkonfirmasi, registry
  `sent_events` tanpa uang tetap ada.
- Cloud sync (fase lanjut) memerlukan izin `INTERNET` + notifikasi otomatis:
  butuh ADR baru saat itu, tidak boleh ditambahkan diam-diam.
- **Backlog pemilik (23 Des 2026):** bila aplikasi `C&W` terpisah di Android
  nanti memakai kata sandi perangkat, verifier kata sandi itu wajib memakai
  **25.000 iterasi** (bukan 600.000) agar konsisten dengan PIN `C&W`. Saat ini
  Android memakai Keystore tanpa kata sandi perangkat; item ini belum
  diimplementasikan.

#### 5. Layar POS/katalog `C&W` - SELESAI (24 Des 2026), alur amplop penuh menyusul
- Fase D menulis layanan `postCwSale`/`postCwPurchase`/`postCwVoidSale`, tetapi
  layar POS yang ada (`lib/features/pos/`) memakai DB Utama dan tidak boleh
  dibuka aplikasi `C&W`.
- **Selesai:** `CwPosFacade` + layar Kasir (katalog, keranjang, bayar, void hari
  yang sama) dan layar Gudang (katalog, stok masuk, usul barang baru), dibuka
  dari beranda `C&W`. Barang baru tetap `local_temp` sampai closing.
- Roster staf lokal dari `O&A` **sudah** dibawa undangan (`staff[]` + PIN
  pribadi per staf), jadi tidak perlu input ID/nama manual di perangkat.
- **Sisa (jalur aktif `C&W`), dua bagian terpisah:**
  1. *Selesai 25 Des 2026 (`1.1.1+19`):* tombol **Kirim Data ke O&A** di
     beranda `C&W`. `CwDeviceService.sealPendingPacket` membungkus
     `sealPendingDevicePacket` (`domain/sync/sync_export.dart`) dengan
     `pairing_secret` + seed Ed25519 berkas temp, memilih hari kerja tertua
     yang masih menunggu, lalu layar menyimpannya sebagai
     `<kode>-paket-<tanggal>-Posarus.enc` lewat `pairing_file_io.dart`
     (ekstensi `.enc` karena dialog impor `O&A` Windows hanya menerima
     `.enc`). Antrean **tidak** dipangkas sampai katalog balik diterapkan.
     Berkas itu diimpor di Menu Audit `O&A` (Impor paket data).
  2. *Selesai di repo 25 Des 2026 (belum dirilis/diuji perangkat):* impor
     paket katalog balik `O&A -> C&W`. Keputusan pemilik: **`O&A` punya kunci
     tanda tangan Ed25519 sendiri per instalasi** (seed di
     `flutter_secure_storage`, kunci berbeda dari seed perangkat `C&W`),
     ditampilkan sebagai sidik jari di Pengaturan -> Info Sistem. Undangan
     `PSRPAIR1` membawa `owner_sign_public_key` (opsional; undangan lama tanpa
     field tetap terbaca, `format_version` tetap `1`), dan `C&W` menyimpannya
     di `local_settings.owner_sign_public_key` saat pairing. Paket katalog
     balik tetap amplop `PSREV01` tanpa perubahan header: field identitas
     diisi **perangkat `C&W` penerima**, dienkripsi `pairing_secret` perangkat
     itu, ditandatangani kunci instalasi `O&A`. `C&W` menolak paket untuk
     perangkat/peran lain, paket tanpa kunci `O&A` tersimpan, dan
     `catalog_version` yang lebih lama. `sent_events` idempoten, antrean
     `pending_events` dipangkas setelah katalog diterapkan. UI: tombol
     **Katalog** per perangkat terpasang di Menu Audit `O&A` (dialog hari
     kerja, berkas `<kode>-katalog-<tanggal>-Posarus.enc`) dan tombol
     **Terima Katalog dari O&A** di beranda `C&W`. Perangkat yang belum punya
     hari kerja `applied` (mis. baru dipasangkan) mendapat **Katalog terkini**:
     snapshot katalog saat ini dengan `sent_events` kosong, jadi antreannya
     tidak berubah dan katalog `C&W` tidak kosong saat pertama menjual. Ini
     bukan sync tengah hari; katalog berikutnya tetap hanya dikirim setelah
     Tutup Buku. Restore/instal ulang `O&A` membuat kunci baru -> setiap `C&W`
     wajib dipasangkan ulang (rotasi kunci terencana, bukan bug).

#### 6. Hapus permanen staf/perangkat DB Utama - SELESAI (skema v006, 24 Des 2026)
- Sebelumnya aksi hanya mencabut (`revoked_at`) dan menghapus petugas lokal
  `C&W`; baris `staff_users`/`paired_devices` di DB Utama tidak pernah dihapus.
- Hard delete tidak mungkin tanpa perubahan skema: `staging_events`,
  `batch_closings`, `applied_events`, `sales`, dsb. merujuk kedua tabel dengan
  `ON DELETE RESTRICT`.
- **Implementasi v006 (`lib/core/db/migrations/v006_soft_delete.dart`):**
  - `deleted_at` di `staff_users` dan `paired_devices`, diisi sekali
    (`NULL` -> nilai) dan dikunci trigger; `DELETE` fisik ditolak trigger.
  - `staff_users`: `name` unik hanya untuk baris hidup
    (`idx_staff_users_live_name`), wajib `is_active = 0` setelah dihapus,
    sehingga nama boleh dipakai staf baru tetapi UUID lama tetap di riwayat.
  - `paired_devices`: `device_code` **tetap unik global** (termasuk baris
    terhapus) agar kode lama di riwayat tidak ambigu; hapus hanya boleh setelah
    dicabut atau untuk undangan yang belum pernah terpasang.
  - Layanan: `StaffDirectoryService.deleteStaff`, `PairingDevice` ->
    `deletePairingDevice`, `AuditService.deleteDevice`. Staf yang sedang
    bertugas dan Pemilik aktif terakhir tidak bisa dihapus; semua kueri
    staf/perangkat hidup menyaring `deleted_at IS NULL`.
  - UI: tombol **Hapus** di Kelola Staf (konfirmasi) dan di baris perangkat
    tercabut pada Menu Audit (konfirmasi kredensial perangkat/admin).

#### 7. Kunci tanda tangan instalasi `O&A` untuk paket katalog balik (keputusan 25 Des 2026)
- **Masalah:** `sealCatalogPacket` menandatangani dengan kunci perangkat
  Ed25519, tetapi `O&A` tidak punya kunci perangkat (seed hanya di `C&W`),
  sehingga `C&W` tidak bisa memverifikasi paket katalog balik.
- **Opsi yang ditimbang:** (A) kunci `O&A` sendiri per instalasi; (B) turunkan
  kunci dari `pairing_secret` lewat HKDF; (C) amplop katalog tanpa tanda
  tangan. **Dipilih A** karena memberi identitas per instalasi `O&A` yang
  menjadi fondasi fase LAN/cloud berikutnya; B hanya identitas per pasangan
  dan C menghapus bukti keaslian.
- **Konsekuensi yang diterima:** seed `O&A` disimpan di
  `flutter_secure_storage` dengan kunci terpisah dari seed perangkat `C&W`.
  Restore/instal ulang `O&A` (atau pembersihan penyimpanan aman) membuat kunci
  baru, jadi setiap `C&W` wajib dipasangkan ulang. Ini **rotasi kunci
  terencana**, bukan bug; sidik jari kunci tampil di Pengaturan -> Info Sistem
  dan teks batasnya menjelaskan hal ini.
- **Bentuk paket:** amplop `PSREV01` **tidak berubah**. Header diisi identitas
  perangkat `C&W` penerima agar paket untuk perangkat lain ditolak; isi
  dienkripsi `pairing_secret` perangkat itu; tanda tangan memakai kunci
  instalasi `O&A`. Verifikasi memakai `owner_sign_public_key` yang tersimpan
  saat pairing. Tidak ada perubahan skema maupun `format_version`.

### Keputusan terkunci Q1–Q8 (ADR `0006` diterima sebagian, 23 Des 2026)

| Q | Keputusan |
|---|---|
| Q1 | Satu perangkat C&W boleh gantian 2 peran (beda akun); **2 berkas DB temp terpisah** |
| Q2 | 3 jalur bertahap: berkas `.enc` manual (SAF/`file_selector` yang ada) → LAN lokal → cloud |
| Q3 | **Ed25519 asimetris**: privat di perangkat, publik di `paired_devices`; tersedia di `cryptography ^2.9.0` (pure Dart, tanpa dependensi baru) |
| Q4 | **Dikunci 23 Des 2026: KDF PIN `C&W` 25.000 iterasi** (`kCwPinPbkdf2Iterations`); ukur Infinix Hot 40i: 25k = 949 ms, 50k = 1.900 ms, 100k = 3.803 ms; pita diterima 500–2.000 ms; durasi sesi perangkat diatur Admin/Pemilik |
| Q5 | Void kasir dengan PIN kasir + **konfirmasi admin saat closing** di Menu Audit (mengubah `rules.md` §9) |
| Q6 | Fase 1 fondasi: `sale`, `purchase` (barang baru = satu event), `void_sale`; adjustment/transfer skema siap, aturan bertahap |
| Q7 | Pasca closing terkonfirmasi + audit: `pending_events`/lines **dihapus**, `catalog` tetap, `sent_events` ringan tetap |
| Q8 | `auth_meta.json` v2 multi-slot diterima; `PRAGMA rekey` dipisah dari ganti kredensial; RBAC boleh diubah |

## ✅ Bagian 8.5 - Struk Gambar PNG untuk WhatsApp (24 Des 2026)

Status: **selesai di branch `feat/finishing-pre-v1.0` pada versi
`0.16.0-alpha+16` (keputusan pemilik 24 Des 2026).**

- **Alur `O&A`:** setelah pembayaran, dialog struk punya tombol **Gambar** ->
  pratinjau PNG -> **Bagikan** membuka lembar berbagi sistem, lalu pilih
  WhatsApp. Tombol lama **Kirim via WhatsApp** (`wa.me`) dan **Salin struk**
  tetap ada sebagai cadangan bila gambar gagal dibuat atau dibagikan.
- **Alur `C&W`:** dialog struk kasir punya tombol **Gambar struk** dengan alur
  pratinjau yang sama. Berkas temp belum menyimpan nama toko/nomor HP/catatan
  kaki, jadi templat `C&W` baru memuat invoice, kasir, item, total, dibayar,
  dan kembalian; penyempurnaan menunggu profil toko di berkas temp/undangan.
- **Templat:** digambar di kanvas 600 satuan logis (PNG selebar 1200 px, latar
  putih, aksen ungu) agar sama di Android dan Windows; memuat judul toko,
  invoice, kasir, item (nama, qty x harga, jumlah), total/dibayar/kembalian,
  catatan kaki, dan "Terima kasih". Hanya data pelanggan; stok minus, biaya,
  dan ID internal tidak pernah masuk. Tata letak terpusat di
  `receipt_image.dart` agar mudah diperjelas (logo, QR, ESC/POS) nanti.
- **Berkas:** `lib/features/pos/receipt_image.dart` (templat + PNG),
  `receipt_image_share.dart` (berkas sementara `posarus-struk` + `share_plus`),
  `receipt_image_preview.dart` (dialog pratinjau/bagi). Dipakai
  `receipt_dialog.dart` (`O&A`) dan `cw_pos_screen.dart` (`C&W`).
- **Dependensi baru:** `share_plus ^13.3.1` (plugin resmi
  `fluttercommunity.dev`, memakai kanal resmi plugin; tanpa kode native
  proyek). `path_provider` sudah ada.
- **Versi (keputusan pemilik 24 Des 2026):** `0.15.0-alpha+15` ->
  **`0.16.0-alpha+16`** karena fitur baru + dependensi inti; `pubspec.yaml`,
  `kAppVersion`, README, dan tes info sistem disinkronkan.
- **Tes:** `test/features/receipt_image_test.dart` (nama berkas + PNG 1200 px
  dengan tinggi mengikuti item), `test/features/receipt_dialog_test.dart`
  (pratinjau -> bagikan, gagal render), dan tes `C&W` diperbarui.
  `flutter analyze` bersih; suite penuh 755/756 lolos dengan satu flake lama
  `test/crypto/auth_meta_test.dart` (14/14 saat dijalankan sendiri).
- **Build 24 Des 2026 (dari working tree versi `0.16.0-alpha+16`):**
  - Windows `owner` dan `cw`: **berhasil** (`share_plus` ikut terkompilasi);
    `ProductVersion`/`FileVersion` `0.16.0-alpha+16`.
  - Android arm64 `owner` dan `cw`: **berhasil**; `versionName
    0.16.0-alpha`, `versionCode 2016`; APK owner 31.672.609 byte, cw
    29.627.657 byte. Build `cw` sempat gagal karena Gradle daemon kehabisan
    RAM (mesin 15,4 GB, `-Xmx8G`); berhasil setelah daemon dihentikan dan
    diulang.
  - Artefak: `D:\Posarus-dist\0.16.0-alpha+16\` (`windows-owner`,
    `windows-cw`, dua APK arm64).
- **Sisa/penyempurnaan nanti:** nama toko/nomor HP pada templat `C&W`,
  logo/QR toko, dan ESC/POS Bluetooth/USB bila diperlukan; uji fisik Android
  (memilih WhatsApp dari lembar berbagi) menunggu pemilik.

## ✅ Bagian 8.6 - Polish pra-1.0 & Kustomisasi Struk (24 Des 2026)

Status: **selesai di branch `feat/finishing-pre-v1.0` pada versi
`1.0.0+17` (keputusan pemilik 24 Des 2026), lalu digabung ke `main` dan
dirilis sebagai `1.1.0+18`; uji fisik pemilik 25 Des 2026 lulus.**

- **Butir 1 - glyph sampah `a--` pada struk:** akar masalah karakter
  perkalian versi mojibake di `lib/features/pos/receipt_image.dart`; diganti
  `x` ASCII.
- **Butir 2 - berbagi via WhatsApp:** satu aksi lembar berbagi sistem. Struk
  dirender PNG lalu `shareReceiptData()` membuka share sheet; dialog pratinjau,
  isian nomor, tombol kirim WhatsApp (`wa.me`), dan dependensi `url_launcher`
  dihapus. **Salin struk** tetap ada sebagai cadangan teks.
- **Butir 3 - login peran:** `O&A` langsung ke beranda admin/pemilik tanpa PIN
  (`_ensureAdminOperator` di `lib/main_owner.dart`, dipakai `_stageForSession`
  dan `_buildHome`); peran lain lewat **Ganti Staf** + PIN. `C&W` mengingat
  peran terakhir (`cw_last_role.txt`) dan langsung membuka layar masuk staf;
  tombol kembali mengantar ke pemilih peran (mis. Kasir -> Gudang).
- **Butir 4 - Keystore `C&W` tanpa biometrik:** `kCwKeystoreAndroidOptions` di
  `lib/domain/services/cw_temp_db_service.dart` eksplisit
  `enforceBiometrics: false`/`requireBiometricsPerOperation: false`. Prompt
  kunci layar hanya tersisa pada aksi destruktif (hapus petugas, putuskan
  pairing) lewat `DeviceCredentialGuard`.
- **Butir 5 - umpan balik cadangan:** popup beranimasi
  (`lib/features/backup/backup_feedback_dialog.dart`): awan + panah naik
  berulang saat bekerja, centang hijau saat berhasil, silang + awan merah saat
  gagal. Aplikasi tidak pernah tertutup; pengguna menutup lewat **Tutup**.
- **Butir 6 - PIN `C&W` seragam `O&A`:** isian titik (`PinDotField`) 4-6
  digit, konfirmasi otomatis di 6 digit; pembuatan PIN 6 digit -> ulangi 6
  digit. PIN salah memakai goyangan titik + popup, bukan teks di dasar layar.
- **Butir 7 - galat `C&W` sebagai popup:** galat buka berkas, pairing, impor
  undangan, dan masuk petugas memakai `_showErrorPopup`
  (`cw-error-dialog`); tidak ada lagi pesan galat di ujung daftar yang tidak
  terlihat. Teks penjelas di layar peran/buka berkas/pairing/beranda dipangkas.
- **Kustomisasi struk (permintaan pemilik):** warna aksen dari palet, judul
  struk, serta urutan baris header (nama toko, alamat, HP, tanggal transaksi)
  dan catatan kaki (catatan, HP, email, tautan). Baris nomor struk & kasir
  adalah konten tetap; hanya urutan keduanya yang bisa ditukar dan selalu
  berada di bawah blok identitas toko. Bagian ini hanya tampil untuk
  Admin/Pemilik dan punya pratinjau PNG sebelum simpan.
- **Bantuan:** tombol `?` di kanan atas beranda (`home-help`) membuka
  `help_dialog.dart` berisi panduan singkat sesuai peran.
- **Berkas:** `lib/domain/services/receipt_template.dart` (tipe template,
  palet, default), `lib/features/pos/receipt_image.dart` (tata letak baru),
  `receipt_share.dart` (share sheet), `settings_screen.dart` (kartu Identitas
  Struk + Kustomisasi Struk), `receipt_preview_dialog.dart`,
  `lib/features/common/help_dialog.dart`.
- **Data:** template disimpan sebagai kunci bebas di tabel `settings`; tidak
  ada migrasi skema. `AppSession` memuat template saat buka dan
  `updateReceiptSettings` menyegarkan tampilan tanpa membuka ulang database.
- **Tes:** `test/domain/receipt_template_test.dart`,
  `test/features/receipt_text_test.dart`, `receipt_dialog_test.dart`,
  `cw_receipt_dialog_test.dart`, `settings_screen_test.dart`,
  `home_shell_test.dart`, `backup_screen_test.dart`, `cw_gate_test.dart`,
  `gate_session_flow_test.dart`, `cw_temp_db_service_test.dart`.
  `flutter analyze` bersih.
- **Versi (keputusan pemilik 24 Des 2026):** `0.16.0-alpha+16` ->
  **`1.0.0+17`** (keluar dari alpha setelah butir polish dan kustomisasi
  struk selesai). `pubspec.yaml`, `kAppVersion`, README, dan tes info sistem
  disinkronkan.
- **Build 24 Des 2026 (working tree `1.0.0+17`):** Windows `owner`/`cw` dan
  Android arm64 `owner`/`cw` berhasil; `ProductVersion`/`FileVersion`
  `1.0.0+17`; APK `versionName 1.0.0`, `versionCode 2017`; APK owner
  31.655.942 byte, cw 29.610.178 byte. Artefak:
  `D:\Posarus-dist\1.0.0+17\`.

## ✅ Bagian 8.7 - Polish Beranda, Laci Navigasi & Pemisahan Halaman (24 Des 2026)

Status: **selesai, diuji fisik tanpa masalah, digabung ke `main`, dan
dirilis sebagai tag `v1.1.0` (25 Des 2026).**

- **Butir 1 - beranda langsung admin:** `AppSession.landingStaffId` baru di
  `lib/domain/services/app_bootstrap.dart` membaca staf aktif berperan `admin`
  lebih dulu, dengan cadangan `owner`. `_ensureAdminOperator` di
  `lib/main_owner.dart` memakai nilai itu, jadi login `O&A` mendarat di beranda
  admin. Urutan `adminStaffId` (owner lebih dulu) tidak diubah karena dipakai
  dialog PIN void di `PosService.adminName`.
- **Butir 2 - prompt kredensial hanya saat masuk peran manual:**
  `_openTemp({String? password, bool verifyDevice = false})` di
  `lib/features/cw/cw_gate.dart`; `DeviceCredentialGuard.confirm()` dipanggil
  hanya dari jalur buka berkas manual (`_UnlockScreen.onUnlock`), bukan dari
  buka-otomatis peran terakhir saat aplikasi mulai. Penolakan prompt memunculkan
  popup `cw-unlock-credential-error` dan berkas tidak dibuka. Alur kata sandi
  Windows tidak berubah.
- **Butir 3 - metrik cadangan di beranda:** `HomeMetric.lastBackup` dihapus
  dari daftar metrik owner/admin di `lib/features/dashboard/role_home_config.dart`.
  Kartu **Cadangan Terakhir** mandiri di halaman Backup tetap ada.
- **Butir 4 - header staf 5 detik:** header peran di beranda tampil sekitar 5
  detik lalu mengecil ke atas (`Timer` + `SizeTransition`, kunci
  `home-role-header-reveal`); menu pindah ke laci.
- **Laci navigasi:** `lib/features/auth/home_shell.dart` ditulis ulang memakai
  `Scaffold` + `Drawer` (`home-drawer`), tombol hamburger
  `home-menu-button` di AppBar (tanpa panah kembali). Delapan menu utama
  berisi ikon + nama saja, item aktif ditandai, laci tertutup otomatis setelah
  dipilih. **Ganti Staf** dan **Kunci Toko** pindah ke kaki laci
  (`home-change-staff-button`, `home-lock-button`). Beranda kini ringkasan
  (dashboard) + aksi utama (`home-primary-action`), bukan daftar menu.
- **Butir 5 - halaman dipecah, teks penjelas dipindah ke Bantuan:**
  - Sync: kartu `sync-section-exchange` / `sync-section-devices` /
    `sync-section-session` menuju sub-halaman; batas sesi perangkat hanya ada
    di sini (kartu duplikat di Pengaturan dihapus).
  - Backup: kartu `backup-section-automation` / `backup-section-retention` /
    `backup-section-restore`.
  - Settings: kartu `settings-section-identity` / `settings-section-security` /
    `settings-section-staff` / `settings-section-diagnostics`.
  - Paragraf penjelas dan subjudul menu dihapus; judul, label, status langsung,
    dan tombol aksi tetap. Tombol **Buat Cadangan Sekarang** tidak berubah.
- **Bantuan penuh:** `lib/features/common/help_screen.dart` baru
  (`help-screen`, `help-topic-<id>`, `help-topic-page`) berisi topik
  Ringkasan & Navigasi, Kasir/POS, Produk, Stok & Gudang, Laporan, Audit &
  Tutup Buku, Sinkronisasi, Cadangan, dan Pengaturan; tiap topik berisi langkah,
  blok ikon, dan catatan keamanan (`.enc`, Kunci Toko). Ditampilkan sesuai
  kapabilitas peran. `help_dialog.dart` lama dihapus.
- **Umpan balik cadangan sederhana:** `backup_feedback_dialog.dart` tidak lagi
  memakai `CustomPaint` awan berlapis atau overlay animasi; status memakai
  `CircularProgressIndicator` (`backup-cloud-busy`), `Icons.cloud_done_rounded`
  (`backup-cloud-check`), dan `Icons.cloud_off_rounded` (`backup-cloud-cross`)
  dalam lencana lingkaran biasa. Kunci dialog lama dipertahankan.
- **Perbaikan kecil di Sync:** indikator sibuk dimatikan sebelum popup berkas
  undangan tampil (tidak ada animasi latar di balik dialog); dialog batas sesi
  memakai `TextFormField` sehingga tidak ada `TextEditingController` yang
  dipakai setelah dibuang.
- **Tes:** `home_shell_test.dart` (laci, bantuan, header auto-hide,
  tutup-laci-saat-pilih, tanpa-operator), `cw_gate_test.dart` (tanpa prompt saat
  buka otomatis, prompt saat masuk manual, prompt ditolak menghalangi buka
  berkas; penjaga lolos-otomatis disuntikkan karena plugin perangkat tidak ada
  di tes), `sync_screen_test.dart`, `backup_screen_test.dart`,
  `settings_screen_test.dart` (navigasi sub-halaman), `gate_session_flow_test.dart`
  dan `widget_test.dart` (tombol laci & beranda dashboard).
  `flutter analyze` bersih; seluruh suite lulus kecuali `auth_meta_test.dart`
  yang lewat saat dijalankan sendiri (flaky di bawah beban PBKDF2).
- **Tes KDF tidak lagi flaky:** `test/crypto/auth_meta_test.dart` memakai
  `iterations: 1000` khusus tes perilaku pembungkusan kunci; kontrak produksi
  600.000 iterasi tetap diuji di `kdf_test.dart`. Sebelumnya tes melewati batas
  30 detik saat suite paralel di CPU sibuk.
- **Rilis (keputusan pemilik 25 Des 2026):** merge `--no-ff` ke `main`
  (`7eb7907`), tag `v1.1.0`, dan GitHub Release
  `https://github.com/hahahaifits/posarus/releases/tag/v1.1.0` dengan 3 aset:
  APK owner arm64, APK C&W arm64, dan installer Windows.
- **Installer Windows:** Inno Setup 7 (dipasang per pengguna lewat winget),
  skrip `posarus.iss` + terjemahan Indonesia + ikon disimpan di
  `D:\Posarus-dist\1.1.0+18\installer-src\` (di luar repo app). Satu installer
  dengan pilihan komponen O&A/C&W, pasang per pengguna tanpa admin, shortcut
  Start Menu per aplikasi, uninstaller, UI Bahasa Indonesia. Sudah diuji
  silent install, kelengkapan berkas, dan uninstall bersih. Installer belum
  ditandatangani (SmartScreen: More info -> Run anyway).
- **Versi (keputusan pemilik 24 Des 2026):** `1.0.0+17` -> **`1.1.0+18`**
  karena alur login/beranda berubah. `pubspec.yaml`, `kAppVersion`, README,
  dan tes info sistem disinkronkan.
- **Build 25 Des 2026 (working tree `1.1.0+18`):** Windows `owner`/`cw` dan
  Android arm64 `owner`/`cw` berhasil; `ProductVersion`/`FileVersion`
  `1.1.0+18`; APK `versionName 1.1.0`, `versionCode 2018`; APK owner
  31.721.858 byte, cw 29.610.174 byte. Artefak:
  `D:\Posarus-dist\1.1.0+18\`.
- **Riwayat Git (keputusan pemilik 25 Des 2026):** seluruh riwayat yang
  reachable ditulis ulang untuk membuang trailer `Co-authored-by: Copilot`
  (hanya pesan; tree, penulis, dan tanggal tetap), lalu `main`, branch
  `feat/finishing-pre-v1.0`, dan semua tag di-push paksa. Rilis `v1.1.0`
  tetap ada dan kini menunjuk commit `7eb7907`; referensi hash di dokumen
  disegarkan. Cadangan pra-tulis-ulang:
  `D:\Posarus-cache\pre-copilot-strip-1.1.0.bundle`.
- **Versi `1.1.1+19` (25 Des 2026, perubahan kecil; dirilis sebagai bagian
  `1.2.0+20`):** tombol
  **Kirim Data ke O&A** di beranda `C&W` mengekspor amplop `PSREV01` sebagai
  `<kode>-paket-<tanggal>-Posarus.enc`; teks layar Gudang yang menyebut
  "ekspor lewat O&A" dikoreksi. `pubspec.yaml`, `kAppVersion`, README, dan
  tes info sistem disinkronkan; artefak rilis dibuat setelah pemilik
  menyetujui `1.2.0+20`.
- **Nama berkas ekspor + ganti berkas (25 Des 2026, bagian `1.2.0+20`):**
  semua berkas ekspor manual memakai pola `<kode>-<jenis>-Posarus.<ekstensi>`
  (`undangan`, `balasan`, `paket-<tanggal>`, `katalog-<tanggal>`) lewat
  `lib/domain/services/export_file_names.dart`. Android menulis langsung ke
  `Download/posarus` sebelum dialog SAF, jadi menyimpan ulang nama yang sama
  mengganti berkas lama (dialog SAF menambah ` (1)`); bila folder ditolak
  scoped storage, alur kembali ke dialog. Windows tetap memakai dialog simpan
  dan menimpa berkas yang dipilih. Tes `pairing_file_io_test.dart` menutup
  kedua jalur.
- **Katalog terkini untuk perangkat baru (25 Des 2026, bagian
  `1.2.0+20`):** katalog balik sebelumnya hanya bisa dikirim untuk hari kerja
  `applied` yang memuat transaksi perangkat itu, sehingga `C&W` yang baru
  dipasangkan tidak pernah menerima katalog dan tidak bisa menjual (jalan
  buntu). Menu Audit kini menampilkan **Katalog terkini** saat daftar hari
  kerja kosong: `sealBootstrapCatalogPacketForDevice` menyegel snapshot
  `buildCatalogSnapshot` tanpa `sent_events` dengan tanda tangan `O&A`, dan
  `importCatalogPacket` tetap jalur impor yang sama. Tes domain
  `catalog_sync_test.dart` dan widget `audit_screen_test.dart` menutup kasus
  ini.
- **Zona waktu toko ikut pairing/katalog (25 Des 2026, bagian
  `1.2.0+20`):** berkas temp `C&W` produksi belum pernah menerima
  `store_timezone` (hanya tes yang menyemainya), sehingga setelah katalog
  diimpor pun `businessDateNow()`/`postCwSale` gagal menghitung tanggal kerja
  dan POS tampak kosong. `PSRPAIR1` kini membawa `store_timezone` (opsional)
  dan payload katalog ikut membawanya; `C&W` menulisnya ke `local_settings`
  saat pairing atau katalog diterapkan. Berkas yang terlanjur kosong cukup
  mengimpor ulang **Katalog terkini** (versi sama diterima). Tes pairing dan
  katalog menutup jalur ini sampai penjualan pertama berhasil.

## Backlog Lanjutan (di luar alur aktif Bagian 0–8)

### MVP ringan (rencana Bagian 5 & 7)
- Nomor HP pelanggan baku `628...` (`phone_norm.dart`, kosong wajib `NULL`) +
  kirim struk WhatsApp manual (`wa.me`, boleh sekali jalan tanpa simpan kontak;
  tanpa membocorkan `value_applied`/`cost_known`/ID staf).
  **Skema ✅ 22 Des 2026 (v003):** `normalizePhoneNumber`
  (`lib/core/utils/phone_norm.dart`), `customers.phone` ber-`CHECK` baku
  `628...` (10-15 digit, hanya angka) + indeks unik parsial
  `idx_customers_phone`; migrasi v003 menormalkan data lama (nilai tidak valid
  atau duplikat -> `NULL`, baris `rowid` terkecil dipertahankan).
  **Struk WhatsApp ✅ 22 Des 2026:** tombol **Kirim via WhatsApp** memakai
  `url_launcher ^6.3.3` (`wa.me/<628...>?text=...`) dengan fallback
  **Salin struk** (`Clipboard`); nomor opsional sekali pakai dan tidak disimpan
  ke DB, tautan dibatasi `kMaxWhatsAppUrlLength` (1.900 karakter).
  **Sisa:** UI pelanggan (form + daftar); uji fisik `wa.me` **✅ lulus dan aman**
  22 Des 2026 di Infinix Hot 40i `X6528B` (SDK 33).
- QRIS Mode 1 (offline / EMVCo client-side: ubah Tag `01` `11` -> `12`, sisipkan
  Tag `54` integer rupiah, hitung ulang CRC16-CCITT; wajib validasi CRC16 saat
  simpan `qris_static_payload` di `settings`; konfirmasi tetap manual oleh kasir).

### Scan kamera Android (✅ 20 Des 2026)
- **Scan kamera Android:** `mobile_scanner 7.5.1` dengan ML Kit bundled
  (offline, tanpa unduhan Play Services) menambahkan tombol kamera di POS dan
  form produk Android. Barcode yang terbaca masuk ke jalur yang sama dengan
  scanner USB/Enter; Windows tetap memakai kolom teks/USB tanpa tombol kamera.
  Format: EAN-13, EAN-8, UPC-A, UPC-E, Code 128, dan QR. Lembar scanner
  menghentikan dan membuang controller saat ditutup; izin `CAMERA` dan
  `uses-feature` kamera opsional dicatat di manifest.
- **Tes:** `test/features/barcode_scan_test.dart` memakai pemindai palsu untuk
  memastikan hasil scan mengisi keranjang POS dan barcode satuan form produk,
  serta tombol kamera tidak muncul di Windows.
- ✅ **Sederhanakan scan kamera Android** (`0.8.4-alpha+4`, 21 Des 2026):
  mode scan sekali (satu barcode) dihapus dari Kasir; mode yang tersisa adalah
  layar scan default `ContinuousScanScreen` yang dibuka dari **satu** tombol
  kamera `pos-scan-camera` bertooltip `Scan barcode`. Key `pos-scan-continuous`
  dihapus. Rincian ada di bagian **Gelombang 4 `0.8.4-alpha+4`: Sederhanakan
  scan kamera Android** di bawah.

### Polish pra-v0.8 (✅ 20 Des 2026)
- Status 20 Des 2026: **selesai**. `StoreBackupService.createBackup` kini
  memetakan `BackupFormatException` ke `formatInvalid`, sedangkan
  `BackupException` generik (kegagalan snapshot `VACUUM INTO`, paket,
  `auth_meta`, atau penulisan berkas) ke `ioFailed` dengan pesan UI tetap
  tersanitasi; pesan mentah exception tidak lagi diteruskan ke UI maupun log.
  Dua tes baru di `test/features/store_backup_service_test.dart` mengunci
  perilaku ini (termasuk log `backup_fail`/`io_failed` tanpa path/password).
- Temuan sisa (saat itu di luar lingkup polish; kandidat v0.8.x): di
  `executeRestore`, `BackupException`/`BackupWriteException` yang dilempar
  `restoreService.restore` (mis. `writeBytesAtomically`/`replaceFile` gagal)
  bukan turunan `RestoreException`, sehingga jatuh ke `on Object` ->
  `unknown`, bukan `ioFailed`. Pesan yang tampil tetap generik/tersanitasi.
  `_errorCodeForRestore` juga memilih `versionNewer` lewat pencocokan substring
  pesan Indonesia ('lebih baru'/'lebih besar') — rapuh bila teks pesan diubah.
  **✅ Ditutup 20 Des 2026** oleh polish pasca-Bagian 8 (lihat bagian
  `### Polish pasca-Bagian 8`).

### Polish pasca-Bagian 8 (`0.8-alpha`, 4/4 ✅)
- ✅ `executeRestore`: `BackupException`/`BackupWriteException` yang dilempar
  `restoreService.restore` (mis. `writeBytesAtomically`/`replaceFile` gagal)
  kini dipetakan ke `ioFailed` (bukan `on Object` -> `unknown`) dengan pesan
  tetap tersanitasi; log mencatat `restore_fail`/`io_failed` tanpa path,
  password, atau pesan mentah. (20 Des 2026)
- ✅ `_errorCodeForRestore`: pencocokan substring pesan Indonesia
  ('lebih baru'/'lebih besar') diganti penanda terstruktur
  `RestoreVersionNewerException` dari `restore_service.dart`; teks pesan kini
  bebas berubah tanpa mengubah kode log `version_newer`. (20 Des 2026)
- ✅ `kdf_pwd_timing` dicatat juga di alur login `unlockWithPassword`
  (`app_bootstrap.dart`), baik berhasil maupun gagal (`auth_failed`/
  `io_failed`/`unknown`), dengan `duration_ms` integer dan hanya field
  allowlist. (20 Des 2026)
- ✅ **Ukur ulang cold start pada `apk --release` (signed)** — selesai
  **22 Des 2026** di Infinix Hot 40i (`X6528B`, SDK 33), APK release signed
  `arm64-v8a`. Versi build: `0.11.0-alpha+10`
  (`versionName='0.11.0-alpha'`, `versionCode='2010'`), dikonfirmasi lewat
  `adb shell dumpsys package com.posarus.app`. Metode:
  `adb shell am start -W -n com.posarus.app/.MainActivity`, setiap run
  didahului `am force-stop` dan menghasilkan `LaunchState: COLD`:
  - Run 1: `TotalTime: 595 ms`, `WaitTime: 600 ms`
  - Run 2: `TotalTime: 569 ms`, `WaitTime: 575 ms`
  - Run 3: `TotalTime: 526 ms`, `WaitTime: 531 ms`
  - Ringkasan `TotalTime`: rentang 526–595 ms, median 569 ms, rata-rata
    563 ms; `WaitTime`: rentang 531–600 ms, median 575 ms, rata-rata 569 ms.
  Catatan: `am start -W` mengukur *time-to-initial-display*, yaitu sampai
  frame pertama Android tampil (bukan sampai DB siap atau layar login aktif).
  Riwayat: angka ~8 dtk saat ini berasal dari `app-debug.apk` dan bias build
  debug.

### Revisi UI/UX & performa Tahap 2 (✅ 20 Des 2026)
Lingkup: umpan balik PIN/kata sandi yang konsisten, onboarding bertahap,
pemisahan Riwayat dari Kasir, dan pengurangan repaint/rebuild. Tidak ada
perubahan skema, `pubspec.yaml`, `lib/core/`, maupun `lib/domain/backup/`.
- **Widget bersama baru:** `lib/features/common/loading_texts.dart` (teks durasi
  jujur, tanpa angka keras seperti "7 detik"/"di Windows bisa ..."),
  `password_field.dart` (`TextField` + ikon mata `visibility`/
  `visibility_off`), dan `pin_dot_field.dart` (titik PIN tanpa kotak dan tanpa
  ikon mata; `TextField` transparan di belakang titik, status `error` = titik
  merah + getar lalu kosong, status `success` = centang hijau).
- **Setup empat tahap** (`setup_screen.dart`): (1) `Buat Toko Baru` — nama,
  kata sandi, ulangan, zona waktu (isian PIN dihapus dari form), (2)
  `Menyiapkan Toko (Enkripsi)` — layar progres saja, (3)
  `Atur PIN Admin (Opsional)` — `PinDotField` + tombol lewati, menyimpan lewat
  `StoreSettingsService.setAdminPin` lalu centang ~700 ms, (4)
  `Catat Kunci Pemulihan` — kunci + centang + masuk aplikasi. `main.dart`
  meneruskan `onSetPin`/`paths`; `SetupRequest.adminPin` tetap opsional di
  domain tetapi tidak lagi dikirim oleh UI setup.
- **PIN konsisten:** `staff_pin_dialog.dart` memakai titik PIN, centang ~500 ms
  sebelum `Navigator.pop(true)`, PIN salah = getar + titik dikosongkan;
  `settings_screen.dart` mengganti isian PIN dengan `PinDotField` + centang
  setelah tersimpan. Kata sandi di layar masuk, ganti kata sandi, pengaturan,
  dan pemulihan cadangan kini memakai `PasswordField`.
- **Kasir:** tab `Kasir | Riwayat` dihapus; AppBar punya ikon
  `Icons.history_rounded` bertooltip "Riwayat" yang membuka
  `pos_history_screen.dart` (daftar `ListView.separated` dalam
  `RepaintBoundary`, geser satu arah = rincian, arah lain = void untuk status
  `completed` lewat alasan + PIN, ketuk kartu = rincian). Fokus keyboard
  dilepas sebelum pindah halaman, `autofocus` scan dihapus, daftar keranjang
  dan panel pembayaran dibungkus `RepaintBoundary`, dan
  `MediaQuery.viewInsetsOf` disempitkan ke subtree kecil.
- **Performa Pengaturan:** `SettingsController` menyimpan `_schemaVersion` saat
  `load()` sehingga `build()` tidak menyentuh `database.userVersion`; kartu
  memakai `Card(elevation: 0)` + garis tepi tipis dalam `RepaintBoundary`,
  listener global diganti `ListenableBuilder`, `SelectableText` berat
  dikurangi (hanya path ekspor tetap selectable), dan `const` ditambah.
- **Lain-lain:** `UnfocusOnTabChange` hanya menutup keyboard saat indeks tab
  benar-benar berubah; `diagnostic_log_service.dart` memakai `kAppVersion`
  (bukan literal `'0.8.2'`). Tes disesuaikan minimal: `pos_screen_test.dart`
  memakai key ikon riwayat, `setup_screen_test.dart` tidak lagi mengisi PIN di
  form, `settings_screen_test.dart` membaca `Text` (bukan `SelectableText`)
  untuk versi/ID perangkat. Verifikasi terarah: `flutter analyze` bersih dan
  seluruh tes fitur yang disentuh lulus; build/test penuh dikerjakan di Tahap 3
  dan **✅** (lihat catatan Tahap 3 di `## Catatan`).

### Gelombang 1 `0.8-alpha`: input qty, cadangan otomatis, retensi (✅ 20 Des 2026)
Lingkup: tiga fitur pengguna baru tanpa perubahan skema, tanpa paket baru, dan
tanpa menyentuh `lib/core/db/`, `lib/core/crypto/`, `lib/domain/backup/`,
atau `lib/features/common/loading_texts.dart`.
- **Input qty langsung (Kasir):** angka qty di baris keranjang kini tombol yang
  membuka dialog `line-qty-input` (`TextInputType.number` +
  `FilteringTextInputFormatter.digitsOnly`). Isian `0`/kosong menghapus baris
  (sama seperti tombol `-` pada qty 1), isian di atas batas dijepit ke
  `kPosMaxLineQty = 999999`, dan `FocusScope.of(context).unfocus()` dipanggil
  setelah simpan. `PosController.setQty` ikut menjepit qty dan tetap memakai
  jalur `_invalidateDraft()` + `notifyListeners()` sehingga subtotal/kembalian
  dihitung ulang dalam satu perubahan state.
- **Cadangan otomatis:** key `settings` baru `auto_backup_mode`
  (`off|daily|weekly|monthly|custom`, default `off`),
  `auto_backup_custom_days` (1-365), dan `auto_backup_last_run_at` (UTC
  ISO-8601). `StoreBackupService.runAutoBackupIfDue` memeriksa jadwal dari
  `auto_backup_last_run_at` atau `last_backup_at` (jatuh tempo: harian 1 hari,
  mingguan 7, bulanan 30, custom N), membuat paket berawalan `auto_`, lalu
  mencatat `last_backup_at`/`last_backup_file` + `auto_backup_last_run_at`.
  Panggilan dipasang di post-frame `RoleHomeShell.initState` sehingga tidak menahan
  login; kegagalan hanya menjadi `SnackBar` ringan. Log memakai `backup_ok`/
  `backup_fail` dengan `duration_ms` tanpa path/nama toko. UI di
  `backup_screen.dart`: pilihan mode (`Mati`, `Harian`, `Mingguan`, `Bulanan`,
  `Custom`), isian hari custom, dan perkiraan jadwal berikutnya.
- **Retensi cadangan:** key `settings` baru `backup_retention_mode`
  (`off|count|days`), `backup_retention_value` (>= 1), dan penanda
  `backup_retention_authorized`. `StoreBackupService.applyRetention` menolak
  tanpa izin admin, hanya mempertimbangkan `.enc` di folder cadangan aplikasi
  dengan prefiks `posarus_`, `auto_`, atau `pre_restore_`, selalu menyisakan
  minimal satu berkas terbaru plus `last_backup_file`, dan tidak pernah
  menyentuh path manual di luar folder tersebut. Kegagalan hapus dihitung
  (`failedCount`) dan log memakai `retention_ok`/`retention_fail` tanpa path.
  UI menyimpan aturan lewat `showStaffPinDialog` bila PIN sudah diatur, atau
  dialog konfirmasi admin eksplisit bila PIN belum diatur; tombol
  **Jalankan Sekarang** memakai verifikasi yang sama.
- **Tes baru:** `test/features/backup_automation_test.dart` (7: jatuh tempo
  semua mode, awalan `auto_` + pencatatan waktu jalan, tidak jalan saat belum
  jatuh tempo, penolakan retensi tanpa izin admin, retensi `count` hanya
  menghapus `.enc` aplikasi, retensi `days` menyisakan terbaru, satu-satunya
  cadangan tidak dihapus) dan `test/features/pos_screen_test.dart` +4 (qty 25
  -> subtotal `Rp 125.000`, qty 0 menghapus baris, qty di atas batas dijepit
  ke `999999`, non-digit diabaikan).
  `test/features/backup_screen_test.dart` disesuaikan dengan parameter
  `prefix` pada `createBackup`.

### Gelombang 2 `0.8-alpha`: scan beruntun + indikator sisa stok keranjang (✅ 20 Des 2026)
Lingkup: dua fitur kasir tanpa perubahan skema, tanpa paket baru (`mobile_scanner
7.5.1` sudah ada dari fitur scan kamera), dan tanpa menyentuh `lib/core/db/`,
`lib/core/crypto/`, `lib/domain/backup/`, atau `docs/schema_v2.*`.
- **Indikator sisa stok keranjang:** `PosController` menyimpan snapshot
  `products.stock_qty` + nama satuan dasar per `productId` **sekali** saat produk
  masuk keranjang (`addProduct`), lalu membersihkannya saat keranjang dikosongkan
  atau setelah checkout sukses. `PosLineStock` menghitung
  `displayStock = stockQty ~/ conversionFactor` (integer, tanpa `double`) dan
  `requestedBase = Σ(qty × conversionFactor)` untuk SEMUA baris produk yang
  sama, jadi produk yang muncul sebagai `pcs` dan `dus` dihitung gabungan.
  Baris keranjang menampilkan `stok <displayStock>`; bila
  `requestedBase > stockQty` teks menjadi `stok kurang <N> <satuan dasar>`
  berwarna `colorScheme.error` tanpa memblokir checkout (stok minus tetap
  diizinkan sesuai keputusan terkunci). Rebuild hanya membaca state, tidak ada
  query ulang per frame.
- **Mode scan beruntun Android:** layar baru
  `lib/features/pos/continuous_scan_screen.dart` dibuka dari tombol
  `pos-scan-continuous` di samping tombol kamera sekali (keduanya tetap di balik
  guard `defaultTargetPlatform == TargetPlatform.android`). Kamera memakai
  `DetectionSpeed.normal`, `returnImage: false`, format terbatas
  (`kBarcodeScanFormats`: EAN-13/EAN-8/UPC-A/UPC-E/Code 128/QR), tombol senter,
  serta `stop()`/`dispose()` controller saat layar ditutup. Cooldown per
  `rawValue` `kContinuousScanCooldown = 1200 ms` lewat `Map<String, DateTime>`:
  barcode yang sama dalam < 1,2 dtk diabaikan, setelah >= 1,2 dtk menambah
  `qty +1` pada baris yang sama (bukan baris baru). Barcode masuk lewat
  `PosController` + `ProductUnitRow` yang sama dengan scanner USB/Enter, jadi
  `dus` tetap masuk sebagai `dus`.
- **Umpan balik:** sukses = `HapticFeedback.mediumImpact()` + banner
  `Nama × qty | stok N` (atau `stok kurang N <satuan>` berlatar kuning); tidak
  ketemu = `HapticFeedback.heavyImpact()` + banner merah
  `Barcode tidak ditemukan` tanpa menutup kamera. Layar terbelah: kamera +
  bingkai bidik + senter + banner di atas, keranjang ringkas (jumlah item, total
  berjalan, sisa stok per baris) di bawah; angka qty bisa diketuk untuk membuka
  dialog edit yang sama dengan Kasir (`showPosLineQtyDialog`).
- **Refactor kecil:** dialog ubah qty/harga dipindah ke
  `lib/features/pos/pos_cart_dialogs.dart` agar Kasir dan scan beruntun memakai
  satu jalur (kunci `line-qty-input`/`line-price-input` tidak berubah).
- **Tes baru `test/features/`:** `pos_cart_stock_test.dart` (4: kebutuhan
  gabungan pcs+dus -> `stok kurang`, checkout tetap jalan, `floor` per satuan,
  rebuild tidak memicu query barcode berulang) dan `continuous_scan_test.dart`
  (8: cooldown < 1,2 dtk, `qty +1` setelah >= 1,2 dtk, barcode `dus` masuk
  sebagai `dus`, banner merah tanpa menutup layar, `Selesai` menutup + keranjang
  bertahan, ketuk qty membuka dialog, tombol hanya tampil di Android).
- **Verifikasi:** `dart format --output=none --set-exit-if-changed` pada 7 file
  yang dibuat/diubah = **0 changed**; `flutter analyze` = **No issues found!**;
  `flutter test --timeout 120s` = **411/411 lulus**; `flutter build apk
  --debug` = **sukses** 18,8 dtk (`app-debug.apk` 243.904.496 byte).
- **Temuan:** (1) `displayStock` memakai `stockQty ~/ conversionFactor` apa
  adanya, jadi stok minus menampilkan angka negatif (mis. `stok -2`), bukan
  `floor` matematis; sesuai rumus yang diminta dan tetap jelas sebagai
  peringatan. (2) Cooldown berbasis `DateTime` per barcode, bukan
  `noDuplicates`, sehingga barang yang tertahan di depan kamera tetap terhitung
  sekali setiap 1,2 dtk — sesuai spesifikasi. (3) Mode scan beruntun baru diuji
  dengan kamera palsu; uji kamera fisik Android belum dijalankan.

### Gelombang 3 `0.8.3-alpha`: polish UI/UX Windows P0+P1 (✅ 20 Des 2026)
Lingkup: perbaikan alur scanner USB + fokus desktop, tata letak dua panel/lebar
maksimum di layar desktop, dan penyesuaian keyboard. Tanpa perubahan skema,
tanpa paket baru, dan tanpa menyentuh `lib/core/db/`, `lib/core/crypto/`,
`lib/domain/backup/`, `windows/CMakeLists.txt`, atau `windows/runner/*`.
**Versi:** `pubspec.yaml` `0.8.2-alpha+2` -> **`0.8.3-alpha+3`**;
`kAppVersion` -> **`'0.8.3-alpha'`** (tes `settings_screen_test.dart` ikut
diperbarui).

**P0 - scanner USB, fokus, dan keyboard**
- **Auto-add barcode tanpa Enter (Kasir):** `onChanged` kolom `pos-scan`
  memakai debounce `kPosScanAutoAddDelay = 150 ms` (`Timer`, dibatalkan saat
  dispose/Enter/isi dikosongkan). Hanya barcode yang **sama persis** dengan
  `product_units.barcode` yang ditambahkan otomatis; `_exactUnitForBarcode`
  tidak lagi jatuh ke satuan dasar. Setelah cocok: item masuk keranjang, isian
  dikosongkan, saran/error dibersihkan, dan fokus kembali ke kolom scan. Enter
  susulan setelah auto-add tidak menambah qty kedua kali; mengetik nama produk
  tetap hanya menampilkan saran (tidak auto-submit); Enter eksplisit yang gagal
  memilih seluruh teks lalu mengembalikan fokus.
- **Fokus desktop:** di `defaultTargetPlatform` non-Android/iOS, fokus awal
  diminta lewat post-frame dan `_restoreScanFocusSoon()` mengembalikan fokus ke
  `pos-scan` setelah struk ditutup, kembali dari `PosHistoryScreen`, memilih
  satuan, serta menutup dialog qty/harga.
- **`keyboard_dismiss.dart`:** di desktop, klik area kosong **tidak** mencabut
  fokus (kecuali mobile atau `MediaQuery.viewInsetsOf(context).bottom > 0`,
  mis. tablet Windows dengan keyboard layar terbuka).
- **Enter = bayar:** `paid-amount` memakai `TextInputAction.done` +
  `onSubmitted: (_) => _pay()`. Dialog struk: tombol `Selesai` `autofocus`,
  Enter/Esc menutup dialog, lalu fokus balik ke scan.
- **PIN:** `PinDotField.onSubmitted` disambungkan di `staff_pin_dialog.dart`
  (Enter = Setujui), `setup_screen.dart`, dan `settings_screen.dart`
  (Enter = simpan PIN).
- **Kasir dua panel:** `LayoutBuilder` `>= 900` px memakai `Row` panel kiri
  (`Expanded`: scan + saran + keranjang) dan panel kanan tetap 400 px (total,
  uang dibayar, nominal cepat, centang tolak stok kurang, Bayar) tanpa batas
  tinggi 62%; layar sempit tetap satu kolom dengan batas 62% tinggi.
- **Riwayat desktop:** tombol **Rincian** eksplisit (`Icons.receipt_long`,
  tooltip `Rincian`) di samping Void, menu klik kanan kartu (Rincian + Void
  hanya untuk status `completed`), dan `Dismissible` hanya dipasang di
  Android/iOS. Lebar >= 700 px menampilkan rincian sebagai `Dialog` dengan
  `maxWidth: 600` (bukan bottom sheet penuh); daftar dibatasi 980 px.

**P1 - lebar maksimum & tata letak desktop**
- `home_shell.dart`: konten `maxWidth: 980`; >= 900 px keenam menu dua kolom;
  Kunci/Keluar tidak selebar layar.
- `settings_screen.dart`: `maxWidth: 960`; >= 900 px dua kolom (Profil Toko +
  Identitas Struk kiri, Keamanan Admin + Diagnostik kanan), Info Sistem di
  bawah. Dropdown zona waktu memakai `isExpanded: true` agar nama zona panjang
  tidak overflow di kolom sempit.
- `products_screen.dart`: `maxWidth: 980`; desktop memakai tombol
  **Tambah Produk** di AppBar (FAB hanya mobile).
- `product_form_screen.dart`: `maxWidth: 880`; >= 860 px dua kolom (data
  produk | satuan/harga); barcode desktop ber-`helperText`
  `Scan dengan scanner USB atau ketik manual`.
- Stok: Ringkasan `maxWidth: 1000` + kartu dua kolom >= 1000 px; Riwayat
  mutasi `maxWidth: 980`; form restok/koreksi/transfer `maxWidth: 700`; keadaan
  kosong transfer `maxWidth: 520`.
- `reports_screen.dart`: `maxWidth: 1100`; >= 900 px dua kolom (Ringkasan +
  Nilai Persediaan kiri; Harian + Terlaris + Void kanan).
- `backup_screen.dart`: `maxWidth: 980`; kartu Cadangan Otomatis + retensi
  berdampingan dua kolom >= 720 px. Dropdown mode/retensi memakai
  `isExpanded: true` untuk alasan yang sama.
- `restore_from_backup_screen.dart`: `maxWidth: 780`.
- `pin_dot_field.dart`: garis fokus tipis di desktop (opsional, tanpa
  mengubah perilaku sentuh).

**Tes & verifikasi**
- Tes baru (+8) di `test/features/`: `pos_screen_test.dart` +5 (auto-add tanpa
  Enter, Enter susulan tidak menambah qty, nama produk tidak auto-submit,
  dua panel desktop tanpa overflow, fokus kembali ke scan setelah struk),
  `pos_history_screen_test.dart` +2 (tombol Rincian -> dialog <= 600 px tanpa
  `Dismissible` di desktop, klik kanan -> menu Rincian/Void), dan
  `pin_dot_field_test.dart` +1 (Enter memanggil `onSubmitted` di desktop).
- `dart format --output=none --set-exit-if-changed` pada file yang diubah =
  **0 changed**; `flutter analyze` = **No issues found!**;
  `flutter test --timeout 120s` = **419/419 lulus**.
- `flutter build windows --debug` = **sukses 38,2 dtk**;
  `build\windows\x64\runner\Debug\kasir_app.exe` = **1.029.120 byte**,
  total folder `Debug` = **152.088.364 byte (145,0 MB)**.

### Gelombang 4 `0.8.4-alpha+4`: Sederhanakan scan kamera Android (✅ 21 Des 2026)
Lingkup: satu jalur kamera di Kasir, tanpa perubahan skema, tanpa paket baru, dan
tanpa menyentuh `lib/core/db/`, `lib/core/crypto/`, `lib/domain/backup/`,
`windows/`, maupun dependensi `pubspec.yaml`.
**Versi:** `pubspec.yaml` `0.8.3-alpha+3` -> **`0.8.4-alpha+4`**;
`kAppVersion` -> **`'0.8.4-alpha'`** (`settings_screen_test.dart` ikut diperbarui).

- **Kasir (`pos_screen.dart`):** tombol kamera sekali dan `pos-scan-continuous`
  digabung menjadi satu `IconButton` `pos-scan-camera` bertooltip `Scan barcode`
  yang langsung membuka `ContinuousScanScreen`. Guard
  `defaultTargetPlatform == TargetPlatform.android` tetap, jadi Windows tidak
  menampilkan tombol. Parameter injeksi `continuousScanCamera` diganti
  `scanCamera`; `BarcodeScanLauncher`/`scanBarcode` dihapus dari `PosScreen`
  (tetap dipakai `ProductFormScreen`).
- **Layar scan (`continuous_scan_screen.dart`):** judul AppBar `Scan Beruntun`
  -> `Scan barcode`; komentar/doc ikut dirapikan. Perilaku tetap: cooldown
  `kContinuousScanCooldown` 1.200 ms per barcode, banner sukses/kuning/gagal,
  indikator stok ringan, senter, edit qty, dan keluar lewat `Selesai`.
- **Lembar scan satuan tetap ada:** `barcode_scan_sheet.dart` tidak dihapus
  karena `product_form_screen.dart` masih memakai `showBarcodeScanSheet` untuk
  mengisi `unit-barcode-*`; `kBarcodeScanFormats` dipakai bersama lembar itu dan
  `MobileScannerContinuousCamera`.
- **Tes:** `test/features/_support.dart` menambah `FakeContinuousScanCamera`
  (dipakai ulang `barcode_scan_test.dart` + `continuous_scan_test.dart`).
  `barcode_scan_test.dart` menguji Kasir Android hanya punya satu tombol kamera
  `Scan barcode` yang langsung membuka layar scan, barcode masuk keranjang, lalu
  `Selesai` kembali dengan keranjang utuh; form produk tetap mengisi barcode
  satuan; Windows tanpa tombol kamera. `continuous_scan_test.dart` dan
  `pos_screen_test.dart` menyesuaikan key/parameter serta menegaskan key
  `pos-scan-continuous` tidak ada lagi. Tes cooldown, qty +1, banner merah,
  dialog qty, dan Windows tanpa tombol tetap lulus.
- **Verifikasi:** `dart format --output=none --set-exit-if-changed` pada 10 file
  yang dibuat/diubah = **0 changed**; `flutter analyze` = **No issues found!**;
  `flutter test --timeout 120s` = **420/420 lulus**; `flutter build apk
  --debug` = **sukses 70,1 dtk**.
- **Artefak APK:** `build\app\outputs\flutter-apk\app-debug.apk`,
  **195.338.444 byte (186,29 MB)**; `aapt dump badging` (build-tools 36.0.0)
  menunjukkan `versionCode='4'` dan `versionName='0.8.4-alpha'`.
- **Temuan:** uji kamera fisik Android untuk jalur tunggal ini belum dijalankan;
  cakupan tes memakai kamera palsu. Cooldown tetap berbasis `DateTime` per
  barcode (bukan `noDuplicates`) sesuai perilaku sebelumnya.

### P2 `0.8.5-alpha+5`: identitas & native Windows (✅ 21 Des 2026)
Lingkup: nama biner Windows menjadi `posarus.exe`, metadata versi produksi,
ukuran minimum jendela, dan posisi awal jendela. Tanpa perubahan skema, tanpa
paket baru, tanpa `MethodChannel`/NDK kustom, dan tanpa menyentuh
`lib/core/db/`, `lib/core/crypto/`, `lib/domain/backup/`, maupun `android/`.
**Versi:** `pubspec.yaml` `0.8.4-alpha+4` -> **`0.8.5-alpha+5`**;
`kAppVersion` -> **`'0.8.5-alpha'`** (`settings_screen_test.dart` ikut diperbarui).

- **Rename biner:** `windows/CMakeLists.txt` `project(kasir_app ...)` ->
  `project(posarus ...)` dan `set(BINARY_NAME "kasir_app")` ->
  `set(BINARY_NAME "posarus")`.
- **Metadata `Runner.rc`:** `OriginalFilename` -> `posarus.exe`, `CompanyName`
  `com.example` -> `posarus`, `LegalCopyright` -> `Copyright (C) 2026 posarus.
  All rights reserved.`. `FileDescription`, `InternalName`, dan `ProductName`
  tetap `posarus`.
- **Temuan `app_icon.ico`:** `windows/runner/resources/app_icon.ico` masih ikon
  bawaan Flutter (logo Flutter biru; SHA-256
  `C098D3FC85CACFF98B8E69811B48E9F0D852FCEE278132D794411D978869CBF8`,
  33.772 byte, 10 entri 16-256 px) dan belum pernah diganti sejak commit awal
  `b65678e`. **Tidak ditimpa** sesuai instruksi; ikon `posarus` perlu dibuat
  terpisah sebelum rilis.
- **Temuan ikon Android (21 Des 2026, audit pra-`0.9.0`):** kelima
  `ic_launcher.png` di
  `android/app/src/main/res/mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/` masih
  identik byte-per-byte dengan template Flutter (logo Flutter), jadi APK pilot
  akan tampil dengan ikon bawaan. Belum ada ikon `posarus`; pembuatannya
  disatukan dengan `app_icon.ico` sebelum rilis.
- **Ukuran minimum jendela (`win32_window.cpp`):** `WM_GETMINMAXINFO` baru
  menetapkan `ptMinTrackSize` **1024x640** piksel logis, dikalikan skala DPI
  monitor tempat jendela berada (`FlutterDesktopGetDpiForMonitor`) dan dijepit
  ke area kerja monitor agar jendela tetap muat di layar kecil (mis. 1366x768
  skala 125%).
- **Posisi awal jendela (`main.cpp`):** ukuran default 1280x720 diklem ke area
  kerja monitor utama (dalam piksel logis), lalu jendela dipusatkan; `origin`
  tidak lagi hardcoded `10, 10`. `runner.exe.manifest` (PerMonitorV2) tidak
  disentuh.
- **Verifikasi:** `dart format --output=none --set-exit-if-changed` pada 2 file
  `.dart` yang diubah = **Formatted 2 files (0 changed)**; `flutter analyze` =
  **No issues found!** (47,1 dtk); `flutter test
  test/features/settings_screen_test.dart --timeout 120s` = **7/7 lulus**;
  `flutter test --timeout 120s` = **420/420 lulus**. Grep `lib/`, `windows/`,
  dan `test/` tidak menyisakan literal `'0.8.4-alpha'`.
- **Build & artefak:** `flutter build windows --debug` = **sukses 61,7 dtk**
  (build bersih) dan **12,1 dtk** (rebuild inkremental setelah perapian kode);
  `build\windows\x64\runner\Debug\posarus.exe` = **1.032.192 byte**,
  dimodifikasi 21 Des 2026 07.37, total folder `Debug` =
  **151.919.540 byte (144,9 MB)**. `(Get-Item ...).VersionInfo`:
  `FileVersion`/`ProductVersion` `0.8.5-alpha+5`, `ProductName`/`CompanyName`/
  `FileDescription`/`InternalName` `posarus`, `OriginalFilename` `posarus.exe`,
  `LegalCopyright` `Copyright (C) 2026 posarus. All rights reserved.`.
- **Uji jendela (smoke, DPI 96):** jendela awal **1280x720 di (320,180)**
  (tepat tengah area kerja 1920x1080) dan `SetWindowPos` ke 400x300 berakhir di
  **1024x640**, jadi ukuran minimum bekerja.
- **Catatan build:** setelah `BINARY_NAME` berubah, folder `build\windows` lama
  masih menyimpan cache CMake target `kasir_app` sehingga `flutter build
  windows` gagal (`No target "kasir_app"`). Solusinya menghapus `build\windows`
  (artefak build, bukan sumber) lalu build ulang; tidak ada perubahan sumber
  tambahan. Artefak lama `kasir_app.exe`/`kasir_app.pdb` ikut terhapus bersama
  folder tersebut.
- **Referensi nama lama:** tidak ada `kasir_app.exe` tersisa di
  `windows/CMakeLists.txt`, `Runner.rc`, maupun build output
  (`Get-ChildItem -Recurse windows` tanpa kecocokan `kasir_app` selain nama
  folder proyek `C:\src\kasir_app` di
  `windows\flutter\ephemeral\generated_config.cmake`). Nama paket Flutter
  `name: kasir_app` di `pubspec.yaml` sengaja tidak diubah dan tidak
  memengaruhi nama biner.
- Tidak ada `git add`/`git commit`/`git push`.

### PR `schema_v3`: kategori produk bertingkat (belum dikerjakan)
- Form produk masih memakai kategori datar (satu `TextField`), karena skema v2
  hanya punya `products.category TEXT`. Kebutuhan dropdown induk ->
  sub-kategori (mis. `Minuman` -> `Kopi`) dicatat sebagai PR `schema_v3`:
  tambah `product_categories` (`id`, `parent_id` self-FK, `name`, `sort_order`,
  `is_active`) atau kolom `products.category_id`, migrasi bernomor, backfill
  dari teks `products.category`, sesuaikan query/laporan, lalu ganti isian
  kategori menjadi pemilih dua tingkat. Tidak ada perubahan skema pada
  gelombang revisi UI/UX di bawah.

### Revisi katalog + batch restok + struk `C&W` (permintaan pemilik 25 Des 2026, selesai di repo)
- **Katalog mandiri:** menu **Katalog** menjadi entri utama `HomeShell` untuk
  kedua peran `C&W`; isi dikelompokkan per kategori (kategori kosong ->
  "Tanpa kategori") dan bisa dicari lewat nama, kategori, atau barcode. Daftar
  katalog dilepas dari layar Kasir/Gudang.
- **Gudang `C&W`:** halaman awal kini menampilkan **barang yang masuk di batch
  saat ini** plus riwayat batch sampai sinkron/paket katalog berikutnya; satu
  baris per batch dengan rincian yang bisa dibuka. Pola riwayat batch yang sama
  dipakai layar Kasir `C&W`.
- **Restok multi-baris:** `O&A` dan `C&W` mewajibkan pemasok/penitip sebelum
  barang boleh ditambahkan, lalu mendukung satu batch berisi banyak barang
  (qty, harga, catatan per baris, total batch). Skema v007 (`suppliers`,
  `purchases`, `purchase_items`) menjadi dokumen batch resmi; `purchases.id`
  = `stock_movements.ref_id` sekaligus kunci idempotensi.
- **`O&A`:** metode bayar POS menjadi **tunai/QRIS/transfer** (non-tunai
  dianggap uang pas dan kolom dibayar disembunyikan).
- **Struk `C&W` = `O&A`:** paket katalog membawa blok `store` (identitas toko +
  judul/aksen/urutan field/catatan kaki), lalu `CwPosFacade` mengekspos
  `storeName`, `receiptIdentity`, `receiptTemplate`. Urutan gambar struk:
  judul -> identitas toko -> nomor struk/kasir -> item -> total -> catatan
  kaki. Tidak ada lagi baris "Terima kasih sudah berbelanja." otomatis, jadi
  catatan kaki kosong tidak menghasilkan baris apa pun. Bagian header dan
  catatan kaki di Pengaturan dipisah `Divider` + label "Tambah baris ..."
  agar baris yang dihapus tidak tampak berpindah bagian.
- **Barcode usul barang baru:** dialog "Usul barang baru" di Gudang `C&W`
  punya isian barcode + tombol kamera (pemindai yang sama dengan POS).
- **Verifikasi:** `flutter analyze` = **No issues found!**; `flutter test` =
  **817/817 lulus** (worktree bersih di `4189ccb`). Uji baru: paket katalog
  membawa identitas toko + tampilan struk, catatan kaki kosong tidak menambah
  baris, katalog `C&W`, batch restok `O&A`/`C&W`, QRIS/transfer POS. Bukti
  alur: masuk dengan kata sandi pemilik `1234rewq` + PIN `111111` pada
  **salinan** data toko asli, lalu render struk `01A2-261222-0007` (judul ->
  nama toko -> tanggal -> nomor struk/kasir -> item -> total/dibayar/kembalian,
  tanpa catatan kaki karena kosong); berkas PNG ada di folder temp sesi dan
  tidak ikut repo.
- **Rilis uji `1.3.0+21` (disetujui pemilik 25 Des 2026):** versi naik dari
  `1.2.0+20`; APK release arm64 owner (`31.852.934` byte) dan cw
  (`29.873.314` byte) ber-`versionCode 2021` sudah dipasang ke perangkat
  pemilik (Infinix X6528B) dan kedua aplikasi terbuka normal. Migrasi v006 ->
  v007 berjalan sekali saat data asli pertama dibuka; backup otomatis tetap
  dibuat aplikasi.
- **Belum:** uji alur penuh di perangkat oleh pemilik, lalu tag + rilis GitHub
  `v1.3` dan artefak `D:\Posarus-dist\1.3.0+21\` setelah lulus uji.

### Batch permintaan pemilik 26 Des 2026 (8 butir, lulus uji pemilik)
- **Uang cepat `C&W`:** tombol **Uang Pas**, **Rp 20.000**, **Rp 50.000**, dan
  **Rp 100.000** mengisi kolom dibayar. Mode Uang Pas menulis ulang nominal
  setiap isi keranjang berubah (tambah/qty/hapus) supaya kembalian tetap nol;
  nominal cepat lain, ganti metode bayar, bayar, dan kosongkan keranjang
  membatalkan mode itu.
- **Tanpa ikon segarkan di `C&W`:** ikon segarkan dihapus dari layar Katalog,
  Kasir, Gudang, dan Riwayat. Data tetap dimuat ulang otomatis saat layar
  dibuka atau berubah.
- **Riwayat `C&W` setara `O&A`:** tata letak kartu, halaman **Rincian**,
  tombol **Salin Struk** dan **Bagikan Struk**, status Void, serta paginasi 50
  baris (Sebelumnya/nomor/berikutnya) mengikuti layar Riwayat `O&A`.
- **Pairing dua halaman:** undangan `O&A` dipisah menjadi halaman 1
  perangkat+staf (hanya **Batal** dan **Lanjut**) dan halaman 2 PIN pairing
  terbuka (**Batal**, **Sebelumnya**, **Buat undangan**); isian halaman 1
  dipertahankan. `C&W` dibalik: pilih berkas undangan dulu, lalu popup
  konfirmasi berisi PIN terbuka.
- **Centang PIN baru `C&W`:** centang sukses hanya muncul pada isian konfirmasi
  saat sudah 6 digit dan sama persis dengan PIN baru; isian PIN pertama tidak
  menampilkan centang sukses. Ikon tombol **Simpan PIN** ikut berubah.
- **Dropdown Supplier/Kategori:** `DynamicChoiceField` bersama menampilkan
  dropdown saat data tersimpan sudah ada, tombol **+** untuk menambah entri
  baru yang langsung terpilih, dan tetap `TextField` biasa saat daftar kosong.
  Dipakai di form produk (`O&A`), restok (`O&A`), serta pemasok dan kategori
  barang baru di Gudang `C&W`.
- **Android terkunci potret:** `android:screenOrientation="portrait"` pada
  `MainActivity`; Windows tidak berubah.
- **Halaman Audit `O&A`:** kelompok lipat tertutup untuk **Gudang** (Barang
  Baru, Barang Masuk per Supplier, Penyesuaian/Transfer) dan **Kasir**
  (Tanggal lalu Jam/Shift). UUID perangkat/gudang/staf/void diganti kode
  perangkat, nama gudang/staf, dan nomor invoice; label teknis menjadi
  Penjualan/Restok/Menunggu Tinjauan; setiap kelompok memuat 5 baris dulu
  dengan tombol **Muat lagi**.
- **Verifikasi:** `flutter analyze` = **No issues found!**; `flutter test` =
  **834/834 lulus**. Tes baru: uang cepat + Uang Pas ikut keranjang, riwayat
  `C&W` (rincian/salin/paginasi), centang PIN baru, pairing dua halaman,
  dropdown Supplier/Kategori, dan kelompok Audit (nama menggantikan UUID,
  Muat lagi per kelompok).
- **Rilis `1.4.0+22` (disetujui dan lulus uji pemilik 26 Des 2026):**
  perubahan alur pengguna (pairing dua halaman, halaman Audit baru, riwayat
  `C&W`) termasuk perubahan besar, jadi angka titik ke-2 naik dan build number
  naik. `pubspec.yaml`, `kAppVersion`, tes info sistem, dan README
  disinkronkan. Artefak di `D:\Posarus-dist\1.4.0+22\`:
  `android\posarus-owner-1.4.0+22-arm64.apk`,
  `android\posarus-cw-1.4.0+22-arm64.apk`, `windows-owner\`, `windows-cw\`,
  `README.md`, dan `README-uji.md`. APK `versionName` `1.4.0`, `versionCode`
  `2022`, Windows `ProductVersion` `1.4.0+22`; kedua APK dipasang lewat
  `adb install -r` dan terpasang di perangkat pemilik. Tag `v1.4` menunjuk
  commit `6bffa9c`, dan rilis GitHub
  `https://github.com/hahahaifits/posarus/releases/tag/v1.4` sudah memuat
  aset kedua APK arm64 serta `posarus-windows-1.4.0+22.zip`.

### Fitur pendamping di rilis 1.4.0+22
- **Harga beli opsional:** `product_units.buy_price` (skema v008) diisi di
  form produk, baris restok, dan penyesuaian stok; boleh kosong bila modalnya
  belum diketahui. Restok juga mencatat `purchase_items.sell_price` per baris
  supaya harga jual yang dipakai saat itu tersimpan.
- **Draf restok tahan tutup:** `restock_draft_meta` + `restock_draft_lines`
  menyimpan pemasok, gudang, dan baris yang sedang diisi (debounce 300 ms);
  form memulihkannya saat dibuka dan menghapusnya setelah simpan sukses atau
  tombol **Kosongkan draf**.
- **Tampilan struk lanjutan:** Pengaturan menyimpan logo, urutan blok,
  keluarga dan ukuran huruf, tebal/miring, perataan, gaya garis, serta jarak
  antar bagian; struk gambar PNG dan struk teks memakai setelan yang sama.
- **Riwayat penjualan `O&A`:** 50 baris per halaman dengan navigasi nomor
  halaman, ditambah halaman rincian, **Salin Struk**, dan **Bagikan Struk**.
  Tata letak ini menjadi acuan riwayat `C&W` di butir 3.
- **Cari barcode di penyesuaian stok:** kolom barcode dan tombol kamera
  memilih produk dari barcode satuan mana pun.

### Tindak lanjut uji pemilik pasca-1.4.0+22 (26 Des 2026, rilis 1.4.1+23)
- **Umpan balik kustomisasi struk:** halaman bagian Pengaturan dibuka sebagai
  rute terpisah, jadi `setState` layar induk tidak membangun ulang isinya.
  Draf kini memakai `ValueNotifier` (`_sectionRevision`) yang dipicu setiap
  perubahan, sehingga pilihan perataan, huruf, tebal/miring, warna aksen,
  logo, slider ukuran/jarak, dan tombol urutan langsung terlihat berubah.
  Kartu juga menampilkan penanda **Ada perubahan yang belum disimpan** saat
  draf berbeda dari template tersimpan.
- **Perataan hanya untuk header:** `_advancedItems` dan `_advancedFooter` tidak
  lagi memakai perataan template. Baris `qty x harga` tetap rata kiri dan
  catatan kaki tetap di tengah, sementara identitas toko mengikuti pilihan.
  Label di Pengaturan menjadi **Perataan header (identitas toko)** dengan
  keterangan bahwa baris barang dan catatan kaki tetap.
- **Batalkan batch Gudang `C&W`:** tombol **Batalkan batch** di bawah tombol
  simpan menghapus semua barang yang belum disimpan setelah dialog konfirmasi
  (jumlah barang disebut, pemasok tetap terisi) dan tidak menulis peristiwa
  apa pun. Tombol hapus per baris diberi keterangan **Batalkan barang ini**.
- **Verifikasi:** `flutter analyze` = **No issues found!**; `flutter test` =
  **836/836 lulus** (2 tes baru: perubahan draf struk langsung terlihat, dan
  pembatalan batch termasuk konfirmasi serta nol peristiwa `pending_events`).
- **Rilis `1.4.1+23` (disetujui pemilik 26 Des 2026):** perubahan minor, jadi
  angka titik ke-3 naik dan build number naik. `pubspec.yaml`, `kAppVersion`,
  tes info sistem, dan README disinkronkan. Artefak di
  `D:\Posarus-dist\1.4.1+23\`: `android\posarus-owner-1.4.1+23-arm64.apk`,
  `android\posarus-cw-1.4.1+23-arm64.apk`, `windows-owner\`, `windows-cw\`,
  `posarus-windows-1.4.1+23.zip`, `README.md`, dan `README-uji.md`. Kedua APK
  dipasang lewat `adb install -r` dan terpasang di perangkat pemilik
  (`versionCode` 2023, `versionName` 1.4.1); Windows `ProductVersion`
  `1.4.1+23`. Tag `v1.4.1` menunjuk commit `bd88fb4`, dan rilis GitHub
  `https://github.com/hahahaifits/posarus/releases/tag/v1.4.1` sudah memuat
  ketiga aset dengan SHA-256 yang cocok dengan berkas lokal (owner
  `CB522F75...725650DC`, cw `39466F38...C6A38F24`, zip
  `06ADCB29...6926ADC7`).

### Pasca-v1.0
- **Bagian 8.5 - SELESAI 24 Des 2026 (dikerjakan sebelum v1.0):** Cetak struk
  gambar **PNG** (template yang bisa diperjelas nanti) untuk dibagikan ke
  WhatsApp di Android; lihat bagian
  `## ✅ Bagian 8.5 - Struk Gambar PNG untuk WhatsApp`.
- **Tata letak struk (permintaan pemilik 25 Des 2026) - sebagian selesai:**
  susunan gambar struk kini **judul -> identitas toko -> nomor struk/kasir ->
  item -> total -> catatan kaki**, dan catatan kaki kosong tidak lagi memakai
  baris "Terima kasih sudah berbelanja." otomatis. Yang **belum**: nomor
  register. Nomor itu adalah id sambungan (junction) antara id transaksi dan id
  kasir; jangan menampilkan UUID internal mentah ke pelanggan, jadi perlu
  format nomor pendek yang disepakati dulu. Struk teks WhatsApp, templat
  `receipt_template.dart`, dan gambar `receipt_image.dart` wajib tetap sinkron
  dan tetap tanpa harga beli/modal.
- **Cetak struk ESC/POS di PC (Windows) - setelah v1.0 (keputusan pemilik
  24 Des 2026):** sambungkan printer thermal lewat USB/Bluetooth dan cetak
  struk langsung dari aplikasi Windows. Jangan dikerjakan sebelum rilis v1.0
  selesai. Versi Android tetap memakai berbagi PNG.
- **Bagian 9 — DIBATALKAN (keputusan pemilik 24 Des 2026):** Sistem
  hutang/kasbon tidak dikerjakan.
- **Bagian 10+ (Fase Premium / Managed Service), setelah v1.0 rilis:** Cloud Sync
  Zero-Knowledge, AI siap pakai, dan QRIS Mode 2 (Payment Gateway + webhook
  auto-confirm).

### Keputusan pemilik pasca-spike Buka Cepat (22 Des 2026) — sudah ditindaklanjuti
- **Blocker build Windows (✅ teratasi 22 Des 2026):** `flutter_secure_storage_windows 4.2.2` membuat
  `flutter build windows --release` gagal `error C1083: Cannot open include file: 'atlstr.h'`
  karena VS 2022 BuildTools `14.44.35207` belum memasang komponen **C++ ATL** (`atlmfc`).
  Dua opsi keputusan pemilik: (a) pasang `C++ ATL for latest v143 build tools` lewat
  Visual Studio Installer, atau (b) sediakan stub Dart-only Windows lewat
  `dependency_overrides`. Blocker ini sudah teratasi setelah komponen C++ ATL
  dipasang (lihat bagian Blocker C++ ATL Windows), dan branch spike sudah
  merge ke `main` (`333cb7f`).
- **Perbandingan uji fisik Infinix X6528B:** baseline pure Dart release (`0.9.0-alpha`)
  `12.669 ms` PIN / `12.839 ms` password (responsif namun lambat); Opsi B
  (`cryptography_flutter`, spike `spike/kdf-cryptography-flutter`) 5/5 vektor paritas
  non-kosong `OK`, native `3.512 ms` tetapi **UI freeze** (`UI tick 1`); Opsi C
  (`os_keystore` terpisah, spike ini) `29 ms`, `47 ms`, `21 ms` tanpa PBKDF2
  (`vault_unlock_timing`, median `29 ms`).
- **Sudah disetujui dan dikerjakan 22 Des 2026 (`23048e1`):** revisi `docs/architecture.md`,
  `docs/rules.md`, `docs/adr/0003-auth-dek-and-backup-format.md`, dan
  `docs/threat_model.md` untuk memisahkan vault harian dari `auth_meta.json` +
  pengikatan autentikasi biometrik/kunci layar di Android Keystore; serta keputusan
  paket prompt biometrik OS apabila `flutter_secure_storage 11.2.0` tidak menyediakannya
  (audit 11.2.0 menunjukkan dukungan bawaan `AndroidOptions.biometric` + `BiometricPrompt`,
  jadi saat ini tidak perlu dependensi baru).
- **Kesiapan fase berikutnya (RBAC & 4 halaman beranda awal):** 1 halaman verifikasi
  awal dirutekan ke 4 halaman beranda sesuai peran (Owner, Admin, Gudang, Kasir);
  penegakan izin di lapisan layanan (RBAC). Pada ponsel kasir bersama, Buka Cepat
  biometrik dibatasi hanya untuk Owner/Admin.

## Keputusan terkunci
- `sqlite3` `^3.9.3` dengan `hooks: user_defines: sqlite3: source: sqlcipher`
  di `pubspec.yaml`. **JANGAN** pakai `sqlcipher4` (tidak dikenal 3.9.3 dan
  melempar `ArgumentError`). `sqlcipher_flutter_libs` (EOL, tanpa kode) sudah
  dihapus. Sebelum mengubah `pubspec.yaml` terkait `sqlite3`, **wajib cek versi
  dan `doc/hook.md` lebih dulu, lalu usulkan dan tunggu konfirmasi pemilik**.
- Jangan pakai `sqlcipher_library_windows`.
- Snapshot backup: `VACUUM INTO ?`. Cadangan: `sqlcipher_export()` + salin
  `PRAGMA snap.user_version` manual (ekspor tidak menyalin `user_version`,
  terbaca 0). `VACUUM INTO` gagal jika file tujuan sudah ada. `journal_mode = WAL`
  tersimpan di header DB; snapshot berdiri sendiri tanpa file `-wal`.
- Uang dan qty = `INTEGER` (rupiah utuh, satuan terkecil). Dilarang `REAL`.
- Helper pembulatan tunggal (integer 64-bit native, bukan web; **dilarang
  `assert`** karena hilang di build release):
```dart
int divRoundHalfUp(int a, int b) {
  if (a < 0 || b <= 0) throw ArgumentError('divRoundHalfUp: a>=0 dan b>0');
  return (a + b ~/ 2) ~/ b;
}
```
- Aturan nilai persediaan (`stock_value` global per produk; invarian
  `qty <= 0 => stock_value = 0`, nilai tidak pernah negatif):
  - Beli saat stok awal `>= 0`: tambah `total_bayar` (tanpa pembagian).
  - Beli saat stok awal `< 0`: tambah `0` jika `stok_akhir <= 0`, atau
    `divRoundHalfUp(stok_akhir * total_bayar, qty_beli)` jika `stok_akhir > 0`.
  - Jual normal (`qty_jual < qty_stok`): modal =
    `divRoundHalfUp(stock_value * qty_jual, qty_stok)`.
  - Jual habis atau jual nyebrang nol (dari `qty_stok > 0` ke `<= 0`): potong
    seluruh sisa `stock_value` (tanpa pembagian).
  - Jual saat `qty` awal `<= 0`: nilai tetap `0` (modal unit pakai modal terakhir
    atau `cost_known = 0`).
- Void: mutasi cermin - `qty_delta` dan `value_delta` dinegasikan tepat dari
  mutasi penjualan asli (`value_applied` dikembalikan persis).
- `docs/schema_v2.sql` = sumber utama skema DB yang dijalankan di tes;
  `docs/schema_v2.md` wajib selaras dengan `.sql`.
- **v007 (disetujui pemilik 25 Des 2026):** tabel `suppliers`, `purchases`, dan
  `purchase_items` menjadi dokumen resmi batch restok; `purchases.id` = ref id
  `stock_movements` dan kunci idempotensi. Pemasok wajib per batch. Trigger
  append-only menolak `UPDATE`/`DELETE` pada dokumen dan baris pembelian.
  `staging_events` menyimpan snapshot `supplier_name` untuk replay `C&W`.
  Data historis pra-v007 tidak diisi ulang.

**Keputusan terkunci lama (tetap berlaku):**
- **3 aturan besi:** (1) stok dan `stock_value` = `SUM(qty_delta)` /
  `SUM(value_delta)` di buku besar, kolom di tabel master hanya cache turunan;
  (2) setiap peristiwa = satu DB transaction yang menulis dokumen, mutasi, dan
  cache sekaligus; (3) koreksi lewat mutasi baru (void/opname/rusak/transfer
  balik), tidak pernah mengedit atau menghapus baris lama.
- `stock_movements` append-only: trigger menolak `UPDATE` dan `DELETE`
  (`RAISE(ABORT, 'append-only')`).
- Stok minus diizinkan dengan peringatan kecil ("tolak jika stok kurang"
  opsional, default mati).
- `warehouse_id` NOT NULL di mutasi dan transaksi; satu gudang default dibuat
  saat setup; `qty` per gudang dari mutasi, `stock_value` global per produk.
- Transfer: draft tidak menyentuh stok; completed menulis `transfer_out` +
  `transfer_in` (`ref_id` sama) dalam satu transaksi; tidak bisa dibatalkan
  (koreksi via transfer balik); asal != tujuan, qty > 0.
- Void: kasir mengajukan, **PIN admin** menyetujui di tempat, `approved_by`
  tercatat di `transactions` dan `audit_log`.
- Produk dinonaktifkan (`is_active = 0`). Hapus permanen hanya jika belum ada
  mutasi dan item transaksi.
- Barcode hanya di `product_units` (`UNIQUE`); indeks unik parsial hanya satu
  `is_base_unit = 1` per produk dengan `conversion_factor = 1`.
- ID UUIDv7. Invoice `{kode perangkat}-{yymmdd zona toko}-{urutan}` (UNIQUE).
  Waktu disimpan UTC ISO-8601, zona toko di `settings`.
- `PRAGMA` per koneksi, urutan: `key` (raw hex), `foreign_keys = ON`,
  `journal_mode = WAL`.
- Backup: snapshot konsisten (bukan salin file mentah), manifest, restore lewat
  file sementara + `PRAGMA integrity_check`, backup DB lama otomatis sebelum swap.

## Temuan (diisi saat bekerja)
- ~~**⛔ `flutter run -d windows` terblokir** (gerbang tertunda)~~ **✅ SELESAI
  (19 Des 2026):** Visual Studio + workload "Desktop development with C++" sudah
  terpasang; `flutter run -d windows` sukses dengan build debug 11,4 dtk dan
  `spike/android_main.dart` jalan di Windows. Varian pure Dart (`dart run`) tetap
  lolos seperti sebelumnya.
- ~~**⛔ Uji 1d Android terblokir** (gerbang tertunda)~~ **✅ SELESAI (19 Des
  2026):** perangkat nyata Infinix X6528B terdeteksi (`adb`), SDK Platform 35 +
  NDK 28.2.13676358 terpasang; build APK debug 323,7 dtk sukses dan
  `flutter run -d android -t spike/android_main.dart` jalan sampai layar
  menampilkan `LULUS: SQLCipher aktif, semua gate lolos.` (`exitCode = 0`).
- **Log `hmac check failed` (bukan bug):** 4x kemunculan di log Windows maupun
  Android berasal dari tes negatif kunci salah yang memang diharapkan; hasil
  akhirnya tetap `LULUS`.
- **Risiko build Android (tidak terjadi):** `android/app/build.gradle.kts` punya
  blok `kotlin {}` sementara `plugins {}` hanya menerapkan
  `com.android.application` + `dev.flutter.flutter-gradle-plugin` (tanpa
  `org.jetbrains.kotlin.android`), dan `android/gradle.properties` memuat
  `android.builtInKotlin=false`. Build APK debug 19 Des 2026 tetap sukses
  (323,7 dtk), jadi risiko ini tidak terwujud; tetap periksa lebih dulu kalau
  build Android gagal di kemudian hari.
- `android/local.properties` (di-ignore, tidak di-track) kini berisi
  `flutter.sdk` + `sdk.dir` (`D:\Android\Sdk`) dan status build terakhir;
  setelah rebuild APK Tahap 2 (21 Des 2026 08.05) nilainya
  `flutter.versionName=0.8.5-alpha`, `flutter.versionCode=5` (sebelumnya
  `0.8.4-alpha`/`4`).
- `lib/domain/queries/` sudah diputuskan dan didefinisikan di
  `docs/architecture.md` sebagai lapisan query **read-only** antara
  `features/` dan `core/db/` (fitur tidak impor `core/db/` langsung).
- ~~`README.md` memiliki perubahan lama sebelum sesi Bagian 1 (jangan ikut
  di-commit bersama pekerjaan Bagian 1).~~ **Selesai 21 Des 2026 (Tahap 2):**
  penanda konflik merge Git dihapus dan teks template diganti ringkasan
  `posarus`.
- ~~`lib/main.dart` masih template Flutter (demo counter) dan `lib/` berisi 27
  file stub 0 byte.~~ **Historis (awal Bagian 1);** kini `lib/main.dart` berisi
  alur nyata dan tidak ada lagi file stub 0 byte (`lib/app.dart` dihapus pada
  Tahap 2, 21 Des 2026).
- **Temuan Bagian 3 (perlu keputusan sebelum Bagian 5):**
  `transactions.customer_id REFERENCES customers(id) ON DELETE SET NULL` secara
  efektif tidak bisa dieksekusi bila customer masih dirujuk transaksi: action
  `SET NULL` adalah UPDATE internal yang ditolak
  `trg_transactions_only_void` (`SQLITE_CONSTRAINT_TRIGGER`, 1811). Menghapus
  customer hanya aman bila belum pernah dipakai transaksi. Skema tidak diubah
  (keputusan terkunci); tes hanya memverifikasi deklarasi FK + hapus customer
  tanpa rujukan.
- Catatan tes: pelanggaran FK `ON DELETE RESTRICT` di SQLite 3.50.4 dilaporkan
  dengan extended code `1811` (`SQLITE_CONSTRAINT_TRIGGER`), bukan `787`;
  INSERT anak tanpa induk tetap `787`. Tes mencocokkan pesan
  "FOREIGN KEY constraint failed" agar tidak rapuh terhadap kode extended.
- **Batas zeroing Bagian 4:** buffer `Uint8List` sementara yang dapat dijangkau
  kode sudah dibersihkan di `finally`, tetapi Dart `String` untuk password,
  PIN, dan recovery key bersifat immutable sehingga tidak dapat di-zeroize.
  Salinan yang mungkin dibuat GC serta buffer internal `SecretKey`/paket kripto
  juga di luar kendali; buffer kunci hasil tetap menjadi tanggung jawab pemanggil.
- **AAD antar-slot:** tidak ada format serialisasi baru yang dibutuhkan. AAD
  AES-GCM sudah mengikat minimal `schema_version` dan nama slot, sehingga menukar
  ciphertext admin/recovery membuat autentikasi gagal.
- **Durasi KDF:** sekitar 7,0-7,2 detik per PBKDF2 600k pada Windows sesi ini;
  pemakaian background isolate wajib dipertahankan untuk UI. Durasi Android perlu
  diukur pada perangkat nyata saat gerbang Android tersedia.
- **Parameter PIN belum disimpan:** `PinService.createPin` & `verifyPin` masih
  memakai default PBKDF2 600.000 iterasi (~7 detik di laptop); tinjau ulang saat
  benchmark Android (1d-android) dan pertimbangkan simpan jumlah iterasi di
  `PinRecord` bila parameter diubah nanti.
- **Batas atas iterasi KDF:** `KdfParams.fromJson` belum memiliki batas atas
  `kdf_iterations` (baru validasi `< 1`).
- **Temuan Bagian 5:**
  - Skema tidak punya tabel `purchases`/`purchase_items` (keputusan terkunci).
    Idempotensi pembelian memakai `purchase_ref_id` (UUIDv7) + salinan payload
    JSON kanonik di `audit_log` (`event_type`/`entity_type` = `purchase`,
    `entity_id` = ref id). Tidak ada FK ke dokumen; perubahan format JSON kanonik
    di masa depan harus tetap kompatibel atau lewat versi baru.
  - Tidak ada cache qty per gudang. Qty gudang dihitung `SUM(qty_delta)` dari
    `stock_movements` (indeks `(product_id, warehouse_id, created_at)` sudah ada);
    transfer completed tidak mengubah cache global produk karena qty global tetap.
  - `invoice_gen` hanya mendukung offset tetap (WIB/WITA/WIT, `UTC`/`GMT`, offset
    numerik). Zona IANA penuh/DST tidak didukung; nilai `store_timezone` tak
    dikenal melempar `ArgumentError` dari `StoreOffset.parse` (bukan
    `DomainException`), dan urutan invoice disimpan global tanpa reset harian.
  - Void memvalidasi `approved_by` sebagai admin aktif di `staff_users`, tetapi
    verifikasi PIN admin tetap tanggung jawab lapisan auth/UI (domain tidak
    menerima PIN). Void kedua dan payload idempoten yang berbeda ditolak.
  - Jual dengan stok minus default diizinkan (hasil membawa `stockShortage`);
    penolakan stok kurang hanya aktif bila `rejectIfInsufficientStock` diisi.
  - Semua penjumlahan/perkalian uang-qty memakai helper checked 64-bit; overflow
    melempar `IntegerOverflowException` (tanpa `assert`).
  - Patch audit Bagian 5: idempotensi adjustment/opening mencari payload lewat
    `instr(audit_log.details, '"ref_id":"<uuid>"')`; UUIDv7 tidak mengandung
    karakter escape JSON sehingga fragmen aman, tetapi query ini tidak memakai
    indeks `entity_id` untuk ref non-produk.
  - Replay penjualan membandingkan payload mentah permintaan dengan
    `transaction_items`/header tanpa membaca ulang `conversion_factor`; nilai
    `stock_shortage` diambil dari `audit_log`. Invoice eksplisit hanya menaikkan
    `last_invoice_seq` bila cocok format allocator (`kode-yymmdd-4digit`);
    tabrakan invoice eksplisit dipetakan ke `InvoiceConflictException`.
  - **Format alat:** `dart format --set-exit-if-changed lib/core/utils lib/domain/services lib/domain/queries test/domain test/utils` exit 0 (28 file, 0 changed). Cakupan ini tidak menyentuh `lib/domain/backup/` yang berada di luar bagian aktif.
  - **Catatan non-blokir verifikasi akhir:**
    - Duplikasi rumus qty negatif di `post_adjustment.dart:150-170` (belum memanggil helper `applySaleCost`).
    - `service_support.dart:updateProductCache` hanya menjaga `qty <= 0 => stock_value = 0`; guard `cost_known = 0 => stock_value = 0` hanya ada di `costing.dart`.
    - Opening `totalValue = 0` menulis `last_cost = 0` sementara `cost_known` bisa tetap `1`.
    - Transfer duplikat menolak retry identik (`post_transfer.dart:111`) — UI Bagian 7 perlu menanganinya sebagai "sudah tercatat".
    - Keputusan Opsi A untuk void non-LIFO: ditolak dengan `VoidInvariantConflictException` tanpa mengubah `value_applied`.
- **Temuan Bagian 6:**
  - **Penempatan SQL:** aturan proyek menyebut SQL hanya di `lib/core/db/`
    (atau `lib/domain/queries/`), tetapi `docs/architecture.md` §8.1-8.2
    menugaskan `VACUUM INTO ?`, `PRAGMA wal_checkpoint(TRUNCATE)`,
    `PRAGMA integrity_check`, `PRAGMA foreign_key_check`, dan hitung transaksi
    ke lapisan `domain/backup`. SQL tersebut dikumpulkan di
    `lib/domain/backup/backup_io.dart` tanpa mengubah `core/db/`.
  - **Format paket `.enc`:** header plaintext `magic "PSRBAK01"` + versi
    kontainer (1 byte) + panjang header uint32 BE + header JSON
    (`format`, `format_version`, `key_derivation`, `key_info`, `auth_meta`).
    Body = `nonce(12) ‖ ciphertext ‖ tag(16)` AES-256-GCM. Kunci paket =
    HKDF-SHA256(IKM = DEK, info `posarus/backup/package/v1`); AAD mengikat
    label kunci + seluruh byte header. Payload terenkripsi =
    `uint32 manifestLen ‖ manifest JSON ‖ snapshot`.
  - **Header sengaja plaintext:** `auth_meta` harus terbaca sebelum dekripsi
    agar password dapat membuka slot `admin`; isinya hanya pembungkus DEK
    (salt/iterasi/nonce/ciphertext) tanpa password, DEK, atau data pelanggan.
  - **Batas alokasi:** `headerLen` dan `manifestLen` dibatasi 1 MiB sebelum
    alokasi buffer sehingga file corrupt tidak memicu OOM.
  - **Snapshot & WAL:** backup memakai `VACUUM INTO ?` selama koneksi sumber
    tetap terbuka; tes membandingkan dengan salinan file `.db` mentah dan
    membuktikan snapshot memuat transaksi terbaru yang masih di WAL.
  - **Swap DB:** pemanggil wajib menutup koneksi DB aktif lebih dulu. Saat
    swap, sidecar `-wal`/`-shm`/`-journal` lama dipindahkan ke basis rollback
    unik agar WAL lama tidak ter-replay di atas snapshot baru; rename memakai
    nama stage/rollback unik (tidak menimpa file yang sudah ada di Windows) dan
    file `.enc`/`auth_meta.json` ditulis dengan `flush: true`.
  - **Rollback:** bila rename/verifikasi akhir gagal, DB + auth_meta + sidecar
    lama dikembalikan; verifikasi akhir membuka ulang DB hasil swap dan
    menjalankan `integrity_check`, audit cache stok, serta `foreign_key_check`.
  - **Kompatibilitas skema:** restore menolak `manifest.user_version` yang
    lebih besar dari `currentSchemaVersion` (cegah downgrade); nilai yang lebih
    kecil diterima apa adanya dan verifikasi hanya mencocokkan manifest.
  - **Kunci DB lama:** auto-backup DB lama memakai `activeDbDekHex` bila
    diberikan; bila hanya `packagePassword`, kunci lama di-unwrap dari
    `auth_meta.json` aktif. Restore melalui `packageDekHex` tanpa
    `activeDbDekHex` memakai DEK paket (hanya benar bila DEK lama sama).
  - **Batas keamanan:** `String` password/DEK hex tidak dapat di-zeroize karena
    immutable; buffer `Uint8List` yang dapat dijangkau sudah dibersihkan di
    `finally`. Paket `.enc` mengautentikasi isi, tetapi header plaintext dapat
    diubah sebelum ditolak AEAD/manifest (gagal aman, tanpa swap).
- **Audit lokasi versi `0.9.1-alpha` / `0.9.1-alpha+8` (22 Des 2026,
  sebelum kenaikan versi):**
  - **Status 22 Des 2026:** versi **sudah dinaikkan ke `0.10.0-alpha+9`**
    (`pubspec.yaml` + `kAppVersion '0.10.0-alpha'` + tes terkait). Lokasi di
    bawah adalah keadaan saat audit, sebelum kenaikan. `README.md` tidak
    diubah pada sesi ini (dikelola pemilik di GitHub) dan riwayat versi lama
    di dokumen tetap dipertahankan.
  - Sumber versi aplikasi: `pubspec.yaml:19`
    (`version: 0.9.1-alpha+8`) dan
    `lib/domain/services/app_bootstrap.dart:38`
    (`kAppVersion = '0.9.1-alpha'`).
  - Tes yang mengunci versi: `test/features/settings_screen_test.dart:540`
    (nama tes) dan `:556` (ekspektasi `'0.9.1-alpha'`), serta
    `test/features/backup_export_saver_test.dart:33`
    (`appVersion: '0.9.1-alpha'`).
  - Metadata build lokal (di-ignore, bukan sumber): `android/local.properties:4`
    (`flutter.versionName=0.9.1-alpha`).
  - Dokumen pengguna: `README.md:3` (badge `0.9.1--alpha%2B8`),
    `README.md:12` (`Current version: 0.9.1-alpha+8`),
    `docs/architecture.md:173` (basis `0.9.1-alpha+8`), dan
    `docs/threat_model.md:5` (rilis `0.9.1`).
  - Contoh aturan (bukan versi aplikasi aktif): `docs/rules.md:393` dan
    `docs/rules.md:396`, serta `AGENTS.md:37` dan `AGENTS.md:40`.
  - Riwayat: beberapa bagian `docs/PROGRESS.md` (bagian ✅ `0.9.1-alpha+8`,
    Catatan 22 Des 2026, dan bagian ekspor `.enc` baru).
  Saat kenaikan versi disetujui pemilik, sinkronkan semua lokasi di atas.

## Catatan
- 19 Desember 2026: Bagian 1 ditutup. `spike/sqlcipher_check.dart` dijadikan
  runner bersama (`runSqlCipherSpike({Directory? baseDir})` -> `SpikeResult`
  berisi log + `exitCode`, tanpa `exit()` di dalamnya); `spike/android_main.dart`
  ditambahkan sebagai entry point Flutter tipis untuk 1d. Legacy `PROGRESS.md`
  di root dihapus dan isinya dipindah ke file ini (UTF-8, di-track Git).
- Bagian 2 dimulai: dokumen. Belum ada kode `lib/` yang ditulis.
- 19 Desember 2026: draf Bagian 2 ditulis: `docs/architecture.md`,
  `docs/rules.md`, `docs/schema_v2.sql`, `docs/schema_v2.md`,
  `docs/acceptance_tests.md`. `docs/schema_v2.sql` diverifikasi lewat skrip Dart
  sementara + `package:sqlite3` di DB in-memory: DDL PASS,
  `PRAGMA foreign_key_check` kosong, `PRAGMA integrity_check = ok`, trigger
  append-only menolak `UPDATE`/`DELETE`, dua unit dasar, barcode duplikat, dan
  transfer asal=tujuan ditolak. Skrip sementara sudah dihapus.
- 19 Desember 2026: **Bagian 2 ditutup** setelah audit Kimi K3.1 Pro diterapkan.
  Patch: `products` `CHECK (stock_qty > 0 OR stock_value = 0)`; `stock_movements`
  `CHECK` `ref_id` wajib non-kosong kecuali `opening`; FK
  `stock_transfer_items.transfer_id` -> `ON DELETE RESTRICT`; `transactions`
  `CHECK` `void_reason` non-kosong saat `voided` + GLOB invoice diperketat;
  trigger `trg_transactions_only_void` (kunci `id`, `invoice_number`,
  `warehouse_id`, `customer_id`, `staff_id`, `payment_method`, `total_amount`,
  `paid_amount`, `change_amount`, `created_at`) dan trigger reject
  update/delete untuk transaksi, item, transfer completed, item transfer
  completed, serta `audit_log`. Verifikasi ulang `.tmp_schema_check.dart`
  (in-memory, FK ON): **41/41 PASS**, `foreign_key_check` kosong,
  `integrity_check = ok`; skrip sementara dihapus.
- Risiko jujur yang tercatat: tanpa tabel `purchases`/`purchase_items`
  idempotensi pembelian tidak dijamin DB (ditegakkan di service); `Process.kill`
  hanya simulasi proses berhenti, bukan listrik mati fisik; perkalian/penjumlahan
  uang-qty wajib dicek overflow 64-bit di domain (tanpa `assert`).
  `lib/domain/queries/` didefinisikan di `docs/architecture.md` sebagai lapisan
  query baca. Bagian 2 = ✅, Bagian 3 (`lib/core/db/`) = ▶.
- 19 Desember 2026: implementasi Bagian 3 ditulis (database, DDL v001, migrator,
  rebuild, db_audit, tes `test/db/`). `flutter analyze` bersih dan
  `flutter test test/db` 58/58 lolos. Bagian 3 tetap `▶` menunggu verifikasi
  akhir pemilik; Bagian 4 belum diaktifkan. Temuan SET NULL vs trigger
  imutabilitas dicatat di atas.
- 19 Desember 2026: **Bagian 3 ditutup** setelah patch audit diterapkan.
  Eksekusi `PRAGMA key` kini melempar `DatabaseException` generik tanpa
  exception asli/DEK; pembacaan `cipher_version` yang gagal atau kosong kini
  dinormalisasi ke `SqlCipherUnavailableException`. Ditambahkan tes sanitasi
  pesan error, `flutter analyze` bersih, dan `flutter test test/db` 60/60 lolos.
  Bagian 4 (`lib/core/crypto/`) = ▶; paket `cryptography` belum terpasang dan
  penambahannya wajib menunggu konfirmasi pemilik. Backlog Lanjutan dicatat
  terpisah dari alur aktif Bagian 0-8.
- 19 Desember 2026: Tahap awal Bagian 4 (kerangka + tes vektor uji) ditulis.
  `cryptography: ^2.9.0` ternyata sudah tercantum di `pubspec.yaml`; tidak ada
  perubahan dependensi. Enam file `lib/core/crypto/` berisi API/tipe dan validasi;
  operasi kriptografi inti masih `UnimplementedError`. `test/crypto/` berisi
  79 tes (41 lolos untuk validasi/serialisasi/backoff, 38 gagal
  `UnimplementedError` sesuai tahap kerangka); `flutter analyze` bersih.
  Bagian 4 tetap ▶.
- 19 Desember 2026: implementasi inti Bagian 4 selesai dan seluruh 79 tes crypto
  lulus setelah koreksi IKM yang diizinkan pemilik. API publik/tipe tetap;
  hasil benchmark dan batas keamanan dicatat di Bagian 4/Temuan. Bagian 4 tetap ▶
  dan tidak ada `git add`/`git commit` yang dijalankan.
- 19 Desember 2026: **Bagian 4 ditutup** (✅) setelah verifikasi pemilik; Bagian 5
  (`lib/domain/services/`) ditandai ▶. Tidak ada file kode yang diubah dan tidak
  ada `git add`/`git commit`/`git push` pada langkah penutupan ini.
- 19 Desember 2026: implementasi Bagian 5 ditulis (`core/utils` clock/id/invoice,
  `domain/services` costing + post_*, `domain/queries` read-only) beserta tes.
  `flutter test test/domain test/utils` = **54/54 lulus**; `flutter test` penuh =
  **194/194 lulus**; `flutter analyze` bersih; cek statis bebas `double`/`REAL`,
  `assert(`, `print(`, `debugPrint(`, dan `UnimplementedError`. Bagian 5 tetap ▶
  menunggu verifikasi pemilik; tidak ada `git add`/`git commit`/`git push`.
- 19 Desember 2026: patch audit Bagian 5 diterapkan (K1, S1-S7, R1-R3) dan tes
  wajib ditambahkan. Verifikasi: `flutter analyze` bersih;
  `flutter test test/domain test/utils` = **85/85 lulus**; `flutter test` penuh =
  **225/225 lulus**; cek statis bersih dari `double`/`REAL`, `assert(`, `print(`,
  `debugPrint(`, dan `UnimplementedError`. Status Bagian 5 tetap ▶; tidak ada
  `git add`/`git commit`/`git push`.
- 19 Desember 2026: **Bagian 5 ditutup** (✅) dan Bagian 6 (`lib/domain/backup/`)
  ditandai ▶. Verifikasi akhir: `flutter test test/domain test/utils` = **85/85
  lulus**; `flutter test` penuh = **225/225 lulus**; format
  `dart format --set-exit-if-changed lib/core/utils lib/domain/services lib/domain/queries test/domain test/utils` exit 0 (28 file, 0 changed). Tidak ada file
  kode yang diubah dan tidak ada `git add`/`git commit`/`git push` pada langkah
  penutupan ini.
- 19 Desember 2026: implementasi Bagian 6 ditulis
  (`lib/domain/backup/{backup_errors,backup_manifest,backup_io,backup_package,backup_service,restore_service}.dart`)
  beserta `test/backup/` (17 tes). Verifikasi: format
  `dart format --set-exit-if-changed lib/domain/backup test/backup` exit 0
  (9 file, 0 changed); `flutter analyze` bersih;
  `flutter test test/backup` = **17/17 lulus**; `flutter test` penuh =
  **242/242 lulus**; cek statis bebas `double`/`REAL`, `assert(`, `print(`,
  `debugPrint(`, dan `UnimplementedError`. Bagian 6 tetap ▶ menunggu verifikasi
  pemilik; tidak ada `git add`/`git commit`/`git push`.
- 19 Desember 2026: 2 patch kecil hasil verifikasi read-only Bagian 6 diterapkan
  (status tetap ▶; tidak ada `git add`/`git commit`/`git push`).
  (1) `backup_io.dart:replaceFile` melacak `swapped`/`restored`; file rollback
  hanya dihapus bila swap baru sukses atau rename-balik ke `target` sukses. Bila
  pemulihan gagal, rollback dibiarkan di disk dan exception hanya memuat nama
  berkas rollback (tanpa path lengkap, DEK, atau isi data). Rename dapat
  diinjeksi (`FileRenamer`) agar skenario ini dapat dites.
  (2) `backup_io.dart:moveDbSidecars` menerima `List<String> movedSidecars` milik
  pemanggil dan mencatat tiap suffix tepat setelah `renameSync` sukses;
  `restoreDbSidecars` kini mengembalikan `bool`. `restore_service.dart:_commitSwap`
  memakai satu list tersebut, memulihkan semua suffix yang sudah terlanjur
  dipindah saat pemindahan gagal di tengah, dan tidak menghapus berkas rollback
  (DB/auth/sidecar) di `finally` sebelum pemulihan benar-benar sukses; sidecar
  hanya dipulihkan bila DB lama sudah kembali ke path asli.
  Tes baru `test/backup/backup_io_test.dart` (2): rename-balik gagal ->
  file rollback tetap utuh di disk; pemindahan sidecar gagal di tengah ->
  `-wal` yang sudah dipindah kembali ke lokasi asal tanpa sidecar yatim.
  Verifikasi: `dart format --set-exit-if-changed lib/domain/backup test/backup`
  exit 0 (10 file, 0 changed); `flutter analyze` bersih;
  `flutter test test/backup` = **19/19 lulus**; `flutter test` penuh =
  **244/244 lulus**.
- 19 Desember 2026: **Bagian 6 ditutup** (✅) dan Bagian 7 (`lib/features/` UI)
  ditandai ▶. Verifikasi penutupan: `test/backup/` **20/20 lulus** (termasuk
  cross-header transplant test), 2 patch rollback (`replaceFile` &
  `moveDbSidecars`) terverifikasi, format `dart format --set-exit-if-changed`
  pada `lib/domain/backup test/backup` exit 0. **Gerbang tertunda Bagian 1 saat
  itu masih berlaku:** `1c-app-windows` dan `1d-android` masih ⛔ dan WAJIB ✅
  sebelum UI Bagian 7 dimulai. Tidak ada file kode yang diubah dan tidak ada
  `git add`/`git commit`/`git push` pada langkah penutupan ini.
- 19 Desember 2026: **kedua gerbang tertunda Bagian 1 sudah ✅**, sehingga syarat
  masuk Bagian 7 (`lib/features/` UI) **terpenuhi** dan tidak ada item ⛔ tersisa
  di Bagian 1.
  - `1c-app-windows` ✅: `flutter run -d windows` sukses, build Windows debug
    11,4 dtk, `spike/android_main.dart` jalan.
  - `1d-android` ✅: perangkat Infinix X6528B dengan SDK Platform 35 + NDK
    28.2.13676358; build APK debug 323,7 dtk, `spike/android_main.dart` jalan,
    layar menampilkan `LULUS: SQLCipher aktif, semua gate lolos.` (`exitCode = 0`).
  - 4x log `hmac check failed` pada kedua platform adalah tes negatif (kunci
    salah) yang memang diharapkan, bukan kegagalan.
  - Hanya `docs/PROGRESS.md` yang diubah pada langkah ini; tidak ada file kode
    yang disentuh dan tidak ada `git add`/`git commit`/`git push`.
- 19 Desember 2026: **Gelombang 1 Bagian 7 ditulis**: onboarding setup, auth
  admin, helper PIN staf, dan shell `lib/main.dart`.
  - Facade tipis `lib/domain/services/app_bootstrap.dart` (setup, buka/kunci
    sesi, ganti kata sandi, reset lewat recovery key) dan
    `lib/domain/services/staff_pin_service.dart` (verifikasi PIN + backoff
    atomik) agar `lib/features/` tidak mengimpor `core/db/`.
  - Setup: nama toko, zona waktu (bawaan `+07:00`), kata sandi admin +
    ulangan, PIN admin opsional; membuat DEK baru, membungkus slot `admin`
    dan `recovery` di `auth_meta.json`, migrasi `v001`, satu gudang default,
    settings (`store_name`, `store_timezone`, `device_code`,
    `last_invoice_seq`), lalu menampilkan recovery key sekali dengan
    peringatan dan checkbox sebelum masuk.
  - Auth: masuk kata sandi dengan pesan ramah bila salah, "Lupa kata sandi?"
    lewat recovery key (bungkus ulang DEK yang sama; DB tidak dienkripsi
    ulang), ganti kata sandi, dan "Kunci / Keluar" yang menutup DB serta
    membersihkan DEK dari memori. `widget_test.dart` diubah agar memakai
    `PosarusApp` dengan injeksi folder/pemeriksaan `auth_meta` stub (tanpa
    `path_provider` atau disk asli di fake async).
  - Verifikasi: `dart format --set-exit-if-changed lib/main.dart
    lib/features/setup lib/features/auth test/features test/widget_test.dart`
    exit 0 (13 file, 0 changed); `flutter analyze` bersih;
    `flutter test test/features` = **19/19 lulus**;
    `flutter test --timeout 120s` penuh = **264/264 lulus**.
  - Catatan lingkungan: `flutter test` bawaan (timeout 30 dtk) gagal hanya di
    5 tes `test/crypto/auth_meta_test.dart` karena PBKDF2 600.000 iterasi di
    mesin ini butuh 5,3-9,1 dtk per panggilan (tes 26-51 dtk). Tidak ada
    perubahan `test/crypto/`; tes yang sama lulus dengan `--timeout 120s`.
  - Bagian 7 tetap ▶; gelombang berikutnya: products, pos, stock, reports,
    backup, settings. Tidak ada `git add`/`git commit`/`git push`.
- 20 Desember 2026: **polish ringan pra-v0.8** (tanpa ubah skema dan tanpa
  ubah `pubspec.yaml`) dikerjakan; saat itu Bagian 7 masih ▶.
  - `store_backup_service.dart` menambah `kMaxBackupFileBytes` (128 MiB) dan
    cek `await file.length()` sebelum `readAsBytes()` di `prepareRestore`;
    penolakan memakai pesan tersanitasi + kode `formatInvalid` dan dicatat ke
    log allowlist `restore_fail`/`format_invalid` bila `paths` diberikan
    (`BackupController` meneruskannya). Batas dapat diinjeksi lewat
    `maxBackupFileBytes` untuk tes.
  - `app_bootstrap.dart` memberi `@internal` pada `AppSession.withDekHex()`;
    perilaku `withDekHex()`/`lock()` tidak berubah. `meta` dipakai sebagai
    dependensi transitif Flutter SDK (bukan paket baru), dengan komentar
    `// ignore: depend_on_referenced_packages` dan
    `// ignore: invalid_internal_annotation` (proyek tidak memakai `lib/src/`).
  - Verifikasi: `dart format --output=none --set-exit-if-changed` pada 5 file
    yang disentuh (0 changed); `flutter analyze` = No issues found!;
    `flutter test test/features/store_backup_service_test.dart --timeout 120s`
    = **8/8 lulus**; `flutter test test/features/backup_screen_test.dart`
    dengan `--timeout 120s` = **4/4 lulus** (fake disesuaikan dengan `paths`).
  - Backlog baru: pemetaan kode log `BackupException` I/O di `createBackup`
    masih `formatInvalid` dan perlu diperbaiki sebelum build APK/EXE Bagian 8.
- 20 Desember 2026: **Bagian 7 DITUTUP (✅)**; Bagian 8 (tes integrasi 5
  kriteria + build APK/EXE) ditandai ▶ sesuai aturan transisi bagian.
  - Rekap: Gelombang 1 (setup + auth + shell), Gelombang 2 (`products` + `pos`),
    Gelombang 3 (`stock` + `reports`), dan Gelombang 4 (`backup` + `settings`)
    selesai dan sudah ter-commit (commit terakhir `d753b47`), audit read-only
    Gelombang 4 **SIAP COMMIT**, keenam menu `HomeShell` aktif, dan
    `lib/features/` tetap nol impor `core/db/`.
  - Polish pra-v0.8 ter-commit di commit yang sama: batas baca berkas cadangan
    128 MiB (`kMaxBackupFileBytes` + cek `file.length()` sebelum
    `readAsBytes()` di `prepareRestore`, log `restore_fail`/`format_invalid`)
    dan anotasi `@internal` pada `AppSession.withDekHex()` tanpa mengubah
    perilaku `withDekHex()`/`lock()`.
  - Verifikasi terakhir: `dart format --output=none --set-exit-if-changed` pada
    file yang disentuh (0 changed), `flutter analyze` (No issues found!),
    `flutter test test/features/store_backup_service_test.dart` (**8/8**), dan
    `flutter test test/features/backup_screen_test.dart` (**4/4**). Rekap
    gelombang: `flutter test test/features` = 96/96 dan suite penuh dengan
    `--timeout 120s` = 342/342 (sebelum tes polish; +1 -> 343/343).
  - Backlog `### Polish pra-v0.8` (mapping `BackupException` I/O ke
    `formatInvalid` di `createBackup`) **tetap terbuka**: tidak menahan masuk
    Bagian 8, tetapi wajib ✅ sebelum build APK/EXE.
  - Tidak ada file kode yang diubah pada langkah penutupan ini; tidak ada
    `git add`/`git commit`/`git push`.
- 20 Desember 2026: **Bagian 8 tahap otomatis** (tes integrasi + polish +
  build); saat itu Bagian 8 tetap ▶ karena uji manual perangkat belum
  dijalankan (kini ✅ — lihat catatan penutupan di bawah).
  - `lib/domain/services/store_backup_service.dart`: `createBackup` memisahkan
    `on BackupFormatException` -> `formatInvalid` dari `on BackupException` ->
    `ioFailed`; jalur I/O memakai pesan tetap "Cadangan gagal ditulis. Periksa
    ruang penyimpanan lalu coba lagi." sehingga path/rollback/password tidak
    bocor ke UI atau log. `BackupWriteException` dan `BackupAuditException`
    tetap ditangani lebih dulu seperti sebelumnya.
  - `test/features/store_backup_service_test.dart`: +2 tes memakai fake
    `_ThrowingBackupService`; memastikan `ioFailed` + log
    `backup_fail`/`io_failed` tanpa rahasia, dan `BackupFormatException` tetap
    `formatInvalid` (10/10 lulus untuk berkas ini).
  - `test/integration/one_device_acceptance_test.dart` (baru): 1 tes
    end-to-end Acceptance A+B seperti dirinci di bagian Bagian 8 di atas.
    Jam UTC dapat dimajukan untuk membuktikan batas hari WIB, KDF memakai 20
    iterasi, dan helper `_coreState()` membandingkan tabel inti sebelum backup
    vs sesudah restore. Satu ekspektasi biaya diperbaiki saat penulisan:
    `lastCost` disimpan per satuan dasar (`100.000/24 -> 4.167`), bukan per dus.
  - Verifikasi lengkap: `dart format --output=none --set-exit-if-changed`
    (0 changed), `flutter analyze` (No issues found!), `flutter test
    --timeout 120s` = **346/346 lulus** (342 pra-polish + 1 tes batas ukuran
    + 2 tes mapping + 1 tes integrasi), `dart run spike/sqlcipher_check.dart` =
    **LULUS: 25 pemeriksaan** (4 log `hmac check failed` adalah tes negatif),
    `flutter build windows` = sukses 76,5 dtk, `flutter build apk --debug` =
    sukses 180,2 dtk.
  - Artefak: `build\windows\x64\runner\Release\kasir_app.exe` (90.624 byte;
    total folder Release 32,9 MB, berisi `sqlcipher.dll` 4,64 MB dan
    `flutter_windows.dll` 20,35 MB) serta
    `build\app\outputs\flutter-apk\app-debug.apk` (194.115.668 byte /
    185,12 MB, debug signing bawaan; konfigurasi signing rilis tidak diubah).
  - Temuan sisa didokumentasikan di `### Polish pra-v0.8` (pemetaan
    `executeRestore` untuk `BackupException` I/O -> `unknown`, dan
    `_errorCodeForRestore` yang mencocokkan substring pesan).
  - Tidak ada `git add`/`git commit`/`git push`; tidak ada perubahan pada
    `docs/architecture.md`, `docs/rules.md`, `docs/schema_v2.*`,
    `docs/acceptance_tests.md`, `pubspec.yaml`, `README.md`, `lib/core/db/`,
    `lib/core/crypto/`, `lib/domain/backup/`, `lib/features/`, atau
    `test/crypto/`.
- 20 Desember 2026: **Bagian 8 DITUTUP (✅)** setelah uji manual fisik di
  Android dan Windows dikonfirmasi pemilik.
  - Android (Infinix X6528B, `app-debug.apk` 185,12 MB): cold start ~8 dtk
    (bias debug), login PBKDF2 ~6 dtk, backup 997 ms, pra-restore 286 ms,
    restore 949 ms; ekspor `diagnostics.json` (schema v2) bersih/tersanitasi.
  - Windows (`kasir_app.exe` Release, folder 32,9 MB): cold start < 6 dtk,
    login PBKDF2 ~4 dtk, backup 53 ms, pra-restore 87 ms, restore 286 ms;
    ekspor `diagnostics_20261220014332213.json` (schema v2) bersih/tersanitasi.
  - Skenario manual A+B (mode pesawat, idempotensi double-tap, void/PIN salah,
    restore negatif, header DB non-plain & tanpa `-wal` sisa) semua lolos.
  - Backlog baru `### Polish pasca-Bagian 8 (0.8-alpha)` mencatat 4 item sisa:
    pemetaan `executeRestore` ke `ioFailed`, penggantian pencocokan substring
    `_errorCodeForRestore`, pencatatan `kdf_pwd_timing` di `unlockWithPassword`,
    dan pengukuran ulang cold start di `apk --release` signed sebelum pilot.
  - Tidak ada bagian 9 aktif: seluruh sisa pekerjaan berada di Backlog Lanjutan
    (`MVP ringan`, `Polish pasca-Bagian 8`, `Pasca-v1.0`), jadi tidak ada tanda
    ▶ baru yang dipasang (aturan transisi bagian tidak berlaku untuk Bagian 8
    sebagai bagian terakhir alur 0–8).
  - Hanya `docs/PROGRESS.md` yang diubah; tidak ada file kode yang disentuh dan
    tidak ada `git add`/`git commit`/`git push`.
- 20 Desember 2026: **langkah pasca-Bagian 8** (polish kode + dokumentasi
  fondasi) dikerjakan; tidak ada perubahan skema DB, `pubspec.yaml`, atau
  `lib/features/`.
  - `lib/domain/services/store_backup_service.dart`: `executeRestore` menangkap
    `BackupWriteException` dan `BackupException` dari `restoreService.restore`
    dan memetakannya ke `ioFailed` (log `restore_fail`/`io_failed`, pesan UI
    tetap tersanitasi). `_errorCodeForRestore` kini memakai tipe
    `RestoreVersionNewerException`, bukan substring pesan.
  - `lib/domain/backup/backup_errors.dart` + `restore_service.dart`: penanda
    terstruktur `RestoreVersionNewerException` (membawa
    `packageUserVersion`/`appUserVersion`) dilempar saat `manifest.userVersion`
    lebih besar dari `currentSchemaVersion`.
  - `lib/domain/services/app_bootstrap.dart`: `AppBootstrap` menerima
    `DiagnosticLogService` opsional dan `unlockWithPassword` mencatat
    `kdf_pwd_timing` (durasi integer, `auth_failed`/`io_failed`/`unknown` saat
    gagal) ke log allowlist; kegagalan log tidak menggagalkan login.
  - Tes: `test/features/store_backup_service_test.dart` +4 (BackupWriteException
    -> ioFailed, BackupException -> ioFailed, versi baru lewat tipe, dan
    RestoreException umum bertulisan "lebih baru" tetap `formatInvalid`) ->
    14/14; `test/features/app_bootstrap_test.dart` +1 (login sukses/gagal
    mencatat `kdf_pwd_timing` tanpa rahasia) -> 7/7.
  - Dokumentasi fondasi baru: `docs/adr/0001-local-first-sqlcipher.md`,
    `docs/adr/0002-integer-ledger-and-costing.md`,
    `docs/adr/0003-auth-dek-and-backup-format.md`,
    `docs/adr/0004-idempotency-and-purchase-ledger.md`, dan
    `docs/threat_model.md` (aset, aktor, mitigasi aktif, serta risiko yang
    ditunda seperti `os_keystore` dan kalibrasi KDF PIN).
  - Verifikasi: `dart format --output=none --set-exit-if-changed` pada 6 file
    `.dart` yang diubah = **0 changed**; `flutter analyze` = **No issues
    found!**; `flutter test test/features --timeout 120s` = **104/104 lulus**;
    `flutter test test/backup test/integration --timeout 120s` = **21/21
    lulus** (log `hmac check failed` berasal dari tes negatif kunci salah yang
    memang diharapkan).
  - Sisa terbuka: ukur ulang cold start pada `apk --release` signed sebelum
    pilot 1-3 toko (lihat `### Polish pasca-Bagian 8`). Tidak ada
    `git add`/`git commit`/`git push` pada sesi ini.
- 20 Desember 2026: **gelombang revisi UI/UX pasca-uji fisik** (8 item dari
  `video_testUIUX.mp4`) dikerjakan tanpa perubahan skema, `pubspec.yaml`,
  `lib/core/db/`, `lib/core/crypto/`, maupun `lib/domain/backup/`.
  - A. Splash native Android: `drawable/launch_background.xml` +
    `drawable-v21/launch_background.xml` memakai `@color/launch_background`
    hijau tua (`#FF00695C`, sama dengan seed `main.dart`) + ikon etalase vektor
    `drawable/launch_icon.xml`. `NormalTheme` di `values`/`values-night` juga
    memakai warna itu, jadi tidak ada kilatan putih/logo Flutter.
  - B. Layar awal baru `lib/features/landing/landing_screen.dart`: logo,
    `posarus`, satu kalimat penjelas, tombol **Buat Toko Baru** dan
    **Masuk / Pulihkan dari Cadangan**. Gate `main.dart` menampilkan landing
    saat `auth_meta.json` belum ada; bila sudah ada langsung `AuthScreen`
    dengan tautan `Pulihkan dari cadangan`. Restore tanpa sesi memakai
    `StoreBackupService.executeRestoreWithoutSession` (metode baru) +
    `lib/features/backup/restore_from_backup_screen.dart`; bila DB lama ada,
    kata sandi admin lama wajib agar cadangan pengaman dibuat dulu.
  - C. Setup: judul `Isi data Toko Anda`, tanpa paragraf panjang; urutan nama
    toko -> kata sandi -> ulangi -> PIN opsional -> zona waktu; ikon mata
    terpisah untuk kedua kolom sandi; tombol kembali ke landing.
  - D. `HomeShell`: kartu statis diganti `SnackBar` sekali pakai
    `Aplikasi siap digunakan` (3 detik) yang hanya muncul setelah `onDone`
    pembuatan toko (`_onSetupDone`); masuk biasa, buka kunci, dan restore tidak
    memunculkannya.
  - E. Produk: satuan dasar jadi chip cepat (`pcs`, `unit`, `bks`, `botol`,
    `sachet`, `gram`, `kg`, `ml`, `liter`, `+ Lainnya`); kartu satuan dasar
    tidak lagi menampilkan `1 dus = ? pcs`. Satuan tambahan terisi otomatis
    (`gram` -> `kg` isi 1000, `ml` -> `liter` isi 1000, satuan hitung -> `dus`
    dengan alternatif `pack`/`lusin`/`kodi`/`karung`/ketik manual) dan teks
    bantuan berubah langsung (`1 sar = ... ar` -> `1 sar = 1 ar`, `satuan n`
    bila nama kosong).
  - F. Kasir: daftar + saran produk masuk satu `ListView` di dalam `Expanded`,
    panel pembayaran dibatasi 62% tinggi dan bisa digulir,
    `resizeToAvoidBottomInset: true`, chip nominal dan "Tolak jika stok
    kurang" disembunyikan saat keyboard terbuka. Tidak ada lagi
    `BOTTOM OVERFLOWED`.
  - G. `RupiahInputFormatter` di `lib/features/products/money_format.dart`
    (hanya digit, nol depan dibuang, titik ribuan real-time, kursor wajar);
    dipakai di Kasir (`Uang dibayar`, ubah harga baris), Tambah/Ubah Produk
    (`Harga jual`, `Total modal`), Restok (`Total bayar`), dan Koreksi
    (`Modal per satuan`). Nilai tetap `INTEGER` lewat `parseRupiah`.
  - H. Keyboard ditutup di awal submit (Buat Toko, Masuk, Lupa kata sandi,
    Simpan Produk, Bayar, Simpan Restok/Koreksi/Transfer, simpan Pengaturan,
    Pulihkan), saat berganti tab Kasir<->Riwayat dan tab Stok, serta saat
    dialog struk/PIN/restore ditutup. Helper baru
    `lib/features/common/keyboard_dismiss.dart` (`DismissKeyboard`,
    `UnfocusOnTabChange`) membungkus Scaffold root setup/auth/landing/
    products/pos/stock/settings.
  - Tes baru `test/features/`: `money_format_test.dart` (6),
    `landing_screen_test.dart` (2), `product_form_unit_test.dart` (3), dan
    Kasir tanpa overflow dengan `viewInsets` keyboard (1); `setup_screen_test`
    diperbarui (4, termasuk urutan isian + tombol mata) dan `widget_test.dart`
    menyesuaikan landing. Verifikasi: `dart format --output=none
    --set-exit-if-changed` pada file yang disentuh = **0 changed**,
    `flutter analyze` = **No issues found!**, `flutter test test/features
    --timeout 120s` = **118/118 lulus**, `flutter test test/widget_test.dart`
    = **1/1 lulus**.
  - Kategori bertingkat (induk -> sub-kategori) belum diubah; dicatat sebagai
    PR `schema_v3` di Backlog Lanjutan.
- 20 Desember 2026: **lanjutan revisi UI/UX item 8-11** (versi/nama aplikasi,
  folder ekspor diagnostik, teks verifikasi kata sandi, animasi gembok)
  dikerjakan tanpa perubahan skema, tanpa paket baru, dan tanpa menyentuh
  `lib/core/db/`, `lib/core/crypto/`, maupun `lib/domain/backup/`.
  - Item 8: `pubspec.yaml` menjadi `version: 0.8.2+1`; konstanta
    `kAppVersion = '0.8.2'` di `app_bootstrap.dart` dipakai sebagai default
    `appVersion` Pengaturan, kontroler backup, `StoreBackupService` (manifest
    memakai versi yang sama), dan ekspor diagnostik. Label pengguna menjadi
    `posarus`: `android:label="posarus"`, judul jendela Windows `posarus`,
    `FileDescription`/`InternalName`/`ProductName` `posarus` (nama berkas
    `kasir_app.exe` tetap karena target CMake di luar batas sesi ini), dan
    `MaterialApp.title` `posarus`. Grep `lib/features/` tidak lagi menemukan
    teks `1.0.0`/`kasir_app` yang tampil ke pengguna.
  - Item 9: `DiagnosticLogService.defaultExportDirectory()` mengarah ke
    `/storage/emulated/0/Download/posarus` (Android) dan
    `%USERPROFILE%\Documents\posarus\diagnostics` (Windows), lalu membuat
    folder dengan `create(recursive: true)`. Bila pembuatan/penulisan gagal
    (`IOException`, mis. scoped storage), ekspor dicoba sekali lagi di
    `<folder cadangan>/diagnostics` tanpa crash. Folder ekspor dapat diinjeksi
    lewat konstruktor/parameter `export()` agar tes tetap di folder temp.
    Pengaturan menampilkan **path lengkap berkas hasil return service**
    (`settings-export-path`), teks penjelas singkat, tombol **Salin path**
    (`Clipboard.setData`), dan `SnackBar` "Path disalin ke papan klip.". Isi
    berkas tetap allowlist tersanitasi (diuji tanpa nama toko/password).
  - Item 10: teks loading login menjadi persis `Sedang memverifikasi kata
    sandi. Proses berlangsung sekitar 5 detik.`; `FocusScope.of(context)
    .unfocus()` tetap dipanggil paling awal saat tombol Masuk ditekan (diuji
    lewat `EditableText.focusNode.hasFocus == false`).
  - Item 11: widget baru
    `lib/features/auth/animated_lock_login_transition.dart`
    (`LockLoginState`: `idle`, `loading`, `success`, `failure`) memakai
    `AnimationController` + `TweenSequence`: guncangan horizontal +/-7 px per
    120 ms berulang saat `loading`; `success` mengganti ikon ke
    `lock_open_rounded`, form memudar + mengecil (opacity 1->0, skala 1->0.85,
    280 ms), gembok bergeser ke tengah, jeda 250 ms, lalu memudar 250 ms
    sambil memanggil `onSuccessAnimationComplete`; `failure` menghentikan
    guncangan, mempertahankan `lock_rounded` dengan getar merah sekali
    (280 ms), dan form langsung aktif. `AuthScreen` membuka `HomeShell` lewat
    `PageRouteBuilder` + `FadeTransition` 300 ms setelah callback;
    kunci/keluar menutup sesi lalu menutup rute, dan sesi yang masih terbuka
    saat rute ditutup (tombol kembali) ikut dikunci.
  - Tes baru `test/features/`: `animated_lock_login_transition_test.dart` (4:
    idle/loading/success/failure), `auth_login_animation_test.dart` (2: teks
    verifikasi persis + keyboard ditutup, rute fade ke halaman utama),
    `diagnostic_log_service_test.dart` +2 (folder ekspor per platform dan
    fallback folder aplikasi), `settings_screen_test.dart` diperbarui (path
    ekspor sama dengan berkas tertulis + salin path + versi `0.8.2`).
  - Verifikasi: `dart format --output=none --set-exit-if-changed` pada 13 file
    yang disentuh = **0 changed**; `flutter analyze` = **No issues found!**;
    `flutter test test/features --timeout 120s` = **127/127 lulus**;
    `flutter test test/widget_test.dart` = **1/1 lulus**. Cek statis:
    `lib/features/` bebas `assert(`, `print(`, `debugPrint(`,
    `UnimplementedError`; kata `double` hanya muncul di animasi
    (`Animation<double>`, offset px, opacity), bukan uang/qty.
  - Catatan: `windows/CMakeLists.txt` di luar batas file sesi ini masih
    memakai `BINARY_NAME kasir_app`, jadi berkas hasil build tetap
    `kasir_app.exe` walau judul jendela/informasi produk sudah `posarus`.
- 20 Desember 2026: **Tahap 3 (cek statis, tes lengkap, build debug)** setelah
  revisi UI/UX Tahap 2. Tidak ada kode produksi yang diubah pada tahap ini;
  hanya tes baru + catatan ini.
  - Tes baru `test/features/pin_dot_field_test.dart` (4): tidak ada ikon mata
    (`Icons.visibility`/`visibility_off`); titik terisi mengikuti digit
    (4-6, non-digit dan digit ke-7 dibuang); status **error** = titik merah
    (`colorScheme.error`) + getar horizontal terukur lalu dikosongkan kembali;
    status **success** = `Icons.check_circle_rounded` hijau
    (`kPinSuccessColor` `0xFF2E7D32`); transisi idle -> success -> idle.
  - Tes baru `test/features/pos_history_screen_test.dart` (4): geser
    startToEnd membuka rincian (item, total, dibayar, kembalian, status) dan
    kartu tetap ada di daftar; geser endToStart pada transaksi `completed`
    membuka alur **Void** (dialog alasan + PIN admin, stok kembali 8 -> 10);
    ketuk kartu juga membuka rincian (jalur Windows/desktop); transaksi
    `voided` yang digeser ke arah Void membuka rincian, bukan dialog.
  - `test/features/setup_screen_test.dart` +3 (total 7): alur empat tahap
    (`Buat Toko Baru` -> `Menyiapkan Toko (Enkripsi)` dengan `kCreateStoreText`
    -> `Atur PIN Admin (Opsional)` -> `Catat Kunci Pemulihan`) teruji, termasuk
    jalur **lewati PIN** (`setup-skip-pin` tanpa memanggil `onSetPin`) dan jalur
    **simpan PIN** (centang hijau tampil ±700 ms sebelum lanjut, `onSetPin`
    menerima `2468`); PIN < 4 angka ditolak tanpa memanggil `onSetPin`.
    `SetupRequest.adminPin` tetap `null` (PIN tidak lagi dikirim dari setup).
  - Verifikasi berurutan: `dart format --output=none --set-exit-if-changed`
    pada 46 file `.dart` yang dibuat/diubah Tahap 2-3 = **0 changed**;
    `flutter analyze` = **No issues found!**; `flutter test test/features
    --timeout 120s` = **138/138 lulus**; `flutter test --timeout 120s` =
    **385/385 lulus** (log `hmac check failed` tetap berasal dari tes negatif
    kunci salah; PBKDF2 600k = 7.614 ms pada run ini).
  - `flutter build apk --debug` = **sukses** 60,2 dtk;
    `build\app\outputs\flutter-apk\app-debug.apk` **176.478.012 byte
    (168,3 MB)** (debug signing bawaan, konfigurasi rilis tidak diubah).
  - Cek statis `lib/features/`: 0 impor `core/db/`, 0 `assert(`/`print(`/
    `debugPrint(`/`UnimplementedError`; `double` hanya pada animasi gembok/PIN
    (bukan uang/qty); tidak ada teks `7 detik`, `15 detik`, `Di Windows bisa`,
    `1.0.0`, atau `kasir_app` yang tampil ke pengguna (sisa hanya komentar
    dokumentasi di `main.dart` dan `loading_texts.dart`).
  - Berkas terlarang: `docs/schema_v2.*`, `docs/architecture.md`,
    `docs/rules.md`, `docs/acceptance_tests.md`, `lib/core/db/`, dan
    `lib/core/crypto/` bersih dari perubahan. `pubspec.yaml` (versi `0.8.2+1`)
    serta `lib/domain/backup/{backup_errors,restore_service}.dart`
    (`RestoreVersionNewerException` + pemetaan `ioFailed`) sudah berubah sejak
    Tahap 2/pasca-Bagian 8, bukan perubahan Tahap 3, dan sengaja tidak
    dikembalikan.
  - Temuan: `kCreateBackupText` masih belum dirujuk `backup_screen.dart` (layar
    memakai `kWorkingText`); dibiarkan karena Tahap 3 tidak mengubah produksi,
    dicatat untuk polish berikutnya.
- 20 Desember 2026: **Gelombang 1 `0.8-alpha`** (input qty langsung, cadangan
  otomatis terjadwal, retensi cadangan berizin admin) selesai tanpa perubahan
  skema/paket baru. Verifikasi berurutan:
  - `dart format --output=none --set-exit-if-changed` pada 11 file `.dart`
    yang dibuat/diubah = **Formatted 11 files (0 changed)**.
  - `flutter analyze` = **No issues found!**
  - `flutter test test/features --timeout 120s` = **149/149 lulus**
    (`+149: All tests passed!`).
  - `flutter test test/features/backup_automation_test.dart --timeout 120s` =
    **7/7 lulus** saat verifikasi terarah.
  - `flutter test test/features/pos_screen_test.dart
    test/features/backup_screen_test.dart test/features/home_shell_test.dart
    --timeout 120s` = **16/16 lulus** (`+16: All tests passed!`).
  - Berkas terlarang (`docs/schema_v2.*`, `docs/architecture.md`,
    `docs/rules.md`, `docs/acceptance_tests.md`, `lib/core/db/`,
    `lib/core/crypto/`, `lib/domain/backup/`,
    `lib/features/common/loading_texts.dart`, `pubspec.yaml`) tidak berubah.
- 20 Desember 2026: **Gelombang 2 `0.8-alpha`** (mode scan beruntun Android +
  indikator sisa stok ringan di keranjang) selesai tanpa perubahan skema dan
  tanpa paket baru. Verifikasi berurutan:
  - `dart format --output=none --set-exit-if-changed` pada 7 file `.dart`
    yang dibuat/diubah = **Formatted 7 files (0 changed)**.
  - `flutter analyze` = **No issues found!**
  - `flutter test test/features/pos_cart_stock_test.dart
    test/features/continuous_scan_test.dart --timeout 120s` = **12/12 lulus**.
  - `flutter test --timeout 120s` = **411/411 lulus**
    (`+411: All tests passed!`; log `hmac check failed` tetap berasal dari tes
    negatif kunci salah, PBKDF2 600k = 6.975 ms pada run ini).
  - `flutter build apk --debug` = **sukses** 18,8 dtk;
    `build\app\outputs\flutter-apk\app-debug.apk` **243.904.496 byte**
    (naik dari 176,5 MB karena ML Kit bundled `mobile_scanner`, debug signing
    bawaan; konfigurasi rilis tidak diubah).
  - Cek statis 7 file yang disentuh: 0 `assert(`, `print(`, `debugPrint(`,
    `UnimplementedError`, `double`/`REAL`, dan 0 impor `core/db/` di
    `lib/features/`.
  - Berkas terlarang (`docs/schema_v2.*`, `docs/architecture.md`,
    `docs/rules.md`, `docs/acceptance_tests.md`, `lib/core/db/`,
    `lib/core/crypto/`, `lib/domain/backup/`, `pubspec.yaml`) tidak berubah;
    tidak ada `git add`/`git commit`/`git push`.
- 20 Desember 2026: **naik versi `0.8.2-alpha`** sebelum commit.
  `pubspec.yaml` menjadi `version: 0.8.2-alpha+2` (dependensi tidak diubah);
  `kAppVersion` di `app_bootstrap.dart` menjadi `'0.8.2-alpha'` sehingga
  Pengaturan, kontroler backup, manifest `StoreBackupService`, dan ekspor
  diagnostik memakai versi yang sama. Grep `lib/`, `android/`, dan `test/`
  tidak menyisakan literal `'0.8.2'`: `android/app/build.gradle.kts` hanya
  memakai `flutter.versionName`/`flutter.versionCode`, dan
  `settings_screen_test.dart` tidak lagi mengunci `'0.8.2'` (nama tes +
  ekspektasi menjadi `0.8.2-alpha`). Verifikasi terarah:
  `dart format --output=none --set-exit-if-changed` pada 2 file `.dart` yang
  disentuh = **0 changed**; `flutter analyze` = **No issues found!**;
  `flutter test test/features/settings_screen_test.dart
  test/features/diagnostic_log_service_test.dart --timeout 120s` = **15/15
  lulus**; `diagnostic_log_service_test.dart` sendiri = **8/8 lulus**.
  `flutter build apk --debug` = **sukses** 36,9 dtk;
  `build\app\outputs\flutter-apk\app-debug.apk` **195.322.696 byte
  (186,3 MiB)**, dimodifikasi 20 Des 2026 22.37. `aapt dump badging` pada APK
  hasil build menegaskan `versionCode='2'` dan `versionName='0.8.2-alpha'`
  (`local.properties` juga mencatat nilai yang sama), label aplikasi
  `posarus`. Tidak ada `git add`/`git commit`/`git push`.
- 21 Desember 2026: **P2 Windows native (`0.8.5-alpha+5`)** selesai (biner
  `posarus.exe`, metadata `Runner.rc`, minimum jendela 1024x640, jendela awal
  dipusatkan). Verifikasi: `dart format` **0 changed**, `flutter analyze`
  bersih, `settings_screen_test` **7/7**, suite penuh **420/420**,
  `flutter build windows --debug` sukses 61,7 dtk, dan `posarus.exe`
  **1.032.192 byte** dengan `FileVersion`/`ProductVersion` `0.8.5-alpha+5`.
  Temuan: `app_icon.ico` masih logo bawaan Flutter (belum diganti). Rincian di
  bagian **P2 `0.8.5-alpha+5`: identitas & native Windows**. Tidak ada
  `git add`/`git commit`/`git push`.
- 21 Desember 2026: **Tahap 2 bersih-bersih pra-`0.9.0`** (tanpa menandai `▶`
  untuk `0.9.0`; tanpa `git add`/`git commit`/`git push`).
  - `README.md`: penanda konflik merge Git dihapus dan teks template
    `A new Flutter project.` diganti ringkasan `posarus` (offline, SQLCipher,
    Android + Windows).
  - `lib/app.dart` (file 0 byte, tanpa rujukan) dihapus; gerbang
    `dart format --output=none --set-exit-if-changed .` kembali **exit 0**
    (`Formatted 148 files (0 changed)`).
  - `pubspec.yaml` hanya baris `description` yang diganti; `name: kasir_app`
    dan `version: 0.8.5-alpha+5` tidak diubah.
  - `kCreateBackupText` disambungkan ke `_createBackup` (`backup_screen.dart`)
    sehingga indikator sibuk + teksnya tampil selama pembuatan cadangan.
    Literal "sekitar 5 detik" **tidak** diubah (menunggu pengukuran
    `apk --release` signed).
  - Aturan PIN 4-6 digit kini satu sumber: `kPinMinLength`/`kPinMaxLength` +
    `PinService.isValidPinFormat`; empat literal `RegExp(r'^[0-9]{4,6}$')` di
    `features/` (`staff_pin_dialog`, `settings_screen`, `setup_screen`,
    `pin_service`) diganti tanpa mengubah perilaku validasi.
  - `formatStoreDate` (tanpa pemanggil) dihapus dari `stock_format.dart`;
    `formatStoreDateTime` sengaja **tidak** disatukan (ditunda).
  - Verifikasi: `dart format` **exit 0**, `flutter analyze` **No issues found!**
    (6,3 dtk), `flutter test --timeout 120s` **420/420 lulus**, dan
    `flutter build apk --debug` **sukses 39,5 dtk**. `aapt dump badging`
    (build-tools 36.0.0): `versionCode='5'`, `versionName='0.8.5-alpha'`, label
    `posarus`; `build\app\outputs\flutter-apk\app-debug.apk`
    **195.338.456 byte**, dimodifikasi 21 Des 2026 08.05.
  - Catatan: `INTERNET` + `ACCESS_NETWORK_STATE` di APK berasal dari
    dependensi ML Kit (`com.google.android.datatransport`), bukan manifest
    sumber; `applicationId com.example.kasir_app` dan signing rilis tetap
    ditunda ke PR tersendiri.
- 21 Desember 2026: **Fondasi Rilis `0.9.0-alpha+6`** (`▶ 0.9.0-alpha — Pondasi
  Rilis (Signed & Offline-Strict)`) dikerjakan di branch
  `feat/release-foundation`: `applicationId`/`namespace` `com.posarus.app`,
  signing rilis dari `android/key.properties` (tanpa fallback debug), manifest
  release tanpa `INTERNET`/`ACCESS_NETWORK_STATE`, branding `Posarus`, ikon
  Android + Windows dari `posarus_icon_1024.png`, dan versi `0.9.0-alpha+6`.
  Verifikasi: `dart format` 0 changed, `flutter analyze` bersih, `flutter test
  --timeout 120s` 420/420, APK release signed per-ABI (arm64 30.752.958 byte,
  `versionCode='6'`, `application-label:'Posarus'`, tanpa izin jaringan), dan
  Windows Release `posarus.exe` (118.784 byte, folder 33,24 MB, metadata
  `Posarus`/`0.9.0-alpha+6`). Tidak ada `git add`/`git commit`/`git push`.
  Rincian di bagian **▶ 0.9.0-alpha — Pondasi Rilis (Signed &
  Offline-Strict)**.
- 22 Desember 2026: **Pemilih Berkas `.enc` + Restore Android SAF
  `0.9.1-alpha+8`** (bagian ✅ `0.9.1-alpha+8 — Pemilih Berkas .enc + Restore
  Android SAF (content://)`) dikerjakan di branch `feat/backup-file-picker`.
  Entri `0.9.1-alpha+7` dan `0.9.2-alpha+8` dikonsolidasikan menjadi satu rilis
  `0.9.1-alpha+8` (build number `+8` dipertahankan, nomor rilis kembali ke
  `0.9.1`). Isi: plugin resmi `file_selector ^1.1.0` untuk dialog Windows
  (filter `enc`) dan Android SAF (`*/*` lalu validasi ekstensi/header),
  abstraksi `BackupFilePicker` + `stageBackupStream` (salinan stream ke folder
  staging unik, batas 128 MiB, hapus di `finally`), tombol "Pilih berkas `.enc`"
  di `backup_screen.dart` (ikon folder yang tadinya mati) dan
  `restore_from_backup_screen.dart`, serta perbaikan penolakan prematur di
  Android: `XFile.name` pada SAF hanyalah segmen terakhir URI (`msf%3A1234`),
  jadi `isLoosePickedSelection` tidak lagi menolak pilihan SAF/URI dan validasi
  header `.enc` di `prepareRestore()` yang memutuskan; salinan sementara selalu
  `picked_backup.enc`. Verifikasi: `dart format` **151 files 0 changed**,
  `flutter analyze` bersih (4,8 dtk), `flutter test --timeout 120s`
  **444/444**, APK release signed per-ABI (arm64 30.757.123 byte,
  `versionCode='8'`, `versionName='0.9.1-alpha'`, hanya `CAMERA` +
  `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`), dan Windows Release
  `posarus.exe` (119.808 byte, folder 16 file 33,41 MB, metadata
  `Posarus`/`0.9.1-alpha+8`, plus `file_selector_windows_plugin.dll`; tanpa
  `LNK1104`). Temuan performa `0.9.0-alpha` tetap dicatat: `kdf_pin_timing`
  12669 ms dan `kdf_pwd_timing` 12839 ms. Tidak ada `git add`/`git commit`/
  `git push`. Rincian di bagian **✅ `0.9.1-alpha+8 — Pemilih Berkas .enc +
  Restore Android SAF**.

- 22 Desember 2026: **Spike "Opsi C - slot buka harian `os_keystore` terpisah
  dari `auth_meta.json`"** dikerjakan di branch `spike/kdf-os-keystore` dari
  `main` `0.9.1-alpha+8`, tanpa `git add`/`git commit`/`git push`. Tujuan:
  mengukur buka harian tanpa PBKDF2 600k (pembanding 12.669-12.839 ms jalur
  kata sandi dan 3.512 ms Opsi B). Isi:
  - `lib/core/crypto/device_key_vault.dart` (murni Dart, tanpa plugin):
    `DeviceKeyVault`, `DisabledDeviceKeyVault`, `DeviceVaultRecord` (JSON
    versi 1, pengikat SHA-256 64 hex, DEK 32 byte yang di-zero saat
    `dispose`), `DeviceVaultException`, dan
    `deviceVaultBindingForAuthMeta()` (SHA-256 byte `auth_meta.json`).
  - `lib/domain/services/flutter_secure_storage_device_key_vault.dart`:
    adapter `flutter_secure_storage` 11.2.0 (bawaan RSA-OAEP SHA-256 +
    AES-GCM Android Keystore), hanya aktif di Android; Windows/host
    melaporkan tidak tersedia. Semua galat plugin dipetakan ke
    `DeviceVaultException` tanpa pesan mentah.
  - `app_bootstrap.dart`: `DeviceVaultStatus`, `FastUnlockOutcome`,
    `deviceVaultStatus()`, `setDeviceVaultEnabled()`, dan
    `unlockWithDeviceVault()` (Stopwatch, event `vault_unlock_timing`, tanpa
    `unwrapDek`); `_openSessionWithDek()` dipakai bersama jalur kata sandi.
    Login kata sandi admin menyimpan DEK hanya bila opt-in aktif; entri
    dihapus pada setup toko baru, ganti kata sandi admin, reset dengan
    recovery key, restore `.enc`, dan kegagalan vault (entri rusak,
    `PlatformException`/`InvalidKeyException`, fingerprint tidak cocok).
    Tidak ada fallback diam-diam ke SQLite biasa: entri dihapus lalu pesan
    ramah meminta kata sandi admin.
  - `auth_screen.dart` + `main.dart`: kartu "Buka Cepat (eksperimen)"
    dengan opt-in eksplisit, teks batas keamanan, tombol buka, dan durasi
    terakhir; `AndroidManifest.xml` menambah `android:allowBackup="false"`.
  - `auth_meta.json` tidak berubah bentuk (schema_version 1, slot `admin` +
    `recovery`); header `.enc`, `kPbkdf2DefaultIterations` 600000,
    `pin_service.dart`, `loading_texts.dart`, dan `version:` tidak diubah.
  - 27 tes baru (ditulis lebih dulu):
    `test/crypto/device_key_vault_test.dart` (8),
    `test/features/device_key_vault_adapter_test.dart` (5),
    `test/features/device_key_vault_bootstrap_test.dart` (10), dan
    `test/features/auth_fast_unlock_screen_test.dart` (4).
  - Verifikasi: `dart format --output=none --set-exit-if-changed .`
    **157 files 0 changed**, `flutter analyze` **No issues found!**,
    `flutter test --timeout 120s` **471/471**, APK release signed per-ABI
    (arm64 **30.856.375 byte**, +99.252 byte vs 30.757.123; `versionCode='8'`,
    `versionName='0.9.1-alpha'`, label `Posarus`,
    `android:allowBackup=false`, hanya `CAMERA` +
    `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`; `apksigner` CN=Posarus
    SHA-256 `165825...b283d`).
  - Timing host (n=15, SQLCipher nyata): buka cepat **median 4 ms** (3-4 ms)
    vs login kata sandi 600k **median 3.667 ms** (PBKDF2 saja 3.600 ms),
    dengan 0 panggilan `unwrapDek`. Angka release Android menunggu uji fisik.
  - Temuan/blocker (**✅ teratasi 22 Des 2026**): `flutter build windows
    --release` sempat **gagal** - `flutter_secure_storage_windows` 4.2.2 butuh
    komponen **C++ ATL** (`atlstr.h`); VS 2022 BuildTools 14.44.35207 saat itu
    belum punya `atlmfc`. Windows tetap aman secara kode (vault nonaktif).
    Sesuai keputusan pemilik, build Windows dibiarkan merah di branch spike
    sampai uji fisik Android selesai; tanpa stub override dan tanpa instalasi
    komponen. Komponen C++ ATL kini sudah terpasang dan build Windows release
    hijau - rincian di **Blocker C++ ATL Windows — teratasi (22 Des 2026)**.
  - Dependensi: hanya `flutter_secure_storage ^11.2.0`
    (+ `flutter_secure_storage_{darwin,linux,web,windows}`,
    `flutter_secure_storage_platform_interface`, `ffi_leak_tracker`, dan
    `win32` transitif); `cryptography` dan `sqlite3` tidak berubah.
  - 22 Desember 2026 - perbaikan uji fisik Android (Infinix X6528B, SDK 33):
    tombol Buka Cepat tampak abu-abu karena probe memakai opsi biometrik penuh
    (`initialize()` plugin gagal sebelum nilai probe dibaca) dan manifest belum
    memuat `USE_BIOMETRIC`. Perbaikan: izin `android.permission.USE_BIOMETRIC`
    di manifest utama, probe `isBiometricAvailable` (plus `isDeviceSecure` bila
    tersedia; keduanya ada sebagai `case` di `FlutterSecureStoragePlugin`
    11.2.0) memakai `kDeviceVaultMetadataAndroidOptions`, dan `unavailableCode`
    allowlist (`platform`, `plugin_missing`, `permission`, `no_device_lock`,
    `no_enrollment`, `no_hardware`, `hw_unavailable`, `keystore_invalidated`,
    `unknown`) diteruskan ke `DeviceVaultStatus` lalu ditampilkan sebagai baris
    `Kode: <kode>` di Pengaturan (tanpa pesan mentah). `containsKey`/`hasEntry`
    ikut memanggil `initialize()`, jadi kegagalannya dipetakan ke kode aman.
- 22 Desember 2026: **Ekspor `.enc` ke luar direktori aplikasi** dikerjakan di
  branch `feat/backup-export-enc` (commit `b910fec`, basis `main` `333cb7f`;
  saat dikerjakan versi masih `0.9.1-alpha+8`, kini dinaikkan ke
  `0.10.0-alpha+9`). Isi: `BackupExportSaver` +
  `PlatformBackupExportSaver` di `lib/features/backup/backup_export_saver.dart`
  (validasi ada/ukuran <= 128 MiB/header lewat
  `StoreBackupService.readBackupHeaderAuthMeta`), tombol **Ekspor (.enc)** di
  `lib/features/backup/backup_screen.dart`, Android SAF
  `flutter_file_dialog: ^3.3.8` (`sourceFilePath`, salinan stream, 0 izin
  baru, Android/iOS saja), dan Windows `file_selector` `getSaveLocation` +
  salinan streaming `RandomAccessFile` yang menolak menimpa berkas sumber.
  Verifikasi: `dart format` 164 file (0 changed), `flutter analyze` bersih,
  `flutter test` **550/550**, APK `arm64-v8a` **30.922.300 byte** (+309 byte
  dari `30.921.991`), build Windows `posarus.exe` hijau, izin manifest tepat 3
  (`CAMERA`, `USE_BIOMETRIC`, `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`),
  serta uji fisik Infinix X6528B dan Windows aman tanpa error/temuan backlog
  baru. **Pengingat versi:** perubahan besar sejak `0.9.1-alpha+8` (Buka Cepat
  di `main` dan Ekspor `.enc` di branch ini) **sudah dinaikkan ke
  `0.10.0-alpha+9`** sebelum merge (22 Des 2026) sesuai `docs/rules.md` §19.
  Rincian di bagian
  **✅ Ekspor `.enc` ke luar direktori aplikasi**.

### Tindak lanjut uji fisik Android (22 Des 2026, 2 item ⬜ terbuka)
- ~~**Prioritas tinggi - ekspor/bagikan `.enc` ke luar folder aplikasi:**
  cadangan saat ini hanya tersimpan di `<data>/backups`. Tambahkan aksi
  ekspor/bagikan memakai SAF Android (`ACTION_CREATE_DOCUMENT`) dan dialog
  simpan Windows, atau share sheet OS; tanpa izin penyimpanan legacy dan tanpa
  membuka isi `.enc`.~~ **✅ SELESAI 22 Des 2026 di branch
  `feat/backup-export-enc` (`b910fec`):** tombol **Ekspor (.enc)** menyimpan
  salinan berkas cadangan ke folder pilihan pengguna. Android memakai SAF
  `ACTION_CREATE_DOCUMENT` lewat `flutter_file_dialog: ^3.3.8`
  (`sourceFilePath`, salinan stream native); Windows memakai
  `file_selector` `getSaveLocation` lalu salinan streaming
  `RandomAccessFile` dan menolak menimpa berkas sumber. Tanpa izin penyimpanan
  legacy, tanpa membuka isi `.enc`, dan tanpa memicu vault biometrik. Rincian
  di bagian **✅ Ekspor `.enc` ke luar direktori aplikasi (branch
  `feat/backup-export-enc`, 22 Des 2026)**.
- **Minor - prompt biometrik berulang 3x setelah kunci layar baru dipasang:**
  kemungkinan beberapa operasi plugin berurutan (`store`, `setOptedIn`,
  `containsKey`) dengan `requireBiometricsPerOperation: true`. Perlu diukur di
  perangkat; jangan turunkan `enforceBiometrics`/`requireBiometricsPerOperation`
  pada entri DEK.
- **Verifikasi impor `.enc` saat Buka Cepat aktif:** uji pulihkan cadangan di
  perangkat yang masih punya entri vault lama; pastikan entri dihapus, DEK
  di-zero, dan login kata sandi berikutnya menyiapkan ulang Buka Cepat.
- **Selesai 22 Des 2026 - konfirmasi kata sandi admin untuk Buka Cepat ON/OFF
  dan halaman penuh tawaran #1 sebelum beranda:** keduanya sudah
  diimplementasikan dan dites; dicatat sebagai riwayat tindak lanjut.

### Prioritas P0 — Perbaikan Segera (✅ selesai 22 Des 2026)

Diurutkan sebelum blocker C++ ATL Windows (blocker itu sudah teratasi
22 Des 2026; lihat bagian di bawah). Semua item dikerjakan setelah commit
checkpoint branch `spike/kdf-os-keystore`; tidak ada perubahan kode sebelum
commit tersebut.

1. **Verifikasi kata sandi admin sebelum ubah PIN (sekuensial ~24–25 dtk).**
   Alur wajib: verifikasi kata sandi admin lebih dulu, baru jalankan derivasi
   PBKDF2 600k untuk PIN baru lalu simpan. Jangan paralel/spekulatif selama
   tahap enkripsi agar nol risiko bug/konflik dan nol komputasi terbuang saat
   kata sandi salah. Sertakan teks loading yang jelas pada tiap tahap.
2. **Auto-submit PIN pada dialog PIN (perilaku seperti Void).** Saat jumlah
   digit yang diketik mencapai batas maksimum input, langsung picu verifikasi
   tanpa menekan tombol submit/konfirmasi. Wajib ada guard sekali-jalan (tidak
   dobel kirim saat rebuild) dan cek kesesuaian aturan panjang PIN 4–6 digit di
   `PinService`.
3. **Bug prompt Buka Cepat liar setelah restore `.enc` + restart.** Di layar
   Login tombol biometrik tidak tampil, tetapi prompt biometrik OS tetap
   muncul; verifikasi sukses tidak membuka sesi (tetap wajib kata sandi);
   setelah masuk, Pengaturan menampilkan Buka Cepat sudah aktif dan iterasi
   berikutnya berjalan normal. Dugaan awal untuk diaudit: `optedIn` lokal belum
   di-reset saat restore, plus panggilan plugin/recovery yang menyentuh
   namespace biometrik walau UI menyembunyikan tombol. Wajib audit `file:baris`
   sebelum memperbaiki.
4. **Bug prompt biometrik liar setelah menekan "Lewati" pada Offer #1 halaman
   penuh.** Sekitar 5–6 detik kemudian (atau langsung saat menekan
   Keluar/Kunci) muncul prompt biometrik OS acak; verifikasi sukses tidak
   melakukan apa-apa dan Buka Cepat tetap tidak aktif di Pengaturan. Dugaan
   awal untuk diaudit: pemanggilan `hasEntry()`/`containsKey()`/`initialize()`
   atau relokasi kunci namespace plugin saat `optedIn == false`. Wajib audit
   `file:baris` sebelum memperbaiki.
5. **Hapus tombol "Atur Ulang Buka Cepat" di Pengaturan.** Tombol saat ini
   memungkinkan penonaktifan tanpa verifikasi kata sandi. Aktif/nonaktif hanya
   melalui toggle yang sudah dilindungi konfirmasi kata sandi admin;
   pembersihan otomatis saat entri rusak/kunci layar dicabut tetap
   dipertahankan.

**Status 22 Des 2026 — selesai:** kelima item P0 di atas sudah
diimplementasikan dan lulus `dart format`, `flutter analyze`,
`flutter test` (**523/523** lulus), serta build APK rilis
(**30.921.991 byte**).

Urutan tindak lanjut: **commit checkpoint → kerjakan 5 item P0 ini (termasuk
audit `file:baris` bug #3 & #4) → selesaikan blocker C++ ATL
(`flutter_secure_storage_windows 4.2.2`, **✅ teratasi 22 Des 2026**) → revisi
dokumen arsitektur/ADR sebelum merge ke `main`.**

### Blocker C++ ATL Windows — teratasi (22 Des 2026)

- **Status:** `flutter_secure_storage_windows 4.2.2` (C++ ATL) **teratasi**.
  Penyebab lama `error C1083: Cannot open include file: 'atlstr.h'` adalah
  komponen **C++ ATL** (`atlmfc`) belum terpasang di VS 2022 BuildTools, bukan
  masalah kode aplikasi.
- **Toolchain terpasang di mesin ini:** Visual Studio Build Tools 2022
  `17.14.47` (`17.14.38010.16`, `installationPath`
  `C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools`), MSVC
  toolset `14.44.35207`, dengan:
  - `VC\Tools\MSVC\14.44.35207\atlmfc\include\atlbase.h` (214.478 byte) dan
    `atlstr.h` (34.708 byte);
  - `VC\Tools\MSVC\14.44.35207\atlmfc\lib\x64\atls.lib` (815.728 byte) dan
    `atlmfc\lib\x86\atls.lib` (1.151.340 byte).
- **Prasyarat toolchain build Windows (mesin baru/CI):** wajib memasang
  komponen **C++ ATL** (`C++ ATL for latest v143 build tools`) bersama
  Desktop development with C++ lewat Visual Studio Installer. Tanpa `atlmfc`,
  `flutter build windows --release` tetap gagal di `atlstr.h` walau kode
  aplikasi tidak berubah. Tidak ada `dependency_overrides`/stub Dart-only yang
  dipakai.
- **Hasil `flutter build windows --release`:** **sukses** (8,5 dtk),
  `√ Built build\windows\x64\runner\Release\posarus.exe`. Isi folder Release:
  `posarus.exe` (119.808 byte), `flutter_windows.dll` (21.333.504 byte),
  `sqlcipher.dll` (4.860.928 byte),
  `flutter_secure_storage_windows_plugin.dll` (159.744 byte),
  `file_selector_windows_plugin.dll` (111.616 byte), `dartjni.dll`
  (61.952 byte), dan folder `data`.
- **Cek singkat `.exe`:** dijalankan dari folder Release, jendela berjudul
  `Posarus` hidup dan `Responding=True` setelah 10 dtk, lalu dihentikan
  manual; tidak ada galat DLL hilang (tidak ada `0xc0000135` dan tidak ada
  dialog DLL), jadi `flutter_secure_storage_windows_plugin.dll` termuat
  normal.
- **Buka Cepat di Windows tetap tidak tersedia (sesuai desain):** adapter
  `flutter_secure_storage_device_key_vault.dart` mengembalikan
  `DeviceVaultProbe.unavailable(DeviceVaultUnavailableCode.platform)` untuk
  platform non-Android, sehingga vault nonaktif dan login tetap lewat kata
  sandi; tidak ada galat saat startup.
- **Lingkup perubahan:** hanya `docs/PROGRESS.md`; tidak ada perubahan
  `lib/`, `test/`, `android/`, `windows/`, `pubspec.yaml`/`pubspec.lock`,
  `docs/schema_v2.*`, `docs/architecture.md`, `docs/rules.md`, `docs/adr/`,
  maupun `docs/acceptance_tests.md`. Tidak ada `git add`/`git commit`/
  `git push`.

### Backlog minor — Buka Cepat 1st-run/2nd-run (perbaikan repo ✅, uji fisik tertunda) (22 Des 2026)

- **Bug 1st-run/2nd-run Buka Cepat setelah aktivasi dari Tawaran #1 atau #2:**
  jika pengguna mengaktifkan Buka Cepat dari halaman penuh Tawaran #1 atau
  dialog Tawaran #2 lalu menekan Keluar/Kunci tanpa me-restart aplikasi lebih
  dulu, halaman kunci tampil tetapi tidak benar-benar terkunci (menekan tombol
  biometrik langsung masuk tanpa verifikasi ulang). Setelah aplikasi
  di-restart, perilaku kembali normal.
  **Perbaikan repo (22 Des 2026, Slice 2 RBAC):** gerbang menandai kunci
  manual (`_manualLock`) dan mengirim `AuthScreen(autoPrompt: false)` supaya
  prompt biometrik otomatis tidak dijadwalkan ulang setelah kunci manual;
  tombol sidik jari tetap manual. Audit `clear()` menemukan jebakan cache
  `flutter_secure_storage 11.2.0`: `initialize()` early-return saat preferensi
  sudah ada dan `getOrCreateStorage()` menyimpan satu instance per
  `namespace|keyPrefix`, sehingga opsi konfigurasi pertama menempel untuk
  operasi berikutnya. `kDeviceVaultClearAndroidOptions` kini memakai opsi
  biometrik penuh (sama dengan `store()`/`read()`), jadi urutan
  `clear()` → `store()` tidak lagi merusak `enforceBiometrics: true` /
  `requireBiometricsPerOperation: true`. Login kata sandi juga tidak menulis
  ulang DEK bila entri + fingerprint binding cocok. Format entri vault dan
  `auth_meta.json` tidak berubah.
  **Status:** repo-side diperbaiki dan diuji unit/widget; **uji fisik di
  Infinix Hot 40i `X6528B` (SDK 33) belum dilakukan**, jadi item ini belum
  ditutup ✅.

### Audit `spike/windows-hello-audit` — Windows Hello ditunda (skip, Opsi A) (22 Des 2026)

- **Keputusan pemilik:** Windows Hello / Buka Cepat di Windows **ditunda
  (skip)**. Tetap **Opsi A**: login Windows hanya kata sandi admin;
  `lib/core/crypto/device_key_vault.dart` dan `docs/threat_model.md` **tidak
  diubah**, sehingga kunci `DeviceVaultUnavailableCode.platform` tetap berlaku.
  Audit bersifat read-only (branch `spike/windows-hello-audit`, basis
  `0.10.0-alpha+9`, `HEAD` `53d39cb`) dan tidak menyentuh berkas proyek mana
  pun.
- **Opsi B ditolak** (`local_auth_windows 2.0.2` +
  `flutter_secure_storage_windows 4.2.2`):
  - Penyimpanan default ternyata **berkas DPAPI**
    `flutter_secure_storage.dat`
    (`flutter_secure_storage_windows_ffi.dart:55`, `:257`, `:276`) dengan
    `CryptProtectData(..., pOptionalEntropy = null, dwFlags = 0)` (`:429-437`),
    jadi bisa didekripsi senyap oleh proses lain di sesi Windows yang sama
    tanpa prompt. **README paket menyesatkan** (mengklaim Credential
    Manager/AES-GCM; jalur native Credential Manager hanya untuk
    `useBackwardCompatibility`).
  - `local_auth_windows` hanya `UserConsentVerifier` boolean: tidak mengikat
    kunci, `biometricOnly` melempar `UnsupportedError`, dan
    `windows/CMakeLists.txt` mengunduh `nuget.exe` + WIL + C++/WinRT saat
    configure sehingga build butuh jaringan.
- **Opsi C ditangguhkan** (`biometric_signature 14.1.0`):
  - Perangkat lokal **mendukung**:
    `UserConsentVerifier.CheckAvailabilityAsync()` = `Available`,
    `KeyCredentialManager.IsSupportedAsync()` = `True`, TPM ready, sensor
    sidik jari `OK` (Windows 10 Enterprise LTSC 2021
    19044.7417); build offline layak karena header C++/WinRT tersedia di SDK
    `10.0.19041.0` (tanpa NuGet).
  - Namun kunci Windows Hello **RSA-2048 sign-only**
    (`biometric_signature_plugin.cpp:668-690`, `:1322-1348`), sehingga
    membungkus DEK butuh spike KEK turunan tanda-tangan (HKDF atas
    tanda-tangan tetap) dan harus menerima **PIN Windows** (bukan biometrik
    saja); paket juga membawa plugin Android sendiri (AGP `8.6.0` /
    Kotlin `2.1.0`).
- **Temuan toolchain:** `atlstr.h` sudah tersedia di
  `VC\Tools\MSVC\14.44.35207\atlmfc\include` dan
  `build\windows\x64\...\flutter_secure_storage_windows_plugin.dll` (Release)
  sukses dibangun — blocker `error C1083: atlstr.h` lama **tidak mereproduksi**
  lagi di mesin ini (lihat bagian Blocker C++ ATL di atas).
- **Bukti tidak ada perubahan dependensi:** `pub add --dry-run` hanya
  menambah paket (`local_auth` +6, `biometric_signature` +1);
  `pubspec.yaml`, `pubspec.lock`, `generated_plugin_registrant.cc`, dan
  `generated_plugins.cmake` tetap byte-identik (SHA-256 dicek sebelum/sesudah),
  `git status` bersih.
- 22 Desember 2026: **Sinkronisasi dokumen pasca-`0.10.0-alpha+9`** tanpa
  perubahan kode, skema, dependensi, atau nomor versi. Isi: sub-bab
  **Riwayat rilis setelah Bagian 8** di Ringkasan; bagian rilis
  **✅ 0.10.0-alpha+9 — Buka Cepat + Ekspor `.enc`**; koreksi status
  "belum di-commit" pada `0.9.1-alpha+8` menjadi `dd91582` + `518bc4c`;
  penandaan blocker ATL serta izin revisi dokumen sebagai selesai
  (`23048e1`); dan status heading untuk P0, tindak lanjut Android, bug Buka
  Cepat 1st-run, dan Windows Hello. `ROADMAP.md` diselaraskan: 0.8-alpha
  tinggal gerbang pilot (struk `wa.me`, dialog cetak/PDF, QRIS, pilot 1–3
  toko) dan modifikasi payload QRIS tetap ditahan. Verifikasi: `git diff`
  hanya menyentuh `docs/PROGRESS.md` dan `ROADMAP.md`; tidak ada build/tes
  karena docs-only, sehingga versi tetap `0.10.0-alpha+9`.
- 22 Desember 2026: **Skema v003 - nomor HP pelanggan baku `628...` + unik.**
  `lib/core/utils/phone_norm.dart` (`normalizePhoneNumber`), migrasi
  `lib/core/db/migrations/v003_customer_phone.dart` (pola rebuild
  `docs/rules.md` §14, normalisasi Dart sebelum salin, `setUserVersion` atomik
  di `rebuildTable`), `docs/schema_v2.sql` + `docs/schema_v2.md` sinkron, tes
  `test/utils/phone_norm_test.dart` dan kasus migrasi 2 -> 3 (normalisasi,
  duplikat, `CHECK`, FK utuh). Verifikasi: `dart format` 7 file (1 changed),
  `flutter analyze` bersih, `flutter test` **553/553**. Tidak ada dependensi
  baru; versi belum diubah (usulan `0.11.0-alpha+10` menunggu keputusan
  pemilik sesuai `docs/rules.md` §19).
- 22 Desember 2026: **Struk WhatsApp + kenaikan versi `0.11.0-alpha+10`** di
  branch `feat/wa-receipt` (HEAD `8302f9c`, belum di-commit). Audit
  `url_launcher`: `pub add --dry-run` hanya menambah 8 paket `url_launcher*`
  (paket inti tetap), `url_launcher_android` tanpa izin/`<queries>`, dan
  `url_launcher_windows` memakai `ShellExecuteW` tanpa fetch NuGet. Implementasi:
  `lib/features/pos/wa_receipt.dart` (teks, URI, pembuka/penyalin) +
  `receipt_dialog.dart` (nomor opsional sekali pakai, fallback **Salin struk**,
  batas tautan 1.900 karakter) + injeksi `openUrl`/`copyText` di `PosScreen`.
  Tes: `test/features/wa_receipt_test.dart`, tiga widget test struk di
  `test/features/pos_screen_test.dart`, dan tes restore paket v2 -> v3.
  Versi naik ke `0.11.0-alpha+10` (`pubspec.yaml` + `kAppVersion '0.11.0-alpha'`
  + tes Pengaturan); `README.md` tidak diubah karena dikelola manual pemilik.
  Verifikasi: `dart format` 168 file (0 changed), analyze
  bersih, `flutter test` **563/563**, APK arm64 **30.923.301** byte, Windows
  `url_launcher_windows_plugin.dll` 98.304 byte.
