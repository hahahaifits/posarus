/// Query baca penjualan/laporan untuk `lib/features/` (read-only).
library;

import 'package:sqlite3/sqlite3.dart';

import '../../core/utils/clock.dart';
import '../../core/utils/invoice_gen.dart';
import 'query_support.dart';

/// Ringkasan penjualan per hari UTC.
final class SalesDaySummaryRow {
  const SalesDaySummaryRow({
    required this.day,
    required this.transactionCount,
    required this.totalAmount,
    required this.paidAmount,
    required this.changeAmount,
  });

  final String day;
  final int transactionCount;
  final int totalAmount;
  final int paidAmount;
  final int changeAmount;
}

/// Ringkasan harian dalam rentang `[fromUtc, toUtc)` menurut `created_at`.
List<SalesDaySummaryRow> salesSummaryByUtcDay(
  Database db, {
  required String fromUtc,
  required String toUtc,
  bool includeVoided = false,
}) {
  final statusFilter = includeVoided ? '' : "AND status = 'completed' ";
  final rows = selectQuery(
    db,
    'SELECT substr(created_at, 1, 10) AS day, COUNT(*) AS transaction_count, '
    'COALESCE(SUM(total_amount), 0) AS total_amount, '
    'COALESCE(SUM(paid_amount), 0) AS paid_amount, '
    'COALESCE(SUM(change_amount), 0) AS change_amount '
    'FROM transactions WHERE created_at >= ? AND created_at < ? '
    '$statusFilter'
    'GROUP BY day ORDER BY day',
    [fromUtc, toUtc],
  );
  return [
    for (final row in rows)
      SalesDaySummaryRow(
        day: row['day'] as String,
        transactionCount: row['transaction_count'] as int,
        totalAmount: row['total_amount'] as int,
        paidAmount: row['paid_amount'] as int,
        changeAmount: row['change_amount'] as int,
      ),
  ];
}

/// Ringkasan harian menurut tanggal lokal zona/offset toko.
///
/// [fromLocalDay] inklusif dan [toLocalDay] eksklusif, format `YYYY-MM-DD`.
/// Batas hari lokal dikonversi ke UTC untuk filter, lalu hasil dikelompokkan
/// kembali berdasarkan tanggal lokal.
List<SalesDaySummaryRow> salesSummaryByStoreDay(
  Database db, {
  required StoreOffset storeOffset,
  required String fromLocalDay,
  required String toLocalDay,
  bool includeVoided = false,
}) {
  final fromUtc = _localDayStartUtc(fromLocalDay, storeOffset);
  final toUtc = _localDayStartUtc(toLocalDay, storeOffset);
  if (!fromUtc.isBefore(toUtc)) {
    throw ArgumentError('Rentang hari lokal tidak valid.');
  }

  final statusFilter = includeVoided ? '' : "AND status = 'completed' ";
  final rows = selectQuery(
    db,
    "SELECT strftime('%Y-%m-%d', created_at, ?) AS day, "
    'COUNT(*) AS transaction_count, '
    'COALESCE(SUM(total_amount), 0) AS total_amount, '
    'COALESCE(SUM(paid_amount), 0) AS paid_amount, '
    'COALESCE(SUM(change_amount), 0) AS change_amount '
    'FROM transactions WHERE created_at >= ? AND created_at < ? '
    '$statusFilter'
    'GROUP BY day ORDER BY day',
    [
      _sqliteOffsetModifier(storeOffset),
      formatUtcIso8601(fromUtc),
      formatUtcIso8601(toUtc),
    ],
  );
  return [
    for (final row in rows)
      SalesDaySummaryRow(
        day: row['day'] as String,
        transactionCount: row['transaction_count'] as int,
        totalAmount: row['total_amount'] as int,
        paidAmount: row['paid_amount'] as int,
        changeAmount: row['change_amount'] as int,
      ),
  ];
}

DateTime _localDayStartUtc(String localDay, StoreOffset storeOffset) {
  final DateTime localWallClockUtc;
  try {
    localWallClockUtc = DateTime.parse('${localDay}T00:00:00.000Z');
  } on FormatException {
    throw ArgumentError('Tanggal lokal tidak valid: "$localDay".');
  }
  if (formatUtcIso8601(localWallClockUtc).substring(0, 10) != localDay) {
    throw ArgumentError('Tanggal lokal tidak valid: "$localDay".');
  }
  return localWallClockUtc.subtract(Duration(minutes: storeOffset.minutes));
}

String _sqliteOffsetModifier(StoreOffset storeOffset) {
  final minutes = storeOffset.minutes;
  return '${minutes >= 0 ? '+' : ''}$minutes minutes';
}

/// Ringkasan satu transaksi untuk daftar/riwayat.
final class TransactionSummaryRow {
  const TransactionSummaryRow({
    required this.transactionId,
    required this.invoiceNumber,
    required this.status,
    required this.paymentMethod,
    required this.totalAmount,
    required this.paidAmount,
    required this.changeAmount,
    required this.createdAt,
  });

  final String transactionId;
  final String invoiceNumber;
  final String status;
  final String paymentMethod;
  final int totalAmount;
  final int paidAmount;
  final int changeAmount;
  final String createdAt;
}

/// Daftar transaksi terbaru (read-only).
List<TransactionSummaryRow> listTransactions(
  Database db, {
  int limit = 100,
  bool includeVoided = true,
}) {
  if (limit <= 0) {
    throw ArgumentError('limit wajib > 0');
  }
  final statusFilter = includeVoided ? '' : "WHERE status = 'completed' ";
  final rows = selectQuery(
    db,
    'SELECT id, invoice_number, status, payment_method, total_amount, '
    'paid_amount, change_amount, created_at FROM transactions '
    '$statusFilter'
    'ORDER BY created_at DESC, id DESC LIMIT ?',
    [limit],
  );
  return [
    for (final row in rows)
      TransactionSummaryRow(
        transactionId: row['id'] as String,
        invoiceNumber: row['invoice_number'] as String,
        status: row['status'] as String,
        paymentMethod: row['payment_method'] as String,
        totalAmount: row['total_amount'] as int,
        paidAmount: row['paid_amount'] as int,
        changeAmount: row['change_amount'] as int,
        createdAt: row['created_at'] as String,
      ),
  ];
}
