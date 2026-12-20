# Threat model posarus (ringkas, pra-1.0)

- **Status:** Hidup; diperbarui 20 Desember 2026.
- **Lingkup:** aplikasi kasir standalone Android + Windows, 100% offline.
  Backend, cloud sync, mode LAN, dan printer thermal belum ada pada rilis 0.8.
- **Rujukan:** `docs/architecture.md` §6, §11; `docs/rules.md` §17;
  `docs/adr/0001`-`0004`.

## 1. Aset utama

| Aset | Mengapa penting |
|---|---|
| Database toko (`posarus.db`) | Transaksi, item, stok, modal/HPP, nomor HP pelanggan, `audit_log` |
| Backup `.enc` (`PSRBAK01`) | Salinan penuh data; sering disalin ke luar perangkat |
| `auth_meta.json` | Pembungkus DEK slot `admin`/`recovery` (salt, nonce, ciphertext) |
| Kata sandi admin + recovery key | Satu-satunya jalan membuka DEK; recovery key hilang = data hilang |
| DEK 32 byte | Kunci SQLCipher; hanya boleh hidup di RAM selama sesi |
| PIN staf + `failed_attempts` | Otorisasi void/koreksi dan jejak audit, bukan enkripsi |
| Log/ekspor diagnostik | Performa KDF, kode error; tidak boleh memuat rahasia/data pelanggan |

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
  pernah menerima DEK.
- **Backup terenkripsi + terverifikasi.** Snapshot `VACUUM INTO`, paket
  `PSRBAK01`, kunci paket dari HKDF(DEK), AAD mengikat header, manifest berisi
  hash/jumlah transaksi/`cipher_version`. Restore memakai file temp,
  `integrity_check`, cocokkan manifest, backup DB lama otomatis, swap, lalu
  audit cache + `foreign_key_check`.
- **Cadangan pengaman pra-restore.** `pre_restore_*.enc` dibuat sebelum swap;
  bila gagal, pengguna harus menyetujui risiko secara eksplisit.
- **Batas masukan.** Berkas pratinjau > 128 MiB ditolak sebelum dibaca penuh;
  panjang header/manifest dibatasi 1 MiB; pesan error ke UI/log disanitasi.
- **PIN + backoff.** PIN staf memakai salt per user, verifikasi constant-time,
  dan `failed_attempts`/`locked_until` atomik. Void penjualan wajib PIN admin.
  PIN adalah otorisasi UI + audit, bukan lapisan enkripsi.
- **Buku besar append-only.** Trigger menolak `UPDATE`/`DELETE` pada mutasi,
  transaksi, item, transfer completed, dan `audit_log`; koreksi lewat mutasi
  cermin. Audit cache dijalankan sebelum backup dan setelah restore.
- **Diagnostik tersanitasi.** Hanya field allowlist (kode event, versi skema,
  OS, durasi, kode error). Tidak ada nama toko/pelanggan, path, kata sandi,
  PIN, recovery key, DEK, atau pesan exception mentah.
- **Tanpa jaringan.** Aplikasi 0.8 tidak membuka koneksi keluar; tidak ada akun,
  telemetri, atau sinkronisasi.

## 4. Risiko yang sengaja ditunda ke pra-1.0

| Risiko | Alasan ditunda | Rencana |
|---|---|---|
| **`os_keystore` untuk buka harian** | Login PBKDF2 600k masih ~4-6 dtk di perangkat uji (Android ~6 dtk > target 3 dtk); menambah dependensi native dan risiko platform | Slot `os_keystore` untuk buka harian, tetap fallback kata sandi; ukur di Infinix X6528B dan perangkat kelas bawah |
| **Kalibrasi KDF PIN** | PIN masih memakai 600.000 iterasi dan jumlah iterasi belum disimpan di `PinRecord`; jauh di atas target < 0,5 dtk | Simpan parameter iterasi di `PinRecord`, turunkan ke level sedang, uji backoff di perangkat nyata |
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
- Recovery key yang hilang tidak dapat dipulihkan. Dukungan pengguna tidak
  memiliki backdoor.
- Angka performa (login, backup, cold start) belum final sampai diukur pada
  build rilis dan perangkat target.
