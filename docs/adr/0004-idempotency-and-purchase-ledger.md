# ADR 0004: Idempotensi transaksi dan buku pembelian

- **Status:** Diterima (aktif sejak pra-0.8); **diamandemen v007** (25 Des 2026):
  tabel `purchases`/`purchase_items` ditambahkan setelah pemilik meminta riwayat
  restok per batch/pemasok.
- **Tanggal:** 20 Desember 2026
- **Rujukan:** `docs/rules.md` §12.1; `docs/PROGRESS.md` Temuan Bagian 5 dan
  "Keputusan terkunci"; `ROADMAP.md` §3 (Idempotensi pembelian).

## Amendemen v007 (25 Desember 2026)

Pemilik menyetujui penambahan tabel `suppliers`, `purchases`, dan
`purchase_items` untuk fitur restok berbatch + riwayat per pemasok. Keputusan
pembelian pada ADR ini tetap berlaku, dengan perubahan:

- `purchases.id` = `purchase_ref_id`; seluruh `stock_movements` dan
  `audit_log.entity_id` memakai ID yang sama.
- Idempotensi pembelian kini **dijamin DB**: PK `purchases.id`, trigger
  append-only, dan pengecekan payload di service. Retry dengan payload berbeda
  ditolak tanpa menulis apa pun.
- Baris item disimpan di `purchase_items`; `purchases` juga mencatat
  `supplier_id`, `business_date`, `total_amount`, dan `source` (`owner`/`cw`).
- Data historis pra-v007 tidak diisi ulang; dokumen baru mulai v007. Riwayat
  lama tetap terbaca dari `stock_movements` + `audit_log`.


## Konteks

Kasir bekerja cepat dan sering menekan tombol simpan dua kali, atau aplikasi
ditutup paksa saat transaksi sedang ditulis. Transaksi yang sama tidak boleh
tercatat dua kali, dan payload yang berbeda dengan ID yang sama tidak boleh
diam-diam menimpa data lama.

Skema saat ini **tidak memiliki** tabel `purchases`/`purchase_items`.
Pembelian (restok) hanya menghasilkan `stock_movements` dan `audit_log`.
Menambah tabel dokumen pembelian sebelum ada bukti kebutuhan akan menambah
kompleksitas skema, migrasi, dan UI yang harus dirawat oleh pengembang tunggal.

## Keputusan

### Penjualan

1. **ID transaksi = UUIDv7 yang dibuat sekali di pemanggil sebelum `post_sale`**
   dipanggil. Retry/double-tap wajib memakai ID yang sama; `post_sale` dilarang
   membuat ID baru untuk retry.
2. `post_sale` memeriksa `transactions.id` **di dalam DB transaction yang sama**
   sebelum menulis item/mutasi.
   - ID sama + payload sama -> kembalikan hasil lama tanpa menulis ulang.
   - ID sama + payload berbeda -> `IdempotencyConflictException`, tanpa
     mengubah data apa pun.
3. Constraint PK/UNIQUE di DB adalah jaring pengaman terakhir, bukan alasan
   untuk menulis item lebih dulu.
4. UI mempertahankan satu draft UUIDv7 per keranjang, menggantinya hanya saat
   payload berubah atau setelah sukses, sehingga klik ganda aman.

### Pembelian (0.8)

1. Pembelian memakai **`purchase_ref_id`** UUIDv7 yang sama untuk seluruh
   `stock_movements` dengan `ref_type = 'purchase'`.
2. `audit_log` menyimpan `event_type`/`entity_type` = `purchase`,
   `entity_id` = `purchase_ref_id`, dan salinan **payload JSON kanonik**.
3. Idempotensi pembelian **ditegakkan di service**: sebelum menulis, service
   mencari `purchase_ref_id` yang sudah ada. Retry dengan payload sama
   dikembalikan sebagai hasil lama; payload berbeda ditolak.
4. Karena tidak ada FK ke dokumen pembelian, **DB tidak menjamin** idempotensi
   pembelian. Format payload JSON kanonik harus tetap kompatibel atau memakai
   versi baru bila berubah.
5. **Tabel `purchases`/constraint unik ditunda** sampai salah satu pemicu
   berikut terbukti:
   - uji klik-ganda gagal, atau
   - pencarian `purchase_ref_id` melewati batas latensi yang disepakati pada
     dataset 50.000 baris.

## Konsekuensi

- Penjualan aman terhadap double-submit tanpa tabel tambahan.
- Pembelian memiliki risiko yang dicatat jujur: idempotensi bergantung pada
  kode service dan integritas `audit_log`, bukan constraint DB.
- `audit_log` adalah jejak audit aplikasi, **bukan** anti-tamper kriptografis.
  Hash-chained audit log baru dipertimbangkan pada 1.x.
- Bila pemicu di atas tercapai, migrasi bernomor berikutnya menambah tabel
  pembelian/constraint unik dan mengisi data historis dari `audit_log` +
  `stock_movements`.

## Alternatif yang ditolak

- **Menambah tabel `purchases` sekarang.** Ditolak sementara: belum ada bukti
  kebutuhan, dan skema yang lebih besar menambah beban migrasi/UI.
- **Mengandalkan `PRIMARY KEY` transaksi saja tanpa cek payload.** Ditolak:
  payload berbeda akan lolos sebagai "sudah ada" atau menimpa data.
- **ID baru setiap retry.** Ditolak: menjamin duplikasi baris/mutasi.
- **Edit/hapus transaksi duplikat setelah kejadian.** Ditolak: melanggar buku
  besar append-only dan jejak audit.
