# Tes penerimaan posarus (`kasir_app`)

Status: **Bagian 2 selesai** (audit Kimi K3.1 Pro diterapkan). Tes ini menjadi
target Bagian 8 dan harus lolos di **Android dan Windows**. Selama Bagian 2–7,
bagian yang bisa diuji di level domain/DB dijalankan lebih dulu lewat
`dart test`.

## Prinsip umum

- Setiap tes memakai DB baru (file SQLCipher) dan fixture yang sama:
  - satu gudang default,
  - satu admin + dua kasir,
  - satu produk dengan satu unit dasar (`conversion_factor = 1`),
  - stok awal diketahui.
- Semua query pembanding memakai agregat buku besar, bukan cache:
  `SUM(stock_movements.qty_delta)` dan `SUM(stock_movements.value_delta)`.
- Hasil wajib menyertakan: jumlah baris dokumen, jumlah mutasi, nilai cache,
  isi `audit_log`, `PRAGMA integrity_check`, dan `PRAGMA foreign_key_check`.
- Tes yang gagal tidak boleh meninggalkan file sementara. Pembersihan wajib
  dilakukan di `finally`.

## Ringkasan kriteria

| ID | Kriteria | Level minimum |
|---|---|---|
| AT-01 | Bayar dua kali tidak menggandakan transaksi/mutasi | service + DB |
| AT-02 | Proses berhenti mendadak di tengah transaksi: atomisitas + pemulihan WAL | proses + DB |
| AT-03 | Dua kasir/pergantian user + otorisasi void | service + DB + UI |
| AT-04 | Restore dari `.enc`, termasuk input rusak | backup/restore + DB |
| AT-05 | Role & PIN staf, backoff, batas jujur | crypto + service + UI |
| AT-06 | RBAC 4 peran: kapabilitas di lapisan layanan + deny by default | service + DB + UI |
| AT-07 | Pairing perangkat + izin peran + pencabutan (ADR `0006`) | crypto + domain/sync + DB |
| AT-08 | Dedup impor ganda + urutan replay = nilai (vektor terkunci) | domain/sync + DB |
| AT-09 | Batch Closing atomik + rollback saat audit gagal | domain/sync + DB |

> AT-07/AT-08/AT-09 adalah target **Track Pemisahan 2 Aplikasi** (ADR `0006`),
> bukan Bagian 8 lama. Fase A (dokumen), Fase B (skema v005 + kripto), dan Fase
> C (mesin replay + audit ulang) selesai; AT-08/AT-09 sudah terbukti di
> `test/domain/sync/`, sedangkan AT-07 menunggu entry point Fase D-E.

---

## AT-01 — Bayar dua kali (idempotency)

**Tujuan.** Satu niat checkout hanya menghasilkan satu transaksi, satu set item,
dan satu set mutasi, walaupun tombol bayar ditekan dua kali atau request
di-retry.

**Prakondisi.**

- DB kosong terenkripsi, `foreign_keys = ON`, `journal_mode = WAL`.
- Produk P dengan stok awal 10, `stock_value` 100.000, `cost_known = 1`.
- Satu kasir aktif.
- `transaction_id` (UUIDv7) dan `invoice_number` dibuat **sekali** saat
  checkout dimulai; retry memakai nilai yang sama.
- `transactions.id` berfungsi sebagai idempotency key alami.

**Langkah.**

1. Panggil `post_sale` dengan `transaction_id = T`, 2 baris item, bayar tunai.
2. Panggil `post_sale` lagi dengan payload identik (`T` yang sama).
3. Panggil `post_sale` dengan `transaction_id = T` tetapi payload **berbeda**
   (mis. nominal/gudang/item lain) — wajib `idempotency_conflict` dan **tanpa**
   perubahan baris/cache.
4. Ulangi langkah 1–2 secara bersamaan dari dua isolate/proses (jika platform
   mendukung) untuk menguji race.
