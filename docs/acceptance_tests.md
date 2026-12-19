# Tes penerimaan posarus (`kasir_app`)

Status: **draf Bagian 2**, menunggu audit model kuat. Tes ini menjadi target
Bagian 8 dan harus lolos di **Android dan Windows**. Selama Bagian 2–7, bagian
yang bisa diuji di level domain/DB dijalankan lebih dulu lewat `dart test`.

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

## Ringkasan lima kriteria

| ID | Kriteria | Level minimum |
|---|---|---|
| AT-01 | Bayar dua kali tidak menggandakan transaksi/mutasi | service + DB |
| AT-02 | Listrik mati di tengah transaksi: atomisitas + pemulihan WAL | proses + DB |
| AT-03 | Dua kasir/pergantian user + otorisasi void | service + DB + UI |
| AT-04 | Restore dari `.enc`, termasuk input rusak | backup/restore + DB |
| AT-05 | Role & PIN staf, backoff, batas jujur | crypto + service + UI |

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
3. Ulangi langkah 1–2 secara bersamaan dari dua isolate/proses (jika platform
   mendukung) untuk menguji race.
4. Hitung:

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

## AT-02 — Listrik mati di tengah transaksi

**Tujuan.** DB transaction atomik: peristiwa bisnis tersimpan seluruhnya atau
tidak sama sekali. WAL memulihkan DB setelah proses berhenti mendadak.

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
   ```

4. Ulangi 3 kali per titik untuk memastikan hasil deterministik.
5. Setelah DB pulih, buat snapshot `VACUUM INTO ?` dan buka snapshot; jalankan
   `PRAGMA integrity_check` pada snapshot.

**Hasil wajib.**

- Crash sebelum `COMMIT`: `transactions`, `transaction_items`, dan
  `stock_movements` untuk `T` semuanya **0 baris**. Cache `stock_qty`/
  `stock_value` kembali ke nilai awal. Tidak ada dokumen setengah jadi.
- Crash setelah `COMMIT`: semua baris ada dan cache cocok dengan agregat.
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
5. Query status T1, mutasi cermin, cache, dan audit log.
6. Login K1 lagi dan pastikan transaksi K1 terlihat, sesi K2 tidak bocor.

**Hasil wajib.**

- Langkah 2 dan 3: void **ditolak**; T1 tetap `completed`; tidak ada mutasi
  `void_sale`; cache tidak berubah. Jika kebijakan mencatat percobaan gagal,
  `audit_log` mencatat event ditolak tanpa mengubah dokumen.
- Langkah 4: T1 menjadi `voided`, `approved_by = A`, `voided_at` terisi,
  `void_reason` terisi.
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

1. Catat hash file DB aktif A dan hash seluruh isinya (mis. SHA-256 file).
2. Restore paket valid ke A.
3. Query data A; bandingkan dengan S; jalankan `PRAGMA integrity_check`,
   `PRAGMA foreign_key_check`, dan audit cache.
4. Ulangi restore dari masing-masing input rusak (kunci salah, `.enc` korup,
   manifest beda, versi skema tidak didukung) ke A yang sudah berisi data valid.
5. Setelah setiap kegagalan, bandingkan hash file DB aktif dengan hash sebelum
   percobaan.
6. Periksa folder temp: tidak boleh ada file sementara yang tertinggal.

**Hasil wajib.**

- Restore valid: data A = data S; `integrity_check = ok`; `foreign_key_check`
  kosong; cache = agregat; `cipher_version` tetap non-kosong; backup DB lama
  otomatis dibuat dan bisa dibuka dengan kunci lama.
- Kunci salah/tag GCM gagal: restore **batal**, error jelas, hash DB aktif
  **identik** dengan sebelum percobaan.
- `.enc` korup: batal sebelum swap, hash DB aktif identik.
- Manifest beda (hash/jumlah transaksi/versi skema): batal sebelum swap, hash
  DB aktif identik.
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
2. Coba ke-5 kali; periksa `failed_attempts` dan `locked_until`.
3. Saat masih terkunci, coba PIN benar; harus ditolak.
4. Majukan waktu tes melewati `locked_until`; coba PIN benar; harus diterima
   dan `failed_attempts` kembali 0.
5. Login K, coba void transaksi tanpa PIN admin; harus ditolak.
6. Masukkan PIN admin A; void harus berhasil dan `audit_log` mencatat approver.
7. Periksa `staff_users`: `pin_hash` dan `pin_salt` berbeda antar user, tidak
   ada PIN plaintext di kolom mana pun.
8. Buka DB dengan kunci DB (tanpa PIN staf) dan pastikan data terbaca. Ini
   **diharapkan** dan bukan kegagalan: PIN staf bukan lapisan enkripsi.

**Hasil wajib.**

- `failed_attempts` bertambah tepat satu per PIN salah.
- Pada ambang ke-5, `locked_until` terisi waktu UTC di masa depan; PIN benar
  ditolak selama lock.
- Setelah lock lewat, PIN benar diterima; `failed_attempts = 0`;
  `locked_until = NULL` (atau waktu lampau yang tidak menghalangi).
- Kasir tidak bisa void tanpa PIN admin. Dengan PIN admin, void berhasil dan
  `transactions.approved_by = A`, `audit_log.approved_by = A`.
- Tidak ada PIN plaintext di DB, log, atau `auth_meta.json`.
- Hash + salt per user unik; dua user dengan PIN sama tetap menghasilkan hash
  berbeda.
- Batas jujur terdokumentasi dan diuji: siapa pun dengan file DB + kunci DB
  dapat membaca data tanpa PIN staf. PIN hanya untuk otorisasi dan audit.
- `integrity_check = ok`; `foreign_key_check` kosong.

---

## Matriks bukti minimal

| ID | Dokumen | Mutasi | Cache | Audit | Integrity |
|---|---|---|---|---|---|
| AT-01 | 1 transaksi, 2 item | 2 mutasi, sekali | = SUM | 1 event | ok |
| AT-02 | semua atau nol | semua atau nol | = SUM | konsisten | ok |
| AT-03 | status void + approver | cermin tepat | = SUM | sale/void/denied | ok |
| AT-04 | data = sumber | = sumber | = SUM | tidak berubah saat gagal | ok |
| AT-05 | role & approver | void hanya dengan admin | = SUM | approver tercatat | ok |
