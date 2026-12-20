# ADR 0002: Buku besar integer dan aturan costing

- **Status:** Diterima (aktif sejak pra-0.8)
- **Tanggal:** 20 Desember 2026
- **Rujukan:** `docs/rules.md` §1-§5, §18; `docs/architecture.md` §4;
  `docs/schema_v2.sql`; `docs/PROGRESS.md` bagian "Keputusan terkunci".

## Konteks

Uang rupiah dan qty satuan harus selalu dapat direkonsiliasi. Kesalahan
pembulatan floating point akan membuat laporan laba, nilai persediaan, dan
void tidak pernah cocok. Data juga harus tetap benar saat listrik mati,
aplikasi ditutup paksa, atau kasir menekan tombol simpan dua kali.

Warung memakai satuan berlapis (mis. dus dan pcs) dengan `conversion_factor`
integer. Modal sering belum diketahui saat produk pertama kali dibuat, sehingga
sistem harus jujur tentang laba yang belum lengkap.

## Keputusan

1. **Uang dan qty adalah `INTEGER`** (integer 64-bit native, bukan web), dalam
   rupiah utuh dan satuan terkecil. `double`/`REAL` dilarang untuk nilai
   bisnis.
2. **Satu helper pembulatan** dipakai di seluruh domain:

   ```dart
   int divRoundHalfUp(int a, int b) {
     if (a < 0 || b <= 0) throw ArgumentError('divRoundHalfUp: a>=0 dan b>0');
     return (a + b ~/ 2) ~/ b;
   }
   ```

   Guard memakai `throw`, bukan `assert`, karena `assert` hilang di build
   release. Overflow perkalian/penjumlahan uang-qty dideteksi eksplisit sebelum
   operasi dan melempar error tanpa menulis apa pun.
3. **`stock_movements` adalah buku besar append-only.** Trigger menolak
   `UPDATE` dan `DELETE`. Stok dan nilai persediaan adalah
   `SUM(qty_delta)`/`SUM(value_delta)`; kolom di tabel master hanya cache
   turunan yang diaudit oleh `db_audit.dart`.
4. **`stock_value` adalah nilai global per produk**, bukan per gudang. Qty per
   gudang selalu dihitung dari mutasi. Invarian: `stock_value >= 0` dan bila
   qty global `<= 0` maka `stock_value = 0`.
5. **Enam aturan nilai persediaan** (beli saat stok `>= 0`, beli saat stok
   negatif, jual normal, jual habis/nyebrang nol, jual saat qty awal `<= 0`,
   dan void sebagai mutasi cermin) mengikuti `docs/rules.md` §4. Nilai yang
   dipotong per baris jual disimpan di `transaction_items.value_applied` dan
   tidak dihitung ulang saat void.
6. **Koreksi lewat mutasi baru**, bukan edit/hapus baris lama: void, opname,
   barang rusak, atau transfer balik.
7. **Satu peristiwa bisnis = satu DB transaction** yang menulis dokumen,
   mutasi, cache, dan audit sekaligus. Tidak boleh ada mutasi tanpa dokumen
   atau cache yang tertinggal.
8. **`cost_known = 0` berarti modal belum diketahui.** Penjualan tetap boleh;
   nilai persediaan yang dipotong `0`. Laba kotor di laporan hanya menghitung
   baris `cost_known = 1`, disertai jumlah item yang modalnya belum terisi.

## Konsekuensi

- Laporan dapat direkonsiliasi ulang kapan saja dari buku besar; cache yang
  rusak dapat dideteksi dan backup dibatalkan sebelum snapshot.
- Pembagian yang tidak habis dibulatkan setengah ke atas, sehingga total
  potongan nilai tidak pernah melebihi `stock_value`.
- Perubahan aturan costing adalah perubahan keputusan terkunci: harus mengubah
  `docs/rules.md`, `docs/PROGRESS.md`, dan tes invarian dalam satu rangkaian.
- Pembelian tanpa tabel `purchases` tetap dapat idempoten lewat
  `purchase_ref_id` + `audit_log` (lihat ADR 0004).

## Alternatif yang ditolak

- **`REAL`/`double` untuk uang.** Ditolak: pembulatan tidak deterministik dan
  sulit diaudit.
- **Nilai persediaan per gudang.** Ditolak: transfer antar gudang tidak boleh
  mengubah nilai global; perhitungan per gudang akan menggandakan modal.
- **Edit/hapus mutasi lama untuk koreksi.** Ditolak: menghilangkan jejak audit
  dan membuat laporan historis berubah diam-diam.
- **FIFO/lapisan biaya per batch.** Ditunda; bukan kebutuhan pilot dan
  menambah kompleksitas besar.