5. Hitung:

   ```sql
   SELECT COUNT(*) FROM transactions;
   SELECT COUNT(*) FROM transaction_items;
   SELECT COUNT(*) FROM stock_movements
    WHERE ref_type = 'transaction' AND ref_id = :T;
   SELECT stock_qty, stock_value FROM products WHERE id = :P;
   SELECT SUM(qty_delta), SUM(value_delta) FROM stock_movements
    WHERE product_id = :P;
   SELECT COUNT(*) FROM audit_log WHERE entity_id = :T;
   ```

**Hasil wajib.**

- Panggilan kedua **tidak menambah** baris apa pun. Boleh mengembalikan hasil
  transaksi yang sudah ada, atau melempar error terdefinisi
  (`already_posted`/constraint); keduanya harus terukur.
- Panggilan dengan `id` sama tetapi payload berbeda **wajib** menghasilkan
  `idempotency_conflict`, dengan `COUNT(transactions)`, item, mutasi, cache, dan
  `audit_log` tetap identik dengan sebelum percobaan.
- `COUNT(transactions) = 1`, `COUNT(transaction_items) = 2`,
  `COUNT(stock_movements ref_id = T) = 2` (satu per baris item).
- `stock_qty` dan `stock_value` berubah **tepat satu kali** dan sama dengan
  `SUM(qty_delta)`/`SUM(value_delta)`.
- `COUNT(audit_log entity_id = T) = 1` untuk event penjualan.
- Tidak ada mutasi yatim: setiap mutasi dengan `ref_id = T` punya induk
  transaksi `T`.
- Pada uji race, tepat satu pemanggilan sukses; yang kalah mendapat error dan
  tidak meninggalkan baris parsial.

---

## AT-02 — Proses berhenti mendadak di tengah transaksi

**Tujuan.** DB transaction atomik: peristiwa bisnis tersimpan seluruhnya atau
tidak sama sekali. WAL memulihkan DB setelah proses berhenti mendadak.

> Catatan jujur: `Process.kill` menghentikan proses pada level OS, **bukan**
> simulasi listrik mati fisik. Ini tidak menguji daya tahan media/disk; yang
> diuji adalah atomisitas DB transaction + pemulihan WAL.

**Prakondisi.**

- DB WAL dengan produk P stok 10, `stock_value` 100.000.
- Runner tes dapat menjalankan proses anak `dart`/aplikasi dan mematikannya
  (`Process.kill`) pada titik injeksi.
- Titik injeksi hanya aktif di build tes (bukan fitur produksi):
  - `after_document_inserted`,
  - `after_items_inserted`,
  - `after_movements_inserted`,
  - `after_cache_updated` (sebelum `COMMIT`),
  - `after_commit`.

**Langkah.**

1. Untuk tiap titik injeksi sebelum `COMMIT`: jalankan satu `post_sale` di
   proses anak, matikan proses saat titik tercapai, lalu buka ulang DB.
2. Ulangi untuk titik `after_commit`.
3. Setelah setiap pembukaan ulang, jalankan:

   ```sql
   PRAGMA integrity_check;
   PRAGMA foreign_key_check;
   SELECT COUNT(*) FROM transactions WHERE id = :T;
   SELECT COUNT(*) FROM transaction_items WHERE transaction_id = :T;
   SELECT COUNT(*) FROM stock_movements WHERE ref_id = :T;
   SELECT stock_qty, stock_value FROM products WHERE id = :P;
   SELECT SUM(qty_delta), SUM(value_delta) FROM stock_movements WHERE product_id = :P;
   SELECT COUNT(*) FROM audit_log WHERE entity_id = :T;
   ```

4. Ulangi 3 kali per titik untuk memastikan hasil deterministik.
5. Setelah DB pulih, buat snapshot `VACUUM INTO ?` dan buka snapshot; jalankan
   `PRAGMA integrity_check` pada snapshot.

