# ADR 0003: Autentikasi, DEK, dan format backup

- **Status:** Diterima (aktif sejak pra-0.8)
- **Tanggal:** 20 Desember 2026
- **Rujukan:** `docs/architecture.md` §6, §8; `docs/rules.md` §16, §17;
  `docs/PROGRESS.md` bagian "Keputusan terkunci" dan Temuan Bagian 6.

## Konteks

Database SQLCipher membutuhkan kunci 32 byte (DEK). Pengguna hanya mengingat
kata sandi admin, dan aplikasi harus tetap dapat membuka database setelah
kata sandi diganti tanpa mengenkripsi ulang seluruh file. Di sisi lain,
cadangan harus dapat dipindahkan ke perangkat lain, tetap terenkripsi, dan
tidak dapat dipulihkan dengan paket yang rusak atau berasal dari masa depan.

`auth_meta.json` sengaja berada **di luar** database: ia harus dapat dibaca
sebelum database dibuka, dan tidak boleh ikut berubah bila data toko berubah.

## Keputusan

### Autentikasi dan DEK

1. **PBKDF2-HMAC-SHA256 600.000 iterasi** mengubah kata sandi/recovery key
   menjadi bahan kunci, dengan salt acak per instalasi.
2. **HKDF-SHA256** menurunkan kunci terpisah berlabel (`KEK` dan `Auth Key`).
3. **AES-256-GCM** membungkus DEK; nonce 12 byte acak baru untuk setiap
   enkripsi, tag 16 byte. Tidak ada `password_hash` Bcrypt terpisah:
   verifikasi kata sandi = berhasil membuka slot `admin`.
4. **Dua slot** di `auth_meta.json`: `admin` (kata sandi) dan `recovery`
   (recovery key 25 karakter ber-checksum). Keduanya membungkus **DEK yang
   sama**. Mengganti kata sandi hanya membungkus ulang DEK; database tidak
   dienkripsi ulang.
5. **DEK hanya hidup di RAM** melalui `AppSession`. DEK tidak pernah
   dikembalikan ke UI; akses domain memakai `withDekHex()` yang ditandai
   `@internal`. `AppSession.lock()` menutup DB dan mengisi buffer DEK dengan
   nol.
6. **`PRAGMA rekey`** dipakai saat kunci diganti/dipulihkan agar salinan backup
   lama tidak dapat dibuka dengan kunci baru. Rekey diakhiri
   `PRAGMA integrity_check`.
7. **Batas jujur:** `String` kata sandi/PIN/recovery key tidak dapat di-zeroize
   karena immutable. Buffer `Uint8List` yang dapat dijangkau dibersihkan di
   `finally`, tetapi salinan GC dan buffer internal paket kripto di luar
   kendali.

### Format backup `PSRBAK01`

1. **Snapshot konsisten** dibuat dengan `VACUUM INTO ?`, bukan salin berkas
   `.db` mentah saat WAL aktif.
2. **Kontainer biner:**
   - header plaintext: magic `PSRBAK01` + versi kontainer 1 byte + panjang
     header `uint32` big-endian + header JSON
     (`format`, `format_version`, `key_derivation`, `key_info`, `auth_meta`);
   - body: `nonce(12) ‖ ciphertext ‖ tag(16)` AES-256-GCM.
3. **Kunci paket** = `HKDF-SHA256(IKM = DEK, info =
   posarus/backup/package/v1)`. AAD mengikat label kunci + seluruh byte header.
   Payload terenkripsi = `uint32 manifestLen ‖ manifest JSON ‖ snapshot`.
4. **Header sengaja plaintext** agar slot `admin`/`recovery` dapat dibuka
   sebelum dekripsi. Isinya hanya pembungkus DEK (salt/iterasi/nonce/
   ciphertext), bukan kata sandi, DEK, atau data pelanggan. Header yang diubah
   akan ditolak AEAD/manifest tanpa menyentuh DB aktif.
5. **Manifest** memuat versi skema (`user_version`), versi aplikasi, SHA-256
   snapshot, jumlah baris transaksi, dan `cipher_version`. Panjang header dan
   manifest dibatasi 1 MiB sebelum alokasi memori.
6. **Restore** selalu: dekripsi ke file temp -> `PRAGMA integrity_check` ->
   cocokkan manifest -> backup otomatis DB lama -> swap -> verifikasi ulang
   (`integrity_check`, audit cache, `foreign_key_check`). Kegagalan di langkah
   mana pun mengembalikan DB lama; berkas rollback dipertahankan bila
   pemulihan tidak lengkap.
7. **Cadangan pengaman pra-restore** (`pre_restore_*.enc`) dibuat lewat jalur
   backup yang sama sebelum restore, dan tidak mengubah status "cadangan
   terakhir". Bila gagal, sesi tetap terbuka sampai pengguna menyetujui risiko.
8. **Paket dengan skema lebih baru ditolak** dengan penanda terstruktur
   `RestoreVersionNewerException`, bukan pencocokan teks pesan.
9. **Batas baca pratinjau 128 MiB** (`kMaxBackupFileBytes`) diperiksa lewat
   `File.length()` sebelum `readAsBytes()`.

## Konsekuensi

- Pengguna yang kehilangan kata sandi **dan** recovery key tidak dapat membuka
  data; tidak ada backdoor.
- Backup `.enc` hanya dapat dipulihkan oleh pemegang kata sandi/recovery key
  yang membungkus DEK paket. Memindahkan paket ke perangkat lain aman dari
  pembacaan biasa, tetapi tetap memerlukan kredensial.
- Perubahan format paket memerlukan versi format baru dan jalur migrasi baca;
  format lama tidak boleh diam-diam berubah.
- Header plaintext mengurangi Zero-Knowledge terhadap metadata pembungkus,
  tetapi tidak membocorkan data toko.

## Alternatif yang ditolak

- **Menyimpan `auth_meta` di dalam DB.** Ditolak: tidak dapat dibaca sebelum DB
  dibuka.
- **Menyimpan DEK di disk/keystore pada rilis ini.** `os_keystore` ditunda ke
  pra-1.0 karena menambah dependensi native dan risiko platform.
- **Backup = salin berkas `.db`.** Ditolak: WAL dapat kehilangan transaksi
  terbaru dan salinan tidak punya manifest/integritas.
- **Paket backup tanpa manifest/integrity check.** Ditolak: restore rusak harus
  gagal sebelum swap, bukan setelah data lama tertimpa.
