# ADR 0006: Pemisahan 2 aplikasi (`O&A` & `C&W`) + skema DB temp

- **Status:** Diterima sebagian (Fase A dokumen + Fase B skema/kripto + Fase C
  replay engine + Fase D berkas temp `C&W` + Fase E Menu Audit `O&A` + Fase F
  pairing/entry point, 23 Desember 2026). **Sisa Fase F:** uji fisik Infinix
  Hot 40i; dua APK Android + build Windows (satu aplikasi, scheme/root
  berbeda) sudah dibuat, belum ada klaim rilis. DDL v005 sudah
  masuk `docs/schema_v2.sql` + migrator, lapisan tanda tangan/amplop ada di
  `lib/core/crypto/`, mesin replay + audit ulang + rollback ada di
  `lib/domain/sync/`.
- **Tanggal:** 23 Desember 2026
- **Rujukan:** `docs/PROGRESS.md` "Track Pemisahan 2 Aplikasi"; `docs/rules.md`
  §20; `docs/architecture.md` §1, §2, §3, §4, §10, §11; `docs/schema_v2.sql`
  bagian v005 (sumber DDL final); `docs/acceptance_tests.md` AT-07/AT-08/AT-09;
  `docs/threat_model.md`.
- **Menggantikan keputusan lama:** `architecture.md` §1 "tidak ada sinkronisasi
  pada rilis ini" dan §10 "Sinkronisasi server dan multi-perangkat ditunda".
  Pemisahan ini **tidak** menghapus status offline-strict: fase 1 tetap tanpa
  jaringan (transport berkas fisik).

## Konteks

Satu aplikasi memegang seluruh buku besar membuat tiga hal tidak bisa dipisahkan:

1. **Login kasir lambat.** Rilis `0.9.0-alpha` di Infinix Hot 40i `X6528B`
   mencatat `kdf_pin_timing` dan `kdf_pwd_timing` 12.669-12.839 ms (PBKDF2
   600.000). Pergantian kasir per shift membayar biaya itu.
2. **Data sensitif ikut ke perangkat staf.** `stock_value`/HPP, laba, laporan
   omzet, cadangan `.enc`, dan Pengaturan berada di perangkat yang dipakai
   bergiliran oleh kasir/gudang.
3. **Barang baru tidak terkontrol.** Barang baru dari gudang bisa langsung
   dijual sebelum ada konfirmasi Pemilik/Admin.

Pemisahan ini menjawab ketiganya dengan satu sumbu: **buku besar dan nilai
persediaan hanya hidup di perangkat Pemilik/Admin**, sedangkan perangkat
kasir/gudang hanya memegang katalog + antrean peristiwa.

## Keputusan

### 1. Topologi

| Aplikasi | Peran | Data | DEK |
|---|---|---|---|
| `O&A` (Owner & Admin) | satu-satunya sumber kebenaran | 1 DB Utama (`posarus.db`) | DEK DB Utama, `auth_meta.json` v2 |
| `C&W` (Cashier & Warehouse) | operasional harian | 2 berkas DB temp terpisah: `cashier.db`, `warehouse.db` | DEK lokal unik per berkas; **tidak pernah** DEK DB Utama |

- Satu repo, dua entry point (`lib/main_owner.dart`, `lib/main_cw.dart`) + satu
  modul inti bersama agar aturan integer, UUIDv7, UTC, SQLCipher, dan
  `divRoundHalfUp` tidak terduplikasi. Detail build (Android: 2
  `applicationId`/flavor; Windows: satu aplikasi `posarus.exe` dengan scheme +
  root build berbeda) dibahas di Fase F; konfigurasi build bukan kode native.
- `C&W` **tidak pernah** menyimpan DEK DB Utama, `stock_value`, `last_cost`,
  laba, laporan omzet, cadangan `.enc`, Pengaturan toko, atau kelola staf.
- Satu perangkat `C&W` boleh dipakai bergantian dua peran **asal beda akun**:
  ganti peran = tutup berkas temp aktif, buka berkas temp lain (DEK, akun, dan
  `catalog_version` terpisah). Berkas kasir **tidak pernah** memuat harga
  beli/modal.
- Batas jujur: satu perangkat memegang kedua berkas temp; pemisahan nilai
  persediaan adalah batas berkas+akun, bukan batas kriptografis terhadap
  pemegang perangkat.

### 2. Kunci perangkat dan pairing

- Algoritma tanda tangan: **Ed25519** (tersedia di `cryptography ^2.9.0`,
  implementasi pure Dart `DartEd25519`; tanpa dependensi baru, tanpa channel
  native). Kunci privat di perangkat, kunci publik (32 byte hex) di DB Utama.
- Metadata perangkat di DB Utama (`paired_devices`): `device_id` (UUIDv7),
  `device_code` **tepat 4 karakter alfanumerik** (prefix nomor invoice, lihat
  `rules.md` §12), `allowed_role` (`cashier`|`warehouse`), `warehouse_id`,
  `sign_public_key`, `pairing_secret`, `paired_at`, `revoked_at`,
  `last_event_at`.