**Hasil wajib.**

- Crash sebelum `COMMIT`: `transactions`, `transaction_items`, dan
  `stock_movements` untuk `T` semuanya **0 baris**. `COUNT(audit_log entity_id =
  T) = 0` (audit belum ter-commit). Cache `stock_qty`/`stock_value` kembali ke
  nilai awal. Tidak ada dokumen setengah jadi.
- Crash setelah `COMMIT`: semua baris ada, `COUNT(audit_log entity_id = T) = 1`,
  dan cache cocok dengan agregat.
- Untuk semua kasus: `integrity_check = ok`, `foreign_key_check` kosong,
  `stock_value >= 0`, dan tidak ada baris `stock_movements` yatim.
- File `-wal` boleh tersisa; setelah DB dibuka ulang, data konsisten. Backup
  snapshot dari kondisi pulih juga `integrity_check = ok`.
- Tidak ada panic yang membuat aplikasi diam-diam memakai DB rusak.

---

## AT-03 — Dua kasir / pergantian user + otorisasi void

**Tujuan.** Perpindahan kasir tidak mencampur sesi; void hanya terjadi dengan
PIN admin, tercatat di audit log, dan stok/nilai kembali konsisten.

**Prakondisi.**

- Admin A, kasir K1, kasir K2 dengan PIN masing-masing.
- Produk P stok 10, `stock_value` 100.000.
- Transaksi T1 (`completed`) dibuat oleh K1: 2 unit, `value_applied` diketahui.
- `stock_qty`/`stock_value` sudah mencerminkan T1.

**Langkah.**

1. Login K1, buat T1, logout.
2. Login K2, coba void T1 **tanpa** PIN admin.
3. Masih sebagai K2, coba void T1 dengan PIN kasir K2 (bukan admin).
4. Sebagai K2, ajukan void dan masukkan PIN admin A yang valid.
5. Coba void T1 **kedua kali** (sudah `voided`); harus ditolak dan tidak
   menambah mutasi cermin kedua.
6. Coba `UPDATE` nominal/gudang/item T1 (langsung SQL maupun lewat service);
   harus ditolak trigger tanpa mutasi tambahan.
7. Query status T1, mutasi cermin, cache, dan audit log.
8. Login K1 lagi dan pastikan transaksi K1 terlihat, sesi K2 tidak bocor.

**Hasil wajib.**

- Langkah 2 dan 3: void **ditolak**; T1 tetap `completed`; tidak ada mutasi
  `void_sale`; cache tidak berubah. Jika kebijakan mencatat percobaan gagal,
  `audit_log` mencatat event ditolak tanpa mengubah dokumen.
- Langkah 4: T1 menjadi `voided`, `approved_by = A`, `voided_at` terisi,
  `void_reason` terisi (non-kosong).
- Langkah 5: void kedua **ditolak**; tidak ada mutasi `void_sale` tambahan dan
  `SUM(qty_delta)`/`SUM(value_delta)` tidak berubah.
- Langkah 6: `UPDATE` nominal/gudang/item T1 ditolak trigger; jumlah baris dan
  agregat tidak berubah.
- Mutasi cermin:
  - `qty_delta` dan `value_delta` adalah negasi tepat dari mutasi `sale` asli;
  - `ref_id = T1`, `ref_type = 'transaction'`;
  - `SUM(value_delta)` untuk T1 kembali ke nilai sebelum T1;
  - `stock_qty`/`stock_value` sama dengan agregat buku besar.
- `audit_log` memuat minimal: penjualan T1 oleh K1, percobaan void oleh K2
  (jika dicatat), dan void T1 oleh K2 dengan `approved_by = A`.
- Tidak ada perubahan pada transaksi milik K1 selain T1. Login ulang K1 tidak
  membawa state sesi K2.
- `integrity_check = ok`; `foreign_key_check` kosong.

---

