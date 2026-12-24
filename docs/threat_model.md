# Threat model posarus (ringkas, pra-1.0)

- **Status:** Hidup; diperbarui 25 Desember 2026 (ADR `0006`, Track Pemisahan 2
  Aplikasi — **Fase A–G ada di repo; jalur berkas `.enc` aktif, belum diuji
  alur penuh di perangkat dan belum dirilis**).
- **Lingkup:** aplikasi kasir standalone Android + Windows, offline-strict.
  Backend, cloud sync, mode LAN, dan printer thermal belum ada pada rilis
  `0.12.0`. Rilis berikutnya memisahkan aplikasi `O&A` (Pemilik/Admin, DB
  Utama) dan `C&W` (Kasir/Gudang, berkas temp DB) sesuai ADR `0006`; fase 1
  transport tetap berkas fisik tanpa jaringan. Buka Cepat hanya aktif di
  Android; Windows tetap kata sandi.
- **Rujukan:** `docs/architecture.md` §5.1, §6, §11; `docs/rules.md` §9.1, §17,
  §20; `docs/adr/0001`-`0006`.

## 1. Aset utama

| Aset | Mengapa penting |
|---|---|
| Database toko (`posarus.db`) | Transaksi, item, stok, modal/HPP, nomor HP pelanggan, `audit_log` |
| Backup `.enc` (`PSRBAK01`) | Salinan penuh data; sering disalin ke luar perangkat |
| `auth_meta.json` | Pembungkus DEK slot `admin`/`recovery` (salt, nonce, ciphertext) |
| Kata sandi admin + recovery key | Satu-satunya jalan membuka DEK; recovery key hilang = data hilang |
| DEK 32 byte | Kunci SQLCipher; hidup di RAM selama sesi, atau di vault perangkat hanya bila Buka Cepat aktif |
| PIN staf + `failed_attempts` | Otorisasi void/koreksi dan jejak audit, bukan enkripsi |
| Entri vault Buka Cepat (Android Keystore) | DEK 32 byte yang dilindungi kunci layar/biometrik; setara kunci data toko bagi pemegang perangkat |
| `fast_unlock_offer_state.json` | Non-rahasia: `offers_shown`/`done`; tidak boleh memuat DEK/kredensial |
| Log/ekspor diagnostik | Performa KDF, kode error; tidak boleh memuat rahasia/data pelanggan |
| Berkas temp `C&W` (`cashier.db`, `warehouse.db`) | Katalog, antrean peristiwa, PIN lokal; berkas kasir tidak memuat harga beli/modal |
| Kunci privat Ed25519 perangkat + `pairing_secret` | Membuktikan paket sync berasal dari perangkat resmi; secret juga kunci amplop |
| Kunci privat Ed25519 instalasi `O&A` | Menandatangani paket katalog balik; kunci publiknya dibawa undangan pairing agar `C&W` bisa memverifikasi |
| Paket sync `PSREV01` | Data peristiwa harian yang berpindah antarperangkat lewat berkas fisik |

## 2. Aktor ancaman realistis (perangkat warung)

1. **Pencuri perangkat/berkas** — mencuri HP, laptop, atau menyalin folder
   backup dari flashdisk/cloud pribadi.
2. **Orang dalam yang penasaran** — kasir/staf lain yang memegang perangkat
   dalam keadaan sesi terbuka, atau mencoba PIN orang lain.
3. **Malware oportunistik** pada perangkat tidak di-root — mencuri berkas,
   memata-matai layar, atau menekan tombol.
4. **Kesalahan pengguna** — restore paket salah, salah pilih berkas, lupa
   recovery key, menutup aplikasi saat menulis.
5. **Kehilangan daya/kerusakan media** — listrik mati, WAL belum checkpoint,
   penyimpanan penuh.

Di luar lingkup: penyerang dengan akses fisik tingkat chip, perangkat yang
sudah di-root/di-jailbreak dengan malware aktif, penyadapan hardware, dan
paksaan fisik terhadap pemilik.

## 3. Mitigasi yang sudah aktif

- **Enkripsi at-rest penuh.** SQLCipher 4 dengan raw hex DEK; setiap buka DB
  memverifikasi `PRAGMA cipher_version` dan berhenti bila build jatuh ke SQLite
  biasa (tanpa fallback diam-diam). Header file bukan `SQLite format 3`.