- **Pairing offline dua berkas** (tanpa jaringan):
  1. `O&A` membuat baris `paired_devices` + berkas `PSRPAIR1` berisi
     `device_id`, `device_code`, `allowed_role`, `warehouse_id`,
     `pairing_secret` (32 byte acak), `device_label`, `staff[]` (roster resmi
     Kelola Staf: `id`/`name` unik, peran wajib = `allowed_role`),
     `session_timeout_minutes`, `store_timezone` (opsional), dan verifier
     `pairing_pin`
     (`algo = pbkdf2-hmac-sha256`, iterasi dikunci 25.000, salt 16 byte, hash
     32 byte). PIN pairing diisi Admin saat membuat undangan dan **hanya** untuk
     impor/ekspor berkas pasangan; undangan lama tanpa field itu ditolak saat
     dibaca dengan pesan "Buat undangan baru".
  2. `C&W` memeriksa PIN pairing undangan **sebelum** menulis apa pun, membuat
     pasangan kunci Ed25519, menyimpan privat di penyimpanan aman perangkat
     (`flutter_secure_storage`: Android Keystore / Windows Credential Manager),
     menyimpan verifier PIN pairing + roster ke `local_settings`/`local_staff`
     temp, lalu menulis `PSRPAIR2` berisi kunci publik + HMAC-SHA256 atas
     payload dengan `pairing_secret`.
  3. `O&A` mengimpor `PSRPAIR2`, memverifikasi HMAC, menyimpan kunci publik,
     mengisi `paired_at`. `pairing_secret` tetap di DB Utama (terenkripsi
     SQLCipher) sebagai kunci amplop.
     Catatan implementasi Fase F: berkas temp `C&W` juga menyimpan salinan
     `pairing_secret` di `local_settings` (SQLCipher, DEK perangkat) karena
     perangkat harus menyegel `PSREV01` saat masih offline; DB Utama tetap
     pemilik otoritatif dan salinan temp tidak pernah dikirim ke perangkat lain.
- **Zona waktu toko ikut undangan (25 Des 2026).** `PSRPAIR1` juga membawa
  `store_timezone` (opsional; string yang dipahami `StoreOffset.parse`), dan
  `C&W` menulisnya ke `local_settings.store_timezone` saat pairing. Tanpa
  nilai itu POS temp tidak bisa menghitung tanggal kerja lokal sebelum paket
  katalog pertama tiba, sehingga katalog tampak kosong dan penjualan ditolak.
  Undangan lama tanpa field tetap terbaca; berkas yang terlanjur kosong
  dipulihkan lewat paket katalog (lihat §7).
- **Kunci tanda tangan instalasi `O&A` (25 Des 2026).** `O&A` membuat satu
  pasangan kunci Ed25519 per instalasi (seed 32 byte di
  `flutter_secure_storage` dengan kunci penyimpanan sendiri, terpisah dari
  seed perangkat `C&W`) dan menampilkan sidik jarinya di Pengaturan -> Info
  Sistem. Undangan `PSRPAIR1` membawa `owner_sign_public_key` (64 hex huruf
  kecil, **opsional**; undangan lama tanpa field tetap terbaca dan
  `format_version` tetap `1`). `C&W` menyimpannya di
  `local_settings.owner_sign_public_key` saat pairing, dan menghapusnya bila
  undangan baru tidak membawanya. Paket katalog balik ditandatangani kunci
  instalasi ini; `C&W` tanpa kunci tersimpan menolak impor katalog dan harus
  dipasangkan ulang. Restore/instal ulang `O&A` membuat kunci baru, jadi
  setiap `C&W` wajib dipasangkan ulang: itu **rotasi kunci terencana**, bukan
  bug.
- `device_code` wajib unik antar-`paired_devices` **dan** terhadap
  `settings.device_code` perangkat `O&A` (validasi domain, bukan `CHECK` lintas
  tabel).
- Pencabutan (`revoked_at`) berlaku untuk impor paket berikutnya. Paket dengan
  `created_at <= revoked_at` **tetap diterima** (data sah); paket setelahnya
  wajib masuk karantina dengan alasan `device_revoked`.
- Batas jujur: tanpa jaringan, pencabutan **tidak menghentikan** perangkat yang
  sudah diputus; ia hanya menolak impor. Perangkat telanjur diputus tetap bisa
  menjual sampai paketnya ditolak.

### 3. Amplop sync `PSREV01`

Satu berkas = satu batch perangkat untuk satu hari kerja.

- Tata letak (implementasi `lib/core/crypto/sync_envelope.dart`): magic
  `PSREV01` (7 byte) + versi format (1 byte, `1`) + panjang header JSON
  (4 byte big-endian) + header JSON (<= 1 MiB) + nonce 12 byte + ciphertext +
  tag 16 byte + signature Ed25519 64 byte.