## AT-04 — Restore dari `.enc`

**Tujuan.** Restore hanya mengganti DB aktif setelah seluruh verifikasi lolos.
Input rusak, kunci salah, atau manifest tidak cocok tidak boleh merusak DB
aktif.

**Prakondisi.**

- DB sumber S dengan data yang diketahui (jumlah transaksi, hash, versi skema).
- Paket backup valid: `.enc` + `auth_meta.json` + manifest.
- DB aktif A berisi data berbeda dari S.
- Salinan rusak: `.enc` dengan beberapa byte diubah, manifest dengan hash/
  jumlah transaksi/versi skema diubah, dan `auth_meta.json` dengan slot kunci
  salah.

**Langkah.**

1. Catat **baseline** DB aktif A: tutup koneksi/checkpoint terkendali
   (`PRAGMA wal_checkpoint(TRUNCATE)` lalu tutup) sebelum mengambil sidik jari,
   lalu simpan (a) keadaan logis kanonik: hasil query terurut atas tabel inti
   (transaksi, item, mutasi, cache) dan (b) hash file hasil snapshot
   `VACUUM INTO` yang konsisten. Jangan memakai hash file `.db` mentah saat WAL
   aktif sebagai bukti utama.
2. Restore paket valid ke A.
3. Query data A; bandingkan dengan S; jalankan `PRAGMA integrity_check`,
   `PRAGMA foreign_key_check`, dan audit cache.
4. Ulangi restore dari masing-masing input rusak (kunci salah, `.enc` korup,
   manifest beda, versi skema tidak didukung) ke A yang sudah berisi data valid.
5. Setelah setiap kegagalan, bandingkan **keadaan logis kanonik** DB aktif
   dengan baseline langkah 1, lalu jalankan `PRAGMA integrity_check` dan
   `PRAGMA foreign_key_check`.
6. Periksa folder temp: tidak boleh ada file sementara yang tertinggal.

**Hasil wajib.**

- Restore valid: data A = data S; `integrity_check = ok`; `foreign_key_check`
  kosong; cache = agregat; `cipher_version` tetap non-kosong; backup DB lama
  otomatis dibuat dan bisa dibuka dengan kunci lama.
- Kunci salah/tag GCM gagal: restore **batal**, error jelas, keadaan logis
  kanonik DB aktif **identik** dengan baseline.
- `.enc` korup: batal sebelum swap, keadaan logis kanonik identik.
- Manifest beda (hash/jumlah transaksi/versi skema): batal sebelum swap,
  keadaan logis kanonik identik.
- Tidak ada swap parsial: file DB aktif tidak pernah dalam keadaan setengah
  tertulis. Jika swap gagal, DB lama dikembalikan.
- Setelah restore sukses, audit cache dan `foreign_key_check` bersih.

---

## AT-05 — Role & PIN staf

**Tujuan.** Role dan PIN mengatur otorisasi UI + audit, dengan backoff yang
terukur. Batas keamanan dijelaskan jujur: PIN bukan enkripsi.

**Prakondisi.**

- Admin A dan kasir K dengan PIN berbeda.
- Konfigurasi tes: `max_failed_attempts = 5`, `lock_duration = 60 detik`.
- DB dapat dibuka dengan kunci DB yang valid.

**Langkah.**

1. Coba login K dengan PIN salah 1–4 kali; catat `failed_attempts`.
2. Jalankan **dua** percobaan PIN salah secara paralel (dua koneksi/proses);
   `failed_attempts` wajib bertambah tepat 2, bukan 1 (update atomik, tidak
   saling menimpa).
3. Coba ke-5 kali; periksa `failed_attempts` dan `locked_until`.
4. Saat masih terkunci, coba PIN benar; harus ditolak.
5. Majukan waktu tes melewati `locked_until`; coba PIN benar; harus diterima
   dan `failed_attempts` kembali 0.