- **Kunci tidak diturunkan langsung dari kata sandi.** PBKDF2-HMAC-SHA256
  600.000 iterasi + HKDF berlabel + AES-256-GCM (nonce acak 12 byte) membungkus
  DEK di `auth_meta.json`. Ganti kata sandi hanya membungkus ulang DEK.
- **Dua jalur pemulihan.** Slot `admin` dan `recovery` membungkus DEK yang sama;
  recovery key ditampilkan sekali. Tidak ada backdoor dan tidak ada pemulihan
  tanpa salah satu kredensial.
- **DEK hanya di RAM.** `AppSession` memegang buffer DEK, `withDekHex()`
  ditandai `@internal`, dan `lock()` menutup DB serta menolkan buffer. UI tidak
  pernah menerima DEK. Buka Cepat adalah satu-satunya pengecualian yang
  disengaja: DEK 32 byte disimpan di secure storage perangkat hanya setelah
  opt-in eksplisit, dan tidak pernah keluar dari lapisan domain.
- **Buka Cepat terpisah dari `auth_meta.json`.** Entri DEK di namespace
  `posarus_device_vault_v1` (kunci `posarus.device_vault.entry.v1`) memakai
  `AndroidOptions.biometric(... enforceBiometrics: true,
  requireBiometricsPerOperation: true, requireBiometricConfirmation: true,
  biometricType: AndroidBiometricType.biometricOrDeviceCredential,
  resetOnError: true)`; status non-rahasia di `posarus_device_vault_meta_v1`
  (kunci `posarus.device_vault.enabled.v1`/`posarus.device_vault.present.v1`).
  Jalur hapus (`clear()`) memakai opsi non-enforcing (`enforceBiometrics:
  false`) sehingga tidak pernah memunculkan prompt; `store`/`read`/`hasEntry`
  tetap memakai opsi penuh.
- **Pengikat SHA-256 byte mentah `auth_meta.json`.** Entri hanya dipakai bila
  pengikat cocok; ganti kata sandi admin, setup toko baru, reset recovery key,
  atau restore `.enc` menghapus/membatalkan entri lama. Kegagalan vault selalu
  berujung pada login kata sandi admin, tanpa fallback diam-diam.
- **Opt-in eksplisit + konfirmasi kata sandi.** Satu toggle di Pengaturan,
  diverifikasi di domain lewat `unwrapDek`; menyalakan menyimpan DEK pada
  operasi yang sama, mematikan menjalankan `setOptedIn(false)` lalu `clear()`.
  Status login tidak membuka namespace biometrik saat opt-in mati, sehingga
  tidak ada prompt liar setelah "Lewati"/Keluar/Kunci/restore.
- **Prompt otomatis dibatasi.** Hanya bila
  `supported && optedIn && hasEntry && !entryInvalid`, sekali per layar login,
  dan hanya dijadwalkan ulang setelah `paused`/`hidden` -> `resumed`.
- **Non-Android tertutup.** Windows/host melaporkan
  `DeviceVaultUnavailableCode.platform`; tidak ada vault dan tidak ada
  penyimpanan DEK di disk.
- **Backup terenkripsi + terverifikasi.** Snapshot `VACUUM INTO`, paket
  `PSRBAK01`, kunci paket dari HKDF(DEK), AAD mengikat header, manifest berisi
  hash/jumlah transaksi/`cipher_version`. Restore memakai file temp,
  `integrity_check`, cocokkan manifest, backup DB lama otomatis, swap, lalu
  audit cache + `foreign_key_check`.
- **Cadangan pengaman pra-restore.** `pre_restore_*.enc` dibuat sebelum swap;
  bila gagal, pengguna harus menyetujui risiko secara eksplisit.
- **Ekspor `.enc` tanpa membuka isi.** Aksi **Ekspor (.enc)** menyalin berkas
  terenkripsi ke lokasi pilihan pengguna (SAF Android lewat
  `flutter_file_dialog`, dialog simpan Windows lewat `file_selector`) setelah
  memvalidasi ukuran <= 128 MiB dan header paket. Tidak ada izin penyimpanan
  baru, tidak ada dekripsi, dan tidak ada pemicu vault biometrik.
- **Batas masukan.** Berkas pratinjau > 128 MiB ditolak sebelum dibaca penuh;
  panjang header/manifest dibatasi 1 MiB; pesan error ke UI/log disanitasi.
- **PIN + backoff.** PIN staf memakai salt per user, verifikasi constant-time,
  dan `failed_attempts`/`locked_until` atomik. Void penjualan wajib PIN admin.
  PIN adalah otorisasi UI + audit, bukan lapisan enkripsi.