- Kunci amplop: `HKDF-SHA256(pairing_secret, info = "posarus.sync.envelope.v1")`.
  AAD mengikat header kanonik sehingga header tidak bisa diubah tanpa memutus
  tag GCM.
- Header wajib memuat: versi format, `device_id`, `device_code`, `allowed_role`,
  `warehouse_id`, `business_date` (zona toko), `event_count`, `schema_version`
  berkas temp, `app_version`, `cipher_version`, `created_at`, `payload_sha256`.
- **Payload = daftar peristiwa kanonik**, bukan tabel SQL. Semua uang/qty
  `INTEGER`; waktu ISO-8601 UTC berakhiran `Z`; tidak ada `REAL`.
- Validasi impor, berurutan dan berhenti di kegagalan pertama: ukuran berkas
  (<= 64 MiB) -> header -> signature Ed25519 -> tag GCM -> `paired_devices`
  (perangkat dikenal, belum dicabut, `device_code` cocok) -> izin peran atas
  jenis event -> validasi bentuk event -> dedup `event_id` -> tulis karantina.
  Gagal 1 langkah = **tidak ada** yang ditulis.
- Amplop balik (`O&A` -> perangkat) memakai format sama dengan tanda tangan
  kunci `O&A`; isinya katalog resmi + `temp_entity_aliases` + status
  `pending_events` yang sudah diterima (`rules.md` §20.6).

### 4. Lapisan karantina di DB Utama

Paket `C&W` **tidak pernah** menulis langsung ke `products`, `product_units`,
`stock_movements`, atau `transactions`.

- `staging_events` + `staging_event_lines`: peristiwa diparkir dengan status
  `staged`, `approved`, `applied`, `rejected`, atau `quarantined`.
- `staging_products` + `staging_product_units`: usulan barang baru
  (`local_temp`) beserta seluruh satuannya (wajib tepat satu unit dasar
  `conversion_factor = 1`).
- **`new_product` bukan event terpisah**: barang baru masuk sebagai event
  `purchase` dengan `product_ref` sementara. Satu nota fisik = satu event, jadi
  tidak mungkin stok masuk tanpa produk atau produk tanpa stok.
- `temp_entity_aliases`: pemetaan ID sementara -> ID resmi saat digabung.
- `applied_events`: registry `event_id` **permanen dan append-only**. Ini satu-
  satunya penjaga dedup yang tidak boleh dipangkas retensi/cadangan lama; kalau
  hilang, kirim ulang pasca-restore menggandakan stok.
- ID sementara produk/satuan adalah UUIDv7 dan **dipakai ulang sebagai ID
  resmi** saat usulan dikonfirmasi, sehingga jalur normal tidak butuh alias.

### 5. Urutan replay, audit ulang, dan rollback

- Urutan replay **adalah kebenaran nilai**, bukan kosmetik. Total order wajib:
  `(business_date, created_at, type_priority, device_id, event_id)` dengan
  `type_priority`: barang masuk (purchase/adjustment positif) **sebelum**
  penjualan, `void_sale` tepat setelah penjualan yang dibatalkan.
- `staging_events.replay_seq` menyimpan posisi yang benar-benar dipakai saat
  batch diterapkan; `batch_closings` menyimpan ringkasan + aktor penyetuju.
- Batas jam perangkat: paket yang `|created_at - received_at| > 15 menit`
  masuk karantina `clock_skew` dan **tidak** ikut batch sampai admin
  menyetujui (bukti kasus "urutan salah" di AT-08: `stock_value` 108500 vs
  107333, laba 27500 vs 10833).
- Eksekusi **satu DB transaction**: buat/petakan master -> replay sesuai urutan
  -> `audit_log` + aktor -> status `staging_*` jadi `approved`/`applied` ->
  audit ulang otomatis -> `COMMIT`. Audit ulang wajib:
  `SUM(qty_delta)`, `SUM(value_delta)`, `PRAGMA foreign_key_check`, unik
  barcode, `qty <= 0 => stock_value = 0`, `stock_value >= 0`,
  `paid = total + change`, format invoice. Gagal 1 cek = **rollback seluruh
  batch**.
- Nilai jual tetap mengikuti `rules.md` §4 apa adanya (`costing.dart`); tidak
  ada aturan pembulatan baru.

### 6. Batch Closing dan 3 keputusan admin

- Peristiwa resmi menunggu aksi **Tutup Buku / Proses Batch Closing**, tidak
  masuk otomatis per berkas yang tiba lebih dulu.
- Admin/Pemilik memilih per item `staging_*`:
  1. **Konfirmasi jadi barang baru** — boleh mengedit salah ketik gudang
     (nama, kategori, faktor konversi, barcode, total nota, harga jual)
     **sebelum** konfirmasi, karena `stock_movements` append-only setelah masuk.
  2. **Gabungkan ke barang resmi** — tulis `temp_entity_aliases`, arahkan semua
     mutasi tertunda ke ID resmi.
  3. **Tolak / karantina** — wajib alasan + `audit_log`; baris tidak pernah
     dihapus diam-diam.