6. Login K, coba void transaksi tanpa PIN admin; harus ditolak.
7. Masukkan PIN admin A; void harus berhasil dan `audit_log` mencatat approver.
8. Periksa `staff_users`: `pin_hash` dan `pin_salt` berbeda antar user, tidak
   ada PIN plaintext di kolom mana pun.
9. Buka DB dengan kunci DB (tanpa PIN staf) dan pastikan data terbaca. Ini
   **diharapkan** dan bukan kegagalan: PIN staf bukan lapisan enkripsi.

**Hasil wajib.**

- `failed_attempts` bertambah tepat satu per PIN salah; pada uji paralel dua
  percobaan menaikkan tepat 2 (update atomik terhadap login paralel).
- Pada ambang ke-5, `locked_until` terisi waktu UTC di masa depan; PIN benar
  ditolak selama lock.
- Setelah lock lewat, PIN benar diterima; `failed_attempts = 0`;
  `locked_until = NULL` (atau waktu lampau yang tidak menghalangi).
- Kasir tidak bisa void tanpa PIN admin. Dengan PIN admin, void berhasil dan
  `transactions.approved_by = A`, `audit_log.approved_by = A`.
- Tidak ada PIN plaintext di DB, log, atau `auth_meta.json`.
- Hash + salt per user unik; dua user dengan PIN sama tetap menghasilkan hash
  berbeda.
- Batas jujur terdokumentasi dan diuji: siapa pun dengan file DB + kunci DB/DEK
  dapat membaca data tanpa PIN staf, dan bahkan dapat memodifikasi PIN, role,
  data, maupun trigger. `audit_log` adalah jejak audit aplikasi, **bukan**
  anti-tamper kriptografis. PIN hanya untuk otorisasi dan audit.
- `integrity_check = ok`; `foreign_key_check` kosong.

---

## AT-06 — RBAC 4 peran (Pemilik/Admin/Gudang/Kasir)

**Tujuan.** Setiap peran hanya bisa melakukan aksi yang ada di matriks
kapabilitas, ditegakkan di lapisan layanan (bukan hanya UI), dan sesi tanpa
staf aktif menolak semua operasi terjaga.

**Prakondisi.**

- Toko dengan staf `owner` (pemegang kata sandi), `admin`, `warehouse`,
  `cashier`, semuanya aktif.
- Kata sandi/PIN cepat untuk tes (iterasi KDF rendah), PIN owner/admin terisi.
- Satu produk dengan stok awal dan satu gudang default.

**Langkah.**

1. Sesi baru dibuka dengan kata sandi. Dengan lebih dari satu staf aktif,
   `activeStaffId`/`activeStaffRole` wajib `null`; panggil operasi terjaga
   (produk, stok, laporan, POS) dan pastikan `DomainAuthorizationException`
   tanpa perubahan baris.
2. Pilih staf `cashier`; checkout berhasil dan `transactions.staff_id` =
   kasir. Coba kelola produk/stok, laporan, cadangan, pengaturan, dan kelola
   staf: semuanya ditolak. Daftar staf tetap boleh dibaca.
3. Dari sesi kasir, ajukan void: PIN salah ditolak tanpa perubahan; PIN
   owner/admin pemegang sesi diterima, `transactions.approved_by` dan
   `audit_log.approved_by` = staf pemegang sesi (bukan kasir).
4. Pilih staf `warehouse`; buat produk, restok, koreksi, transfer, dan baca
   nilai persediaan berhasil. Checkout POS, void, laporan omzet, cadangan,
   pengaturan, dan staf ditolak.
5. Pilih staf `admin`; jual, kelola produk (tanpa hapus permanen), stok,
   laporan, buat/ekspor/jadwalkan cadangan, profil toko, dan ganti PIN sendiri
   berhasil. Pulihkan/pratinjau restore, retensi/hapus cadangan, ganti kata
   sandi toko, hapus produk permanen, kelola staf, dan reset PIN staf lain
   ditolak.