- **RBAC 4 peran ditegakkan di lapisan layanan.** Token `owner`, `admin`,
  `warehouse`, `cashier` memetakan kapabilitas secara deny by default;
  `requireCapability` menolak aksi di luar matriks sebelum validasi/penulisan.
  Menyembunyikan menu di UI bukan pengganti guard ini.
- **Deny by default saat staf belum dipilih.** Sesi yang dibuka kata
  sandi/recovery/Buka Cepat tetap wajib memilih operator bila ada lebih dari
  satu staf aktif; tanpa staf aktif, operasi produk/stok/POS/laporan/cadangan/
  pengaturan/staf ditolak. Daftar nama staf tetap boleh dibaca untuk pemilih.
- **Pemisahan DEK dan identitas operator.** PIN staf tidak membuka DEK dan
  tidak menaikkan peran. Void yang diajukan kasir diotorisasi PIN owner/admin
  pemegang sesi, dan `approved_by` mencatat pemegang sesi tersebut. Ganti kata
  sandi toko, restore, retensi cadangan, dan kelola staf tetap khusus Pemilik.
- **Batas jujur RBAC.** Pemegang file DB + DEK tetap dapat mengubah
  `staff_users.role`/PIN/data di luar aplikasi. RBAC menegakkan alur aplikasi
  dan jejak audit, bukan anti-tamper kriptografis terhadap pemilik kunci.
- **Buku besar append-only.** Trigger menolak `UPDATE`/`DELETE` pada mutasi,
  transaksi, item, transfer completed, dan `audit_log`; koreksi lewat mutasi
  cermin. Audit cache dijalankan sebelum backup dan setelah restore.
- **Diagnostik tersanitasi.** Hanya field allowlist (kode event, versi skema,
  OS, durasi, kode error). Tidak ada nama toko/pelanggan, path, kata sandi,
  PIN, recovery key, DEK, atau pesan exception mentah.
- **Tanpa jaringan.** Aplikasi 0.8 tidak membuka koneksi keluar; tidak ada akun,
  telemetri, atau sinkronisasi.

## 3a. Desain mitigasi Track Pemisahan 2 Aplikasi (ADR `0006`, jalur berkas aktif di repo)

Bagian ini **belum diuji alur penuh di perangkat dan belum dirilis**. Fase B
sudah menaruh primitif `Ed25519` + amplop `PSREV01` dan tabel karantina v005;
Fase C–G sekarang memakai jalur impor/closing, ekspor amplop dari beranda
`C&W`, dan paket katalog balik bertanda tangan `O&A`.

- **Data sensitif tidak ikut ke perangkat staf.** `stock_value`/`last_cost`,
  laba, laporan omzet, cadangan `.enc`, dan Pengaturan hanya ada di DB Utama
  aplikasi `O&A`. `C&W` memakai dua berkas temp DB terpisah; berkas kasir tidak
  pernah memuat harga beli/modal.
- **Perangkat terdaftar + tanda tangan Ed25519.** Paket sync wajib lolos
  verifikasi signature dengan kunci publik di `paired_devices`, cocok
  `device_code`, belum dicabut, lalu lolos izin peran atas jenis event.
  Enkripsi amplop AES-256-GCM dengan HKDF(`pairing_secret`) + AAD header.
- **Katalog balik ditandatangani identitas instalasi `O&A`.** Kunci privat
  Ed25519 dibuat sekali per instalasi di penyimpanan aman `O&A` (bukan seed
  perangkat `C&W`); kunci publiknya ikut undangan `PSRPAIR1` dan disimpan
  `C&W` saat pairing. `C&W` menolak paket katalog yang bukan untuk
  perangkat/peran itu, yang tanda tangannya tidak cocok, atau yang
  `catalog_version`-nya lebih lama. Tanpa kunci tersimpan, perangkat harus
  dipasangkan ulang. Sidik jari kunci tampil di Pengaturan -> Info Sistem agar
  pemilik bisa membandingkan identitas `O&A` yang sedang dipasangkan.
- **Karantina, bukan tulis langsung.** Paket hanya menulis `staging_*`; buku
  besar ditulis oleh Batch Closing dalam satu DB transaction, dengan audit
  ulang (`SUM`, `foreign_key_check`, barcode unik, invarian nilai) dan rollback
  total bila satu cek gagal.
