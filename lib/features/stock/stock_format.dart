/// Format tampilan stok/laporan menurut zona waktu toko.
library;

import '../../core/utils/invoice_gen.dart';

/// Label jenis mutasi stok dalam bahasa warung.
String movementTypeLabel(String movementType) => switch (movementType) {
  'opening' => 'Stok awal',
  'purchase' => 'Restok / pembelian',
  'sale' => 'Terjual',
  'void_sale' => 'Void penjualan',
  'adjustment' => 'Koreksi stok',
  'transfer_out' => 'Transfer keluar',
  'transfer_in' => 'Transfer masuk',
  _ => movementType,
};

/// Tanggal + jam toko dari timestamp UTC ISO-8601 (`DD/MM/YYYY HH:MM`).
String formatStoreDateTime(String isoUtc, StoreOffset offset) {
  final parsed = DateTime.tryParse(isoUtc);
  if (parsed == null) return isoUtc;
  final local = offset.toStoreTime(parsed);
  final day = local.day.toString().padLeft(2, '0');
  final month = local.month.toString().padLeft(2, '0');
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '$day/$month/${local.year} $hour:$minute';
}

/// Tanggal toko dari timestamp UTC ISO-8601 (`DD/MM/YYYY`).
String formatStoreDate(String isoUtc, StoreOffset offset) {
  final parsed = DateTime.tryParse(isoUtc);
  if (parsed == null) return isoUtc;
  final local = offset.toStoreTime(parsed);
  final day = local.day.toString().padLeft(2, '0');
  final month = local.month.toString().padLeft(2, '0');
  return '$day/$month/${local.year}';
}

/// Tanggal toko dari [DateTime] komponen hari (`DD/MM/YYYY`).
String formatLocalDay(DateTime day) {
  final date = day.day.toString().padLeft(2, '0');
  final month = day.month.toString().padLeft(2, '0');
  return '$date/$month/${day.year}';
}

/// Qty bertanda untuk riwayat mutasi, mis. `+5` atau `-2`.
String signedQty(int qty) => qty > 0 ? '+$qty' : '$qty';