6. Pilih staf `owner`; ulangi aksi yang ditolak Admin dan pastikan berhasil
   (restore penuh boleh diuji terpisah memakai AT-04).
7. Coba turunkan peran/nonaktifkan satu-satunya Pemilik aktif; wajib ditolak.
   Coba nonaktifkan staf yang sedang bertugas; wajib ditolak.
8. Periksa `audit_log.actor_id` untuk produk/restok/checkout memakai staf
   aktif; jejak approval void memakai pemegang sesi.

**Hasil wajib.**

- Setiap aksi di luar matriks melempar `DomainAuthorizationException` sebelum
  menulis apa pun (`snapshotDomain` tidak berubah).
- `actor_id` penulisan = staf aktif; `approved_by` void = owner/admin pemegang
  sesi.
- Sesi tanpa staf aktif tidak bisa menjual/mengubah data, tetapi pemilih staf
  masih dapat membaca daftar nama.
- Minimal satu `owner` aktif selalu tersisa; `staff_users` tidak pernah kosong
  dari Pemilik aktif.
- `integrity_check = ok`; `foreign_key_check` kosong.

---

## AT-07 — Pairing perangkat, izin peran, dan pencabutan

**Tujuan.** Hanya perangkat yang dipasangkan `O&A` boleh menyumbang peristiwa,
jenis peristiwa wajib sesuai peran, dan pencabutan menolak paket berikutnya
tanpa menghapus data sah.

**Prakondisi.**

- DB Utama dengan Pemilik/Admin, dua `paired_devices`: `KSR1`
  (`allowed_role = 'cashier'`, gudang toko) dan `GDG1` (`allowed_role =
  'warehouse'`, gudang utama).
- Kunci Ed25519 masing-masing perangkat terpasang; `pairing_secret` diketahui
  kedua sisi.
- Paket `PSREV01` valid dari masing-masing perangkat, plus salinan yang
  dipalsukan (signature salah, `device_code` lain, payload diubah).

**Langkah.**

1. Impor paket `KSR1` valid; hitung `staging_events` dan `applied_events`.
2. Impor paket `KSR1` yang menyelipkan `purchase`/`adjustment`; impor paket
   `GDG1` yang menyelipkan `sale`; impor `void_sale` tanpa referensi penjualan.
3. Impor paket dengan signature salah, `device_code` tidak terdaftar, dan
   `pairing_secret` lain.
4. Set `paired_devices.revoked_at = R`; impor paket berisi event
   `created_at <= R` dan paket berisi event `created_at > R`.
5. Impor paket dengan `|created_at - received_at| > 15 menit`.

**Hasil wajib.**

- Paket valid: event masuk karantina dengan `device_id`/`allowed_role` benar;
  **tidak ada** baris di `products`, `stock_movements`, `transactions`.
- Event di luar peran: **ditolak seluruh paket** (bukan sebagian) atau masuk
  `quarantined` dengan alasan `role_violation`; buku besar tidak berubah.
- Signature salah / perangkat tidak dikenal / secret salah: error terdefinisi,
  nol baris baru di `staging_*`.
- Paket dengan `created_at <= revoked_at`: diterima. Setelah `revoked_at`:
  `quarantined` alasan `device_revoked`, nol baris buku besar.
- `clock_skew`: `quarantined`, tidak ikut batch sampai admin menyetujui.
- `integrity_check = ok`; `foreign_key_check` kosong di semua jalur gagal.

---

## AT-08 — Dedup impor ganda dan urutan replay (vektor terkunci)

**Tujuan.** Impor berkas yang sama dua kali tidak menggandakan apa pun, dan
nilai persediaan/harga pokok ditentukan oleh **urutan waktu kejadian**, bukan
urutan berkas tiba.

**Prakondisi (vektor terkunci pemilik, 23 Des 2026).**

