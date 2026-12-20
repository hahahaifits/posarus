# ADR 0001: Local-first dengan SQLCipher lewat build hooks

- **Status:** Diterima (aktif sejak pra-0.8)
- **Tanggal:** 20 Desember 2026
- **Rujukan:** `docs/architecture.md` §1, §7, §11; `docs/rules.md` §15, §17;
  `docs/PROGRESS.md` bagian "Keputusan terkunci" dan hasil spike Bagian 1.

## Konteks

posarus dipakai di warung yang sering tidak punya internet stabil. Seluruh
fungsi inti (kasir, stok, laporan, backup) harus berjalan tanpa server. Data
yang disimpan mencakup transaksi, modal, nomor HP pelanggan, hash PIN, dan
profil toko, sehingga berkas database tidak boleh terbaca sebagai plaintext
saat perangkat hilang atau disalin.

Aplikasi dibangun dengan Flutter untuk Android dan Windows oleh pengembang
tunggal yang dibantu AI. Setiap lapisan kode native kustom (MethodChannel,
C++, Kotlin, CMake, NDK) menambah risiko build dan perawatan yang tidak
sebanding dengan manfaatnya pada tahap ini.

Spike Bagian 1 sudah membuktikan bahwa SQLCipher berjalan di kedua platform
tanpa kode native kustom: SQLCipher `4.21.0 community` di atas SQLite
`3.54.1`, melalui build hooks `package:sqlite3` 3.x. Spike juga membuktikan
kunci salah menghasilkan `SQLITE_NOTADB`, WAL aktif pada DB terenkripsi, dan
`VACUUM INTO ?` menghasilkan snapshot terenkripsi yang konsisten.

## Keputusan

1. **Local-first, 100% offline.** Tidak ada server, akun cloud, atau sinkronisasi
   pada rilis 0.8. Semua data berada di perangkat toko.
2. **Enkripsi database memakai SQLCipher 4** lewat `package:sqlite3` `^3.9.3`
   dengan build hooks:

   ```yaml
   hooks:
     user_defines:
       sqlite3:
         source: sqlcipher
   ```

3. **Tanpa kode native kustom.** Tidak ada MethodChannel, C++, Kotlin, CMake,
   atau NDK yang ditulis proyek ini.
4. **Tanpa fallback diam-diam ke SQLite biasa.** Setiap buka DB wajib memeriksa
   `PRAGMA cipher_version`. Hasil kosong atau gagal dibaca berarti aplikasi
   berhenti dengan error, bukan melanjutkan tanpa enkripsi.
5. **Kunci diberikan sebagai raw hex 32 byte** lewat
   `PRAGMA key = "x'<64 hex dek>'"`. Urutan per koneksi wajib:
   `key` -> `foreign_keys = ON` -> `journal_mode = WAL`.
6. **Paket yang dilarang:** `sqlcipher_flutter_libs` (EOL), `sqlite3_flutter_libs`,
   `sqflite`, dan `sqlcipher_library_windows`.
7. **Perubahan `pubspec.yaml` terkait `sqlite3`** wajib membaca versi paket dan
   `doc/hook.md` lebih dulu, lalu menunggu konfirmasi pemilik.

## Konsekuensi

- Build Android dan Windows menarik binary SQLCipher dari build hooks; tidak ada
  langkah kompilasi native tambahan yang harus dirawat sendiri.
- `PRAGMA cipher_version` menjadi gerbang mutu wajib di setiap jalur buka DB dan
  dites di `test/db/`.
- Backup tidak boleh menyalin berkas `.db` mentah saat WAL aktif; snapshot wajib
  memakai `VACUUM INTO ?` (lihat ADR 0003).
- Naik versi `package:sqlite3` adalah perubahan berisiko tinggi dan harus
  diuji ulang di Android + Windows, termasuk cek `cipher_version`.

## Alternatif yang ditolak

- **SQLite biasa + enkripsi lapisan aplikasi.** Ditolak: journal/WAL, file
  sementara, dan halaman bebas tetap berisiko bocor plaintext; audit dan
  pemulihan menjadi jauh lebih rumit.
- **`sqlcipher_flutter_libs`.** Ditolak: paket EOL tanpa kode yang bisa
  dirawat.
- **Binary SQLCipher native buatan sendiri.** Ditolak: menambah CMake/NDK dan
  beban build lintas platform tanpa manfaat bagi pengguna warung.
- **Cloud-only atau akun online.** Ditolak: melanggar prinsip local-first dan
  tidak dapat diandalkan di koneksi warung.
