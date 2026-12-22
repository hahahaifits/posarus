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
  *(Diamandemen 22 Des 2026: lihat "Amandemen" di bawah — diadopsi terbatas
  Android sebagai vault terpisah, bukan slot `auth_meta.json`.)*
- **Backup = salin berkas `.db`.** Ditolak: WAL dapat kehilangan transaksi
  terbaru dan salinan tidak punya manifest/integritas.
- **Paket backup tanpa manifest/integrity check.** Ditolak: restore rusak harus
  gagal sebelum swap, bukan setelah data lama tertimpa.

## Amandemen 22 Desember 2026 — Buka Cepat (Opsi C)

Keputusan di atas tetap berlaku untuk `auth_meta.json` dan format paket
`PSRBAK01`. Amandemen ini **menambah** jalur buka harian opsional di Android dan
tidak mengubah satu byte pun format yang sudah ada.

### Konteks

Uji fisik Infinix X6528B (release `0.9.0-alpha`) menunjukkan login kata sandi
`12.839 ms` dan login PIN `12.669 ms`; keduanya terasa lambat untuk pembukaan
harian. Dua opsi diuji:

- **Opsi B — `cryptography_flutter`:** paritas 5/5 vektor non-kosong `OK` dan
  derivasi native `3.512 ms`, tetapi memblokir UI (`UI tick 1`). Ditolak.
- **Opsi C — vault harian `os_keystore` terpisah:** `29 ms`, `47 ms`, `21 ms`
  tanpa PBKDF2 (`vault_unlock_timing`, median `29 ms`). Diterima sebagai opt-in
  eksplisit, terbatas Android.

### Keputusan

1. **Vault terpisah, bukan slot ketiga.** `auth_meta.json` tetap
   `schema_version: 1` dengan slot `admin` + `recovery`; header/paket `.enc`
   tidak berubah. Entri DEK hidup di secure storage perangkat.
2. **Abstraksi murni Dart.** `DeviceKeyVault` di
   `lib/core/crypto/device_key_vault.dart`; adapter
   `FlutterSecureStorageDeviceKeyVault` di `lib/domain/services/` memakai
   `flutter_secure_storage ^11.2.0` (resolusi 11.2.0), sehingga `core/crypto/`
   tidak mengimpor plugin platform.
3. **Namespace terpisah.** Entri DEK berbiometrik di
   `posarus_device_vault_v1` (kunci `posarus.device_vault.entry.v1`); status
   non-rahasia di `posarus_device_vault_meta_v1` (kunci
   `posarus.device_vault.enabled.v1`, `posarus.device_vault.present.v1`).
   Namespace biometrik tidak dibuka saat opt-in mati.
4. **Pengikat SHA-256.** Setiap entri menyimpan SHA-256 byte mentah
   `auth_meta.json`. Ganti kata sandi admin, setup toko baru, reset dengan
   recovery key, atau restore `.enc` mengubah pengikat sehingga entri lama
   otomatis tidak cocok dan dihapus.
5. **Opt-in eksplisit + konfirmasi kata sandi.** Menyalakan/mematikan hanya
   lewat satu toggle di Pengaturan yang wajib dikonfirmasi kata sandi admin
   (diverifikasi di domain lewat `unwrapDek`). Menyalakan menyimpan DEK pada
   operasi yang sama; mematikan menjalankan `setOptedIn(false)` lalu `clear()`.
6. **Tidak ada fallback diam-diam.** Entri rusak, pengikat tidak cocok, atau
   kegagalan plugin selalu berakhir dengan entri dihapus dan pesan yang meminta
   kata sandi admin; tidak pernah membuka SQLite biasa.
7. **Non-Android tidak aktif.** Adapter melaporkan
   `DeviceVaultUnavailableCode.platform`; Windows/host tetap memakai PBKDF2
   600.000.
8. **Prasyarat build Windows.** `flutter_secure_storage_windows 4.2.2`
   membutuhkan komponen **C++ ATL** (`atlmfc`) di VS Build Tools 2022; tanpa
   `atlbase.h`/`atlstr.h`/`atls.lib` build Windows gagal `C1083`. Tidak ada
   kode native kustom milik proyek.

### Konsekuensi amandemen

- Pagar keamanan harian berpindah ke kunci layar/biometrik OS: siapa pun yang
  bisa membuka kunci perangkat dapat membuka data toko tanpa kata sandi admin.
  Kata sandi admin tetap berlaku sebagai cadangan.
- Kunci harian tidak ikut `.enc`, tidak disinkronkan, dan hilang saat kredensial
  berubah atau data dipulihkan; pengguna harus menyiapkannya lagi lewat login
  kata sandi.
- `docs/architecture.md` §6.5/§10/§11, `docs/rules.md` §17.1–§17.3, dan
  `docs/threat_model.md` menjadi rujukan operasional amandemen ini.