- **Dedup permanen.** `applied_events` append-only dan tidak ikut dipangkas
  retensi; kirim ulang berkas aman.
- **Urutan deterministik.** Replay memakai total order
  `(business_date, created_at, type_priority, device_id, event_id)` +
  `replay_seq` tersimpan; jam perangkat yang menyimpang > 15 menit masuk
  karantina.
- **Void dua langkah.** Kasir membatalkan dengan PIN sendiri; admin wajib
  mengonfirmasi saat closing, jejaknya di `audit_log`.
- **Purge sesuai permintaan pemilik.** Baris event dihapus setelah closing
  terkonfirmasi; nilai persediaan tidak pernah hidup di perangkat staf.

## 4. Risiko yang sengaja ditunda ke pra-1.0

| Risiko | Alasan ditunda | Rencana |
|---|---|---|
| **Kunci layar perangkat menjadi pagar data (Buka Cepat)** | Opt-in eksplisit; PIN/kata sandi perangkat sering lebih lemah dari kata sandi admin, dan perangkat bersama membuat satu kunci layar membuka toko | Diterima sebagai batas jujur + teks batas di UI; rencana RBAC membatasi Buka Cepat hanya Owner/Admin pada ponsel kasir bersama |
| **Prompt biometrik berulang 3x setelah kunci layar baru dipasang** | Kemungkinan beberapa operasi plugin berurutan dengan `requireBiometricsPerOperation: true`; belum diukur ulang di perangkat | Ukur di perangkat nyata; jangan turunkan `enforceBiometrics`/`requireBiometricsPerOperation` pada entri DEK |
| **Verifikasi restore `.enc` saat Buka Cepat aktif** | Jalur kode sudah menghapus entri + mematikan opt-in, tetapi belum diuji pada perangkat yang masih punya entri lama | Uji di perangkat: pastikan entri terhapus, DEK di-zero, dan login kata sandi menyiapkan ulang |
| **Ekspor `.enc` ke luar folder aplikasi (risiko minor sisa)** | Ekspor sudah tersedia dan memitigasi jalur lama: hanya salinan `.enc` terenkripsi (tanpa membuka isi), validasi ukuran <= `kMaxBackupFileBytes` + header paket sebelum dialog, tolak menimpa berkas sumber di Windows, tanpa izin penyimpanan lama, dan tanpa memicu vault biometrik. Sisa risiko: `Log.d` native `flutter_file_dialog` mencetak path/nama berkas ekspor ke logcat (tanpa isi berkas atau kunci) | Jaga nama berkas ekspor bebas nama toko/data pelanggan; plugin resmi tidak diubah |
| **Bug 1st-run/2nd-run Buka Cepat setelah aktivasi Tawaran #1/#2** | Aktivasi dari halaman/dialog tawaran lalu Keluar/Kunci tanpa restart: halaman kunci tampil tetapi sesi di RAM masih terbuka, sehingga tombol biometrik langsung masuk tanpa verifikasi ulang; normal lagi setelah restart | Audit `file:baris` status sesi di RAM dan autentikasi plugin pada proses yang sama; jangan menurunkan `requireBiometricsPerOperation` |
| **Windows Hello / Buka Cepat Windows** | Adapter vault hanya Android; Windows melaporkan `platform` dan tetap PBKDF2 600k | Ditunda sampai ada adapter Windows yang teruji |
| **Kalibrasi KDF PIN** | PIN utama masih memakai 600.000 iterasi dan jumlah iterasi belum disimpan di `PinRecord`. Ukur rilis `0.9.0-alpha` di Infinix X6528B: **12.669 ms/600k**. Ukur 23 Des 2026 (release, 5 putaran): **25k = 949 ms, 50k = 1.900 ms, 100k = 3.803 ms**; PIN `C&W` **dikunci 25.000 iterasi**, target lama "PIN utama < 0,5 dtk" tidak realistis | Simpan parameter iterasi di `PinRecord` untuk PIN utama; jangan menurunkan iterasi diam-diam |
| **Pencabutan perangkat tanpa jaringan** | `paired_devices.revoked_at` hanya dicek saat impor berkas; perangkat yang sudah diputus tetap bisa menjual sampai paketnya ditolak | Diterima sebagai batas jujur track; fase LAN/cloud mengurangi jendela waktu |
| **Satu perangkat `C&W` memegang dua berkas temp** | Perangkat kasir/gudang boleh bergantian peran asal beda akun; berkas kasir tidak memuat harga beli, tetapi perangkat menyimpan kedua berkas | Batas berkas + akun; jangan menaruh `stock_value`/harga beli di berkas kasir |
| **Kasir membatalkan penjualan sendiri** | Void lokal dengan PIN kasir mempercepat layanan; risiko penyalahgunaan ditutup jejak audit + konfirmasi admin saat closing, bukan pencegahan seketika | ADR `0006` §8; AT-07/AT-09 menguji alasan penolakan tercatat |
| **`pairing_secret` tersimpan di DB Utama** | Kunci amplop simetris diperlukan kedua sisi; DB Utama sudah terenkripsi SQLCipher | Rotasi secret pada re-pair/pencabutan; fase LAN dinilai ulang (X25519 tersedia bila perlu) |
| **Restore/instal ulang `O&A` membuat kunci tanda tangan baru** | Seed kunci instalasi hidup di penyimpanan aman perangkat, bukan di backup `.enc`; setiap `C&W` yang dipasangkan dengan kunci lama tidak bisa memverifikasi paket katalog baru | Diterima sebagai rotasi kunci terencana: tampilkan sidik jari di Info Sistem, jelaskan di UI, dan minta setiap `C&W` dipasangkan ulang; jangan menambahkan jalur tanpa tanda tangan |
| **Asesmen keamanan independen** | Belum ada anggaran/waktu sebelum pilot | Dilakukan sebelum 1.0; temuan kritis/tinggi wajib tuntas |
| **Hash-chained audit log** | Butuh desain keyed hash/anchoring dan pemulihan | Spike kecil di 1.x |
| **Anti-tamper kriptografis** | Pemegang DB + DEK tetap dapat mengubah data/trigger | Diterima sebagai batas jujur; `audit_log` hanya jejak aplikasi |
| **Zeroisasi `String`** | Kata sandi/PIN/recovery key immutable di Dart; salinan GC di luar kendali | Didokumentasikan; buffer `Uint8List` yang terjangkau sudah dinolkan |
| **Malware/root dan akses fisik chip** | Di luar lingkup aplikasi | Ditolak sebagai risiko yang tidak dapat dimitigasi murni di aplikasi |
| **Cold start Android** | Angka ~8 dtk masih dari `app-debug.apk` (bias debug) | Ukur ulang pada `apk --release` bertanda tangan sebelum pilot 1-3 toko |