- Aturan operasional terkunci pemilik: **hanya `warehouse` yang boleh menambah
  barang baru**, dan barang baru baru boleh dijual setelah **closing toko +
  konfirmasi admin di DB Utama**. Kasus 1-2 pembeli sebelum closing = barang
  belum ada (ditunda ke hari berikutnya). Tidak ada sync katalog tengah hari.

### 7. Sinkron balik katalog

- Setelah batch `applied`, DB Utama menaikkan `settings.catalog_version` dan
  mengirim katalog resmi + `temp_entity_aliases` + daftar `event_id` yang
  diterima ke perangkat.
- Perangkat menandai `pending_events` beres: baris event **dihapus** setelah
  terkonfirmasi (Q7), `catalog` diperbarui (`local_temp` -> `synced`), dan
  koreksi admin diterapkan (mis. faktor `12` -> `10` mengubah `qty_base`).
- Registry ringan `sent_events(event_id, closing_id, sent_at)` **tanpa uang**
  tetap disimpan di perangkat untuk idempotensi kirim ulang.

**Implementasi paket katalog balik (25 Des 2026).** Paket kembali memakai
amplop `PSREV01` yang sama, **tanpa perubahan header atau `format_version`**:
field `device_id`/`device_code`/`allowed_role`/`warehouse_id` diisi identitas
perangkat `C&W` **penerima**, isi dienkripsi dengan `pairing_secret` perangkat
itu, dan tanda tangan memakai kunci instalasi `O&A` (§2). Karena itu `C&W`
menolak paket yang ditujukan ke perangkat/peran lain, dan verifikasi tanda
tangan memakai `owner_sign_public_key` yang tersimpan saat pairing. Paket yang
membawa `catalog_version` lebih lama dari berkas temp ditolak agar katalog
tidak mundur. `sent_events` ditulis idempoten (PK `event_id`) sehingga impor
ulang berkas yang sama tidak bentrok; antrean `pending_events` baru dipangkas
setelah katalog benar-benar diterapkan. Payload membawa `store_timezone` toko
(field opsional; paket lama tanpa field tetap diterima) dan `C&W`
menulisnya ke `local_settings` saat katalog diterapkan. Karena versi yang
**sama** tidak ditolak, perangkat yang sudah dipasangkan sebelum field ini
ada dapat memulihkan zona waktunya dengan mengimpor ulang **Katalog
terkini**, tanpa menunggu Tutup Buku. Nama berkas yang disarankan:
`<device_code>-katalog-<business_date>-Posarus.enc`; jenis berkas tetap
ditentukan header, bukan ekstensi.

**Katalog awal (bootstrap).** Perangkat `C&W` yang baru dipasangkan belum
punya peristiwa, jadi tidak ada batch `applied` yang bisa dikirim dan
katalognya kosong. Untuk itu Menu Audit `O&A` menawarkan **Katalog terkini**
saat perangkat belum punya hari kerja `applied`: snapshot katalog saat ini
dengan `sent_events` kosong, sehingga antrean perangkat tidak tersentuh dan
`catalog_version` yang dikirim adalah versi DB Utama saat itu. Ini satu kali
bootstrap per pemasangan, bukan sync tengah hari; paket katalog berikutnya
tetap hanya dibuat setelah Tutup Buku.

### 8. Void dua langkah (Q5)

- Kasir membatalkan penjualan hari itu dengan **PIN kasir sendiri** di `C&W`;
  struk ditandai batal dan event `void_sale` tercatat dengan aktor + waktu.
- Event `void_sale` masuk Menu Audit. Saat closing, admin **mengonfirmasi**;
  bila ditolak, penjualan tetap sah dan alasannya tercatat.
- Void penjualan yang **sudah** masuk buku besar (batch `applied`) tetap khusus
  `O&A` dengan PIN owner/admin (`rules.md` §9 lama tetap berlaku di sana).
- Batas jujur: kasir bisa membatalkan penjualan tanpa persetujuan seketika.
  Kontrolnya adalah jejak audit + konfirmasi closing, bukan pencegahan.

### 9. `auth_meta.json` v2 dan `PRAGMA rekey`

- Format v2: `schema_version: 2` dengan **daftar slot** (satu slot per akun
  pembuka DEK: Pemilik, Admin) + slot `recovery`. Setiap slot tetap memakai
  PBKDF2-HMAC-SHA256 600.000, HKDF berlabel `KEK`/`Auth Key`, AES-256-GCM
  nonce 12 byte acak. Semua slot membungkus **DEK yang sama**.
- Batas jujur: selama Admin memegang slot pembuka DEK yang sama, pembatasan
  fitur khusus Pemilik tetap RBAC + `audit_log`, bukan batas kriptografis.