- Konteks tanggal 23 Des 2026 (`+07:00`), gudang `wh-01`, `ADM`, `GDG` (Budi),
  `KSR` (Siti), katalog `v10 -> v11`.
- Indomie Goreng awal: 20 pcs, `stock_value = 60000`; satuan `pcs`
  (`conversion_factor = 1`, harga jual 3500), `dus` (`conversion_factor = 40`,
  harga jual 136000).
- `02:00Z` `GDG` beli 1 dus, nota 124000.
- `03:15Z` `GDG` barang baru Kopi Kapal Api 3 renceng, faktor **salah ketik 12**
  lalu dikoreksi admin menjadi **10**, nota 200000.
- `04:00Z` `KSR` jual 25 pcs (`total 87500`, bayar 100000, kembali 12500).
- Paket `KSR` tiba lebih dulu dan diimpor **2 kali**.

**Langkah.**

1. Impor paket `KSR` dua kali, lalu paket `GDG`, lalu jalankan Batch Closing.
2. Ulangi skenario yang sama dengan berkas `GDG` tiba lebih dulu; hasil wajib
   **identik**.
3. Regresi urutan salah: jalankan replay dengan urutan `04:00Z` lebih dulu dari
   `02:00Z` **hanya** sebagai pembanding negatif (tidak boleh dipakai
   produksi).
4. Query hasil:

   ```sql
   SELECT p.qty_base ..., p.stock_value, la.last_cost FROM ...
   SELECT SUM(qty_delta), SUM(value_delta) FROM stock_movements
    WHERE product_id = :indomie;
   SELECT COUNT(*) FROM applied_events WHERE event_id = 'ev-ksr-01';
   ```

**Hasil wajib.**

- Indomie (`02:00Z` -> `04:00Z`): **35 pcs**, modal `divRoundHalfUp(184000 *
  25, 60) = 76667`, `stock_value = 107333`, laba kotor `10833`.
- Kopi Kapal Api: **30 bks**, `stock_value = 200000` persis (bukan
  `6667 * 30 = 200010`), `last_cost = 6667`.
- Total persediaan toko: **307333**.
- Impor ganda: `COUNT(staging_events WHERE event_id = 'ev-ksr-01') = 1`,
  `COUNT(applied_events ...) = 1`, dan tidak ada mutasi/transaksi ganda.
- Urutan berkas tiba tidak memengaruhi hasil: kedua urutan menghasilkan angka
  yang sama.
- Pembanding negatif (urutan salah `04:00Z` -> `02:00Z`): `stock_value =
  108500`, laba `27500` (selisih `1167` dan `16667` dari hasil wajib). Ini
  membuktikan urutan replay adalah kebenaran nilai, bukan kosmetik.
- Koreksi faktor `12 -> 10` diterapkan **sebelum** replay, sehingga
  `qty_base = 3 * 10 = 30`, bukan 36.
- `integrity_check = ok`; `foreign_key_check` kosong.

---

## AT-09 — Batch Closing atomik dan rollback saat audit gagal

**Tujuan.** Proses Batch Closing menulis master + buku besar + audit dalam satu
DB transaction; satu cek gagal = seluruh batch rollback tanpa jejak setengah
jadi.

**Prakondisi.**

- Karantina berisi: satu `purchase` barang baru yang belum dikonfirmasi, satu
  `sale` sah, satu `void_sale`, satu event `quarantined` (alasan valid).
- `batch_closings` baris `open` dengan `business_date` yang sama.

**Langkah.**

1. Tutup buku dengan seluruh keputusan admin (konfirmasi barang baru, setujui
   penjualan, setujui void).
2. Setelah `COMMIT`, query: jumlah `products`, `stock_movements`,
   `transactions`, `audit_log`, `applied_events`, `applied_events.replay_seq`,
   `staging_events.status`, `batch_closings.status`.
