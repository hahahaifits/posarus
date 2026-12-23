# ADR 0005: RBAC 4 peran dan 4 beranda

- **Status:** Diterima (Slice 1, 22 Desember 2026)
- **Tanggal:** 22 Desember 2026
- **Rujukan:** `docs/architecture.md` §5.1; `docs/rules.md` §9.1;
  `docs/schema_v2.sql` bagian v004; `docs/acceptance_tests.md` AT-06;
  `docs/PROGRESS.md` "Keputusan pemilik pasca-spike Buka Cepat".
- **Menggantikan penomoran usulan:** semula diusulkan `0004`, tetapi nomor
  `0004` sudah dipakai `0004-idempotency-and-purchase-ledger.md`.

## Konteks

Hingga v0.10, `staff_users.role` hanya mengenal dua nilai (`admin`, `cashier`)
dan seluruh sesi terbuka bertindak sebagai admin. Pada ponsel kasir bersama,
itu berarti siapa pun yang memegang perangkat dapat mengubah produk, melihat
laba, memulihkan cadangan, atau mengganti kata sandi toko. Pemilik meminta
pemisahan tanggung jawab yang jelas ke **4 peran** dan **4 beranda**, dengan
penegakan izin di lapisan layanan, bukan hanya menyembunyikan tombol di UI.

## Keputusan

### 1. Token peran dan label

`staff_users.role` menyimpan token stabil; label hanya untuk UI:

| Token | Label | Beranda utama |
|---|---|---|
| `owner` | Pemilik | Pemilik |
| `admin` | Admin | Admin |
| `warehouse` | Gudang | Gudang |
| `cashier` | Kasir | Kasir |

Migrasi v004 memetakan data lama `admin -> owner` (pemegang kata sandi toko
adalah Pemilik) dan mempertahankan `cashier`. Nama staf `'Admin'` diganti
menjadi `'Pemilik'` hanya bila belum ada staf bernama `'Pemilik'`, supaya
`UNIQUE(name)` tidak bentrok. Toko baru langsung membuat satu staf
`'Pemilik'`/`owner`.

### 2. Matriks kapabilitas

Kapabilitas adalah enum `Capability`; setiap peran memetakan himpunan
kapabilitas yang diizinkan secara **deny by default**. Ringkasnya:

- **Pemilik:** semua kapabilitas, termasuk pulihkan cadangan, retensi/hapus
  cadangan, ganti kata sandi toko, kelola staf/peran, reset/unlock PIN staf
  lain, dan hapus produk permanen.
- **Admin:** jual, ajukan/setujui void, kelola produk/harga/satuan (tanpa hapus
  permanen), stok/restok/koreksi/transfer, laporan omzet/laba/terlaris/void/
  nilai persediaan, buat/ekspor/jadwalkan cadangan otomatis, profil toko dan
  identitas struk, diagnostik, ganti PIN sendiri, Buka Cepat, serta Menu
  Audit/Tutup Buku (`auditBatchClosing`). Ditolak: pulihkan, retensi/hapus
  cadangan, ganti kata sandi toko, hapus produk permanen, kelola staf/peran,
  reset PIN staf lain.
- **Gudang:** kelola produk/harga/satuan (tanpa hapus permanen), lihat stok
  dan nilai persediaan, restok, koreksi stok, transfer antar gudang, kunci
  sesi. Ditolak: checkout POS, void, laporan omzet/laba, cadangan, pengaturan,
  staf, Buka Cepat.
- **Kasir:** checkout POS, lihat katalog lewat POS, ajukan void, kunci sesi.
  Ditolak: menyetujui void, kelola produk/stok, laporan, cadangan, pengaturan,
  staf, Buka Cepat.

### 3. Penegakan di lapisan layanan

`requireCapability(session, capability)` melempar
`DomainAuthorizationException` bila `AppSession.activeStaffRole` null atau
peran tidak memuat kapabilitas itu. Guard dipanggil di `PosService`,
`ProductService`, `StockService`, `ReportsService`, `StoreSettingsService`,
`StoreBackupService`, `StaffDirectoryService`, dan `AuditService`, sebelum
validasi/penulisan apa pun. UI boleh menyembunyikan menu, tetapi layanan tetap
menolak bila dipanggil langsung.

Sesi dibuka oleh **kata sandi/recovery/Buka Cepat** (pemegang DEK = Pemilik
atau Admin), lalu identitas operator dipilih terpisah:

- tepat **satu** staf aktif -> otomatis menjadi staf aktif;
- **dua atau lebih** -> `activeStaffId`/`activeStaffRole` null sampai pengguna
  memilih staf (deny by default);
- `adminStaffId` tetap disimpan sebagai identitas pemegang sesi, dan
  `_readAdminStaffId` memprioritaskan `owner` sebelum `admin` secara
  deterministik.

### 4. DEK vs identitas operator

DEK membuka database dan tetap hanya di RAM (`AppSession`). PIN staf **bukan**
lapisan enkripsi dan tidak pernah membuka DEK; PIN adalah otorisasi UI +
jejak audit. Karena itu:

- staf non-owner tidak bisa memperoleh hak Pemilik hanya dengan PIN;
- void yang diajukan Kasir diperiksa dengan PIN **owner/admin pemegang sesi**
  (`adminStaffId`) dan `approved_by` diisi staf tersebut, bukan Kasir;
- mengganti kata sandi toko tetap khusus Pemilik; Admin hanya mengganti PIN
  miliknya sendiri.

### 5. Buka Cepat dan pemisahan aksi sesi

Buka Cepat biometrik hanya untuk peran yang memegang `quickUnlock`
(Pemilik/Admin), karena kunci harian mengikat DEK seluruh toko. Penawaran
otomatis dan toggle Pengaturan memeriksa kapabilitas ini.

Slice 2 akan memisahkan dua aksi yang saat ini masih tercampur di beranda:

- **Ganti Staf** — tetap di dalam sesi terbuka; memilih/mengganti
  `activeStaffId` tanpa menutup DEK, sehingga shift kasir bisa berganti cepat.
- **Kunci Toko** — menutup database dan menolkan DEK; untuk meninggalkan
  perangkat.

Pemisahan ini juga menjadi tempat menutup bug Buka Cepat 1st-run/2nd-run yang
masih backlog. Saat Slice 2 dikerjakan, wajib dicek ulang:
`kDeviceVaultClearAndroidOptions` (opsi `clear()` non-enforcing) tidak boleh
dipakai untuk mengunci sesi, dan `requireBiometricsPerOperation` harus tetap
berlaku pada operasi `store`/`read`/`hasEntry` setelah "Ganti Staf".

## Konsekuensi

- Kode lama yang memakai `session.adminStaffId` sebagai aktor ditinjau ulang;
  aktor penulisan memakai `effectiveStaffId` (`activeStaffId ?? adminStaffId`),
  sedangkan aksi yang butuh persetujuan memakai identitas pemegang sesi.
- Sesi tanpa staf aktif aman: semua operasi terjaga ditolak sampai staf
  dipilih. Tes lama dengan satu staf tetap berjalan karena auto-aktivasi.
- `StaffDirectoryService` menjaga invarian minimal satu Pemilik aktif dan
  mencegah staf menonaktifkan dirinya sendiri saat sedang bertugas.
- Penghapusan produk permanen kini khusus Pemilik; Admin harus menonaktifkan
  produk.
- Batas jujur tetap: pemegang file DB + DEK dapat mengubah peran/PIN/data di
  luar aplikasi. RBAC menegakkan alur aplikasi, bukan anti-tamper kriptografis.