- **`PRAGMA rekey` dipisah dari ganti kredensial.** Ganti kata sandi = bungkus
  ulang slot akun itu saja (DEK tetap). `rekey` (DEK baru untuk mencabut backup
  lama) hanya lewat aksi eksplisit Pemilik "Putar Kunci Data", yang wajib
  membungkus ulang **semua** slot dalam satu alur + `integrity_check`, dan
  mendokumentasikan bahwa backup lama tidak bisa dibuka lagi.
- Lockout per akun non-DEK di `auth_meta.json` bersifat plaintext dan bisa
  direset siapa pun yang memegang berkas; lockout akun pemegang slot dibaca
  dari DB setelah terbuka. Keduanya dicatat sebagai batas jujur.
- Migrasi v1 -> v2: berkas v1 dibaca sebagai satu slot `owner` lalu ditulis
  ulang sebagai v2 pada pembukaan berikutnya (aplikasi belum dirilis publik,
  jadi tidak ada beban kompatibilitas cadangan lama).

### 10. Autentikasi dan sesi `C&W` (Q4)

- Berkas temp dibuka **sekali** saat buka toko: Android lewat Buka Cepat
  Keystore bila tersedia, Windows lewat kata sandi perangkat + PBKDF2 600.000
  (hanya sekali, bukan per shift).
- **Kata sandi perangkat `C&W` bukan kata sandi database/admin `O&A`.** Di
  Windows, DEK berkas temp diturunkan langsung dari kata sandi perangkat
  (PBKDF2-HMAC-SHA256 600.000 + salt 16 byte **per berkas** `<role>.salt`;
  berkas baru meminta kata sandi dua kali, minimal 8 karakter). Di Android DEK
  acak 32 byte disimpan di Keystore sehingga tidak ada kata sandi perangkat.
  DB Utama tetap memakai DEK acak 32 byte yang dibungkus `auth_meta.json` (slot
  admin/recovery) dan tidak pernah dibuka `C&W`. Tidak ada pemulihan kata
  sandi perangkat: berkas temp yang kata sandinya hilang harus dibuat ulang.
- Ganti shift memakai akun lokal per perangkat (`local_staff`, `staff_id`
  resmi + PIN) dengan KDF cepat. Konstanta iterasi **dikunci pemilik 23 Des
  2026: `kCwPinPbkdf2Iterations = 25000`** (`lib/core/crypto/kdf.dart`).
- **PIN pairing != PIN pribadi.** PIN pairing dibuat Admin di undangan dan hanya
  dipakai untuk impor/ekspor berkas pasangan. Setelah pairing, staf roster
  membuat PIN pribadi di perangkat (dua isian); `C&W` menyimpan verifier PIN
  pairing di `local_settings` sehingga PIN pribadi yang sama dengan PIN pairing
  **ditolak secara kriptografis**. `O&A` tidak dapat memeriksa PIN pribadi
  (tidak pernah dikirim keluar), jadi pagar utamanya ada di perangkat `C&W`.
- Batas sesi perangkat berasal dari `settings.cw_session_timeout_minutes`
  `O&A` (1-720 menit, baku 15) dan dibawa undangan; perangkat yang sudah
  terpasang memakai nilai saat pairing sampai dipasangkan ulang dengan undangan
  baru.
  Bukti ukur release di Infinix Hot 40i `X6528B` (5 putaran): 25k = 949 ms,
  50k = 1.900 ms (mentok batas atas), 100k = 3.803 ms (gagal pita).
- Pita diterima: **500-2.000 ms** per verifikasi (koreksi pemilik 23 Des 2026
  atas usulan 250 ms yang tidak realistis). Model linier dari
  `kdf_pin_timing` 12.669 ms/600k (528/1.056/2.111 ms) ternyata ~1,8x lebih
  cepat dari perangkat nyata.
- `failed_attempts` + `locked_until` wajib, ambang 5, backoff 5-60 menit,
  di-update atomik (pola `rules.md` §17).
- Durasi sesi perangkat dapat diatur Admin/Pemilik (`settings.
  cw_session_timeout_minutes`, default 15, disinkron ke berkas temp). Sesi
  wajib ditutup pada `closing_cutoff` dan saat ganti peran.

### 11. Fase kerja dan pintu keluar

| Fase | Isi | Pintu keluar |
|---|---|---|
| A | ADR ini + revisi `architecture.md`, `rules.md`, `acceptance_tests.md`, `threat_model.md`, `PROGRESS.md` (dokumen saja) | Dokumen terkunci sinkron; **tidak ada** perubahan kode/skema |
| B | `schema_v2.sql`+`.md` v005 + migrator + lapisan kripto (`Ed25519` signer, amplop `PSREV01`) + spike KDF | `test/db` + `test/crypto` lolos; `schema_contract_test` menerima v005 |
| C | `lib/domain/sync/`: replay engine + audit ulang + rollback | AT-08/AT-09 lolos dengan vektor terkunci |
| D | `C&W`: berkas temp, POS offline, `pending_events`, `local_staff` | AT-07 (izin peran + revoked) + uji POS |
| E | `O&A`: Menu Audit, Batch Closing, sinkron balik | AT-07 siklus penuh + AT-09 |
| F | Pairing/kunci perangkat, build (Android 2 APK, Windows satu aplikasi/scheme), uji fisik | Uji fisik Infinix + `flutter build` kedua entry point |