3. Ulangi dengan injeksi kegagalan berturut-turut: (a) barcode duplikat,
   (b) `SUM(qty_delta)`/`SUM(value_delta)` tidak cocok dengan cache,
   (c) `qty <= 0` tetapi `stock_value <> 0`, (d) `paid != total + change`.
4. Bandingkan keadaan logis kanonik sebelum dan sesudah setiap kegagalan.
5. Tolak satu event (karantina) lalu pastikan alasannya tidak hilang.

**Hasil wajib.**

- Sukses: `batch_closings.status = 'applied'` dengan `approved_by` +
  `applied_at`; `staging_events.status = 'applied'`; `applied_events` berisi
  seluruh `event_id` dengan `replay_seq` unik dan berurutan; `audit_log`
  mencatat aktor penyetuju; master produk baru memakai ID sementara yang
  dikonfirmasi; `catalog_version` naik 1.
- Kegagalan pada langkah 3: **rollback seluruh batch**; nol baris baru di
  `products`/`stock_movements`/`transactions`/`applied_events`;
  `staging_events.status` kembali seperti sebelum closing; keadaan logis
  kanonik identik dengan baseline.
- Penolakan/karantina: baris tetap ada dengan `reject_reason` non-kosong dan
  `audit_log`; tidak ada `DELETE` baris karantina.
- `integrity_check = ok`; `foreign_key_check` kosong setelah sukses maupun
  gagal.

---

## AT-DB — Kontrak DB imutabilitas (tanpa UI)

**Tujuan.** Membuktikan trigger skema menegakkan kontrak dokumen & log, terpisah
dari service.

**Kasus wajib (semua harus PASS).**

1. Transfer `completed`:
   - `UPDATE` header dan `DELETE` header ditolak.
   - `INSERT` item baru, `UPDATE` item, dan `DELETE` item ditolak, termasuk
     upaya memindahkan `transfer_id` dari/ke transfer `completed`.
2. Transfer `draft` yang masih punya item: `DELETE` header ditolak (FK
   `RESTRICT`); setelah item dihapus lebih dulu, header berhasil dihapus.
3. `transactions`: `completed -> voided` sah diterima (dengan `approved_by`,
   `voided_at`, `void_reason` terisi); `voided -> completed` ditolak; `UPDATE`
   kolom historis saat `completed` ditolak; `DELETE` ditolak.
4. `transaction_items`: `UPDATE` dan `DELETE` ditolak.
5. `audit_log`: `UPDATE` dan `DELETE` ditolak (append-only).
6. `stock_movements`: `UPDATE` dan `DELETE` ditolak (append-only).

Setelah seluruh kasus: `COUNT` baris dokumen tidak berubah dan
`PRAGMA foreign_key_check` kosong, `PRAGMA integrity_check = ok`.

---

## Matriks bukti minimal

| ID | Dokumen | Mutasi | Cache | Audit | Integrity |
|---|---|---|---|---|---|
| AT-01 | 1 transaksi, 2 item | 2 mutasi, sekali | = SUM | 1 event | ok |
| AT-02 | semua atau nol | semua atau nol | = SUM | konsisten | ok |
| AT-03 | status void + approver | cermin tepat | = SUM | sale/void/denied | ok |
| AT-04 | data = sumber | = sumber | = SUM | tidak berubah saat gagal | ok |
| AT-05 | role & approver | void hanya dengan admin | = SUM | approver tercatat | ok |
| AT-06 | staf aktif = actor | aksi di luar matriks ditolak | = SUM | actor/approver per peran | ok |
| AT-07 | karantina per peran | nol sampai closing | tidak berubah saat gagal | role/revoked/clock_skew | ok |
| AT-08 | 1 event = 1 baris | 107333 / 200000 / 307333 | = SUM | urutan + dedup tercatat | ok |
| AT-09 | master + buku besar 1 transaksi | replay_seq unik | = SUM | actor penyetuju closing | ok |