## 5. Asumsi dan batas jujur

- Enkripsi melindungi berkas saat aplikasi tertutup. Setelah sesi terbuka,
  data berada di memori proses dan dapat dibaca malware dengan hak akses yang
  memadai.
- PIN bukan enkripsi. Siapa pun yang memegang DB + DEK dapat membuka data dan
  memodifikasi PIN/role.
- Buka Cepat memindahkan pagar ke kunci layar/biometrik OS. Setelah opt-in,
  siapa pun yang dapat membuka kunci perangkat dapat membuka data toko tanpa
  kata sandi admin; kata sandi admin tetap berlaku sebagai cadangan. Kunci
  harian tidak ikut `.enc`, tidak disinkronkan, dan dihapus saat kredensial
  berubah atau data dipulihkan.
- Kode alasan vault (`DeviceVaultUnavailableCode`) dan state tawaran
  (`fast_unlock_offer_state.json`) adalah metadata non-rahasia. Mengubah state
  tawaran hanya memengaruhi apakah penawaran ditampilkan, bukan akses data.
- Entri vault warisan sebelum penanda `posarus.device_vault.present.v1` tidak
  disentuh `clear()` karena namespace biometrik tidak dibuka tanpa penanda.
  Entri itu tetap tidak terpakai: `read()` diikat ke fingerprint
  `auth_meta.json` aktif dan opt-in berada di namespace metadata terpisah.
- Perbandingan performa uji fisik Infinix X6528B: baseline `12.669 ms` (PIN) /
  `12.839 ms` (kata sandi), Opsi B `3.512 ms` tetapi UI freeze, Opsi C
  `21–47 ms` (median `29 ms`) tanpa PBKDF2. Build Windows release memerlukan
  komponen C++ ATL di VS Build Tools 2022 (`atlstr.h`).
- Recovery key yang hilang tidak dapat dipulihkan. Dukungan pengguna tidak
  memiliki backdoor.
- Angka performa (login, backup, cold start) belum final sampai diukur pada
  build rilis dan perangkat target.