Status 23 Des 2026: **A ✅, B ✅, C ✅, D ✅, E ✅** (tes `test/db` +
`test/crypto` + `test/domain/sync` + berkas temp `C&W` lolos; spike KDF sudah
diukur di Infinix `X6528B` dan konstanta PIN `C&W` dikunci 25.000 iterasi;
AT-08/AT-09 terbukti di tes; berkas temp + POS offline `C&W` terbukti di tes;
Menu Audit `O&A` + impor amplop + Batch Closing + sinkron balik katalog
terbukti di tes, termasuk siklus penuh AT-07 tanpa pairing fisik karena kunci
publik perangkat ditanam di tes). **F ⬜ sebagian:** pairing `PSRPAIR1/2`
(Ed25519 + HMAC), dua entry point (`main_owner.dart`, `main_cw.dart`), layar
pairing/PIN/beranda `C&W`, dan dialog undangan di Menu Audit sudah ada serta
lolos tes repo; dua APK Android dan dua build Windows (satu aplikasi, scheme/root
berbeda) sudah dibuat; sisa pintu keluar F = uji fisik Infinix Hot 40i.

Versi: perubahan besar, **`0.14.0-alpha+13`** (disetujui pemilik 23 Des 2026;
build number +1).

## Konsekuensi

- `docs/schema_v2.sql` sekarang berisi v005 dan migrator naik ke
  `currentSchemaVersion = v005Version`; `schema_contract_test` membandingkan
  berkas itu dengan statement migrator v001-v005 (20 tabel, 17 indeks,
  19 trigger). Rilis `0.12.0-alpha+11` di perangkat belum memuat kode yang
  memakai tabel karantina.
- `rules.md` §4 (enam aturan `stock_value`) **tidak berubah**; replay hanya
  memanggil `costing.dart` dengan urutan yang benar.
- `docs/architecture.md` §11 wajib menambah batas jujur baru (perangkat C&W
  memegang dua berkas temp, pencabutan tidak menghentikan perangkat, Admin
  memegang slot DEK yang sama).
- RBAC: peran Gudang kehilangan "lihat nilai persediaan" dan "kelola produk
  resmi" (menjadi usul barang baru); Kasir mendapat void lokal dua langkah.
  Perubahan **kode** matriks (`staff_roles.dart`, `role_home_config.dart`)
  masuk Fase D; `rules.md` §9.1 sudah diperbarui di Fase A.
- Nomor invoice tetap `{kode perangkat 4}-{yymmdd zona toko}-{urutan}`; kode
  perangkat `C&W` berasal dari `paired_devices.device_code`, bukan dipilih
  kasir.

## Lampiran A: DDL v005 (sudah diterapkan; sumber utama `docs/schema_v2.sql`)

Blok di bawah adalah **ringkasan usulan awal** Fase A. DDL final sudah masuk
`docs/schema_v2.sql` bagian v005 dan migrator `v005_sync_staging.dart`; bila ada
perbedaan, berkas skema yang menang. Perbedaan yang disetujui saat Fase B:

- `staging_events.counterparty_warehouse_id` (FK `warehouses`, `NULL`, wajib
  berbeda dari `warehouse_id` untuk event `transfer`) dan jenis event
  `transfer` ditambahkan agar skema transfer siap walau aturannya bertahap.
- `paired_devices.sign_public_key` boleh `NULL` sampai `PSRPAIR2` diimpor,
  dengan `CHECK ((sign_public_key IS NULL) = (paired_at IS NULL))`.
- `applied_events.event_type` menerima `transfer` seperti `staging_events`.

```sql
CREATE TABLE paired_devices (
    id               TEXT    PRIMARY KEY NOT NULL,
    device_code      TEXT    NOT NULL UNIQUE
                     CHECK (length(device_code) = 4
                            AND device_code NOT GLOB '*[^0-9A-Za-z]*'),
    label            TEXT,
    allowed_role     TEXT    NOT NULL CHECK (allowed_role IN ('cashier', 'warehouse')),
    warehouse_id     TEXT    NOT NULL REFERENCES warehouses (id) ON DELETE RESTRICT,
    sign_algo        TEXT    NOT NULL DEFAULT 'ed25519' CHECK (sign_algo = 'ed25519'),
    sign_public_key  TEXT    CHECK (sign_public_key IS NULL
                                    OR (length(sign_public_key) = 64
                                        AND sign_public_key NOT GLOB '*[^0-9a-f]*')),
    pairing_secret   TEXT    NOT NULL
                     CHECK (length(pairing_secret) = 64
                            AND pairing_secret NOT GLOB '*[^0-9a-f]*'),
    paired_at        TEXT,
    revoked_at       TEXT,
    last_event_at    TEXT,
    created_at       TEXT    NOT NULL,
    updated_at       TEXT    NOT NULL,
    CHECK ((sign_public_key IS NULL) = (paired_at IS NULL))
) STRICT;

CREATE TABLE batch_closings (
    id            TEXT    PRIMARY KEY NOT NULL,
    business_date TEXT    NOT NULL,
    status        TEXT    NOT NULL DEFAULT 'open'
                          CHECK (status IN ('open', 'applied', 'rejected')),
    opened_by     TEXT    REFERENCES staff_users (id) ON DELETE RESTRICT,
    approved_by   TEXT    REFERENCES staff_users (id) ON DELETE RESTRICT,
    applied_at    TEXT,
    event_count   INTEGER NOT NULL DEFAULT 0 CHECK (event_count >= 0),
    device_count  INTEGER NOT NULL DEFAULT 0 CHECK (device_count >= 0),
    note          TEXT,
    created_at    TEXT    NOT NULL,
    updated_at    TEXT    NOT NULL,
    CHECK (status <> 'applied'
           OR (approved_by IS NOT NULL AND applied_at IS NOT NULL))
) STRICT;

CREATE TABLE staging_events (
    event_id       TEXT    PRIMARY KEY NOT NULL,
    device_id      TEXT    NOT NULL REFERENCES paired_devices (id) ON DELETE RESTRICT,
    event_type     TEXT    NOT NULL
                   CHECK (event_type IN ('sale', 'purchase', 'void_sale',
                                         'adjustment', 'transfer')),
    business_date  TEXT    NOT NULL,
    created_at     TEXT    NOT NULL,
    received_at    TEXT    NOT NULL,
    warehouse_id   TEXT    NOT NULL REFERENCES warehouses (id) ON DELETE RESTRICT,
    counterparty_warehouse_id TEXT REFERENCES warehouses (id) ON DELETE RESTRICT,
    staff_id       TEXT    REFERENCES staff_users (id) ON DELETE RESTRICT,
    invoice_number TEXT,
    payment_method TEXT    CHECK (payment_method IS NULL
                                 OR payment_method IN ('cash', 'qris', 'transfer')),
    total_amount   INTEGER CHECK (total_amount IS NULL OR total_amount >= 0),
    paid_amount    INTEGER CHECK (paid_amount IS NULL OR paid_amount >= 0),
    change_amount  INTEGER CHECK (change_amount IS NULL OR change_amount >= 0),
    total_bayar    INTEGER CHECK (total_bayar IS NULL OR total_bayar >= 0),
    void_ref_id    TEXT,
    reason         TEXT,
    closing_id     TEXT    REFERENCES batch_closings (id) ON DELETE RESTRICT,
    status         TEXT    NOT NULL DEFAULT 'staged'
                   CHECK (status IN ('staged', 'approved', 'applied',
                                     'rejected', 'quarantined')),
    replay_seq     INTEGER CHECK (replay_seq IS NULL OR replay_seq >= 1),
    payload_sha256 TEXT    NOT NULL CHECK (length(payload_sha256) = 64),
    reject_reason  TEXT,
    -- Penjaga bentuk per jenis event.
    CHECK (event_type <> 'sale'
           OR (invoice_number IS NOT NULL AND staff_id IS NOT NULL
               AND payment_method IS NOT NULL AND total_amount IS NOT NULL
               AND paid_amount IS NOT NULL AND change_amount IS NOT NULL
               AND paid_amount = total_amount + change_amount)),
    CHECK (event_type <> 'purchase' OR total_bayar IS NOT NULL),
    CHECK (event_type <> 'void_sale' OR void_ref_id IS NOT NULL),
    CHECK (event_type <> 'adjustment' OR NULLIF(trim(reason), '') IS NOT NULL),
    CHECK (event_type <> 'transfer'
           OR (counterparty_warehouse_id IS NOT NULL
               AND counterparty_warehouse_id <> warehouse_id)),
    CHECK (event_type <> 'transfer'
           OR (payment_method IS NULL AND total_amount IS NULL
               AND paid_amount IS NULL AND change_amount IS NULL
               AND total_bayar IS NULL AND invoice_number IS NULL)),
    CHECK (status <> 'rejected' OR NULLIF(trim(reject_reason), '') IS NOT NULL),
    CHECK (replay_seq IS NULL OR status = 'applied')
) STRICT;

CREATE TABLE staging_event_lines (
    event_id          TEXT    NOT NULL REFERENCES staging_events (event_id) ON DELETE RESTRICT,
    line_no           INTEGER NOT NULL CHECK (line_no >= 1),
    product_id        TEXT    REFERENCES products (id) ON DELETE RESTRICT,
    temp_product_id   TEXT,
    unit_id           TEXT    REFERENCES product_units (id) ON DELETE RESTRICT,
    temp_unit_id      TEXT,
    unit_name         TEXT,
    conversion_factor INTEGER NOT NULL CHECK (conversion_factor > 0),
    qty               INTEGER NOT NULL CHECK (qty > 0),
    unit_price        INTEGER NOT NULL DEFAULT 0 CHECK (unit_price >= 0),
    line_total        INTEGER NOT NULL DEFAULT 0 CHECK (line_total >= 0),
    note              TEXT,
    PRIMARY KEY (event_id, line_no),
    CHECK ((product_id IS NULL) <> (temp_product_id IS NULL)),
    CHECK ((unit_id IS NULL) <> (temp_unit_id IS NULL)),
    CHECK (line_total = qty * unit_price)
) STRICT;

CREATE TABLE staging_products (
    id                TEXT    PRIMARY KEY NOT NULL,
    device_id         TEXT    NOT NULL REFERENCES paired_devices (id) ON DELETE RESTRICT,
    name              TEXT    NOT NULL,
    category          TEXT,
    status            TEXT    NOT NULL DEFAULT 'pending'
                      CHECK (status IN ('pending', 'approved', 'merged', 'rejected')),
    official_product_id TEXT   REFERENCES products (id) ON DELETE RESTRICT,
    event_id          TEXT    REFERENCES staging_events (event_id) ON DELETE RESTRICT,
    closing_id        TEXT    REFERENCES batch_closings (id) ON DELETE RESTRICT,
    reject_reason     TEXT,
    created_at        TEXT    NOT NULL,
    received_at       TEXT    NOT NULL,
    CHECK (status <> 'rejected' OR NULLIF(trim(reject_reason), '') IS NOT NULL),
    CHECK (status <> 'merged' OR official_product_id IS NOT NULL)
) STRICT;

CREATE TABLE staging_product_units (
    id                TEXT    PRIMARY KEY NOT NULL,
    temp_product_id   TEXT    NOT NULL REFERENCES staging_products (id) ON DELETE RESTRICT,
    name              TEXT    NOT NULL,
    barcode           TEXT,
    conversion_factor INTEGER NOT NULL CHECK (conversion_factor > 0),
    is_base_unit      INTEGER NOT NULL DEFAULT 0 CHECK (is_base_unit IN (0, 1)),
    sell_price        INTEGER NOT NULL DEFAULT 0 CHECK (sell_price >= 0),
    created_at        TEXT    NOT NULL,
    CHECK (is_base_unit = 0 OR conversion_factor = 1)
) STRICT;

CREATE UNIQUE INDEX idx_staging_product_units_barcode
    ON staging_product_units (barcode) WHERE barcode IS NOT NULL;

CREATE UNIQUE INDEX idx_staging_product_units_one_base
    ON staging_product_units (temp_product_id) WHERE is_base_unit = 1;

CREATE TABLE temp_entity_aliases (
    temp_id     TEXT    PRIMARY KEY NOT NULL,
    entity_type TEXT    NOT NULL CHECK (entity_type IN ('product', 'unit')),
    official_id TEXT    NOT NULL,
    device_id   TEXT    NOT NULL REFERENCES paired_devices (id) ON DELETE RESTRICT,
    event_id    TEXT    REFERENCES staging_events (event_id) ON DELETE RESTRICT,
    created_at  TEXT    NOT NULL,
    approved_by TEXT    REFERENCES staff_users (id) ON DELETE RESTRICT
) STRICT;

CREATE TABLE applied_events (
    event_id     TEXT    PRIMARY KEY NOT NULL,
    device_id    TEXT    NOT NULL REFERENCES paired_devices (id) ON DELETE RESTRICT,
    event_type   TEXT    NOT NULL
                 CHECK (event_type IN ('sale', 'purchase', 'void_sale',
                                       'adjustment', 'transfer')),
    closing_id   TEXT    NOT NULL REFERENCES batch_closings (id) ON DELETE RESTRICT,
    replay_seq   INTEGER NOT NULL CHECK (replay_seq >= 1),
    applied_at   TEXT    NOT NULL
) STRICT;
```

Trigger yang menyertai v005 (Fase B): `applied_events` dan
`temp_entity_aliases` menolak `UPDATE`/`DELETE`; `staging_events` menolak
`DELETE` (karantina tidak boleh hilang diam-diam); `paired_devices` mengunci
identitas dan hanya boleh `UPDATE` pada pengisian kunci publik/`paired_at` dari
`NULL`, `revoked_at` pertama, `last_event_at`, dan `updated_at`.

Kunci `settings` baru: `catalog_version` (integer sebagai teks, default `1`),
`cw_session_timeout_minutes` (default `15`), `closing_cutoff` (HH:MM zona toko,
default `23:59`).
