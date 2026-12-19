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

/// Total penjualan satu rentang hari lokal toko.
final class SalesTotalsRow {
  const SalesTotalsRow({
    required this.transactionCount,
    required this.totalAmount,
    required this.paidAmount,
    required this.changeAmount,
    required this.costAmount,
    required this.unknownCostItemCount,
  });

  final int transactionCount;
  final int totalAmount;
  final int paidAmount;
  final int changeAmount;
  final int costAmount;
  final int unknownCostItemCount;
}

/// Total penjualan untuk `[fromLocalDay, toLocalDay)` menurut zona toko.
///
/// [costAmount] = `SUM(transaction_items.value_applied)` transaksi yang dihitung,
/// sehingga laba kotor = omzet - modal. [unknownCostItemCount] menghitung item
/// yang produknya masih `cost_known = 0`.
SalesTotalsRow salesTotalsByStoreRange(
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
  final fromIso = formatUtcIso8601(fromUtc);
  final toIso = formatUtcIso8601(toUtc);
  final statusFilter = includeVoided ? '' : "AND status = 'completed' ";
  final headerRows = selectQuery(
    db,
    'SELECT COUNT(*) AS transaction_count, '
    'COALESCE(SUM(total_amount), 0) AS total_amount, '
    'COALESCE(SUM(paid_amount), 0) AS paid_amount, '
    'COALESCE(SUM(change_amount), 0) AS change_amount '
    'FROM transactions WHERE created_at >= ? AND created_at < ? '
    '$statusFilter',
    [fromIso, toIso],
  );
  final header = headerRows.first;
  final itemStatusFilter = includeVoided ? '' : "AND t.status = 'completed' ";
  final itemRows = selectQuery(
    db,
    'SELECT COALESCE(SUM(ti.value_applied), 0) AS cost_amount, '
    'COALESCE(SUM(CASE WHEN p.cost_known = 0 THEN 1 ELSE 0 END), 0) '
    'AS unknown_cost_item_count '
    'FROM transaction_items ti '
    'JOIN transactions t ON t.id = ti.transaction_id '
    'JOIN products p ON p.id = ti.product_id '
    'WHERE t.created_at >= ? AND t.created_at < ? '
    '$itemStatusFilter',
    [fromIso, toIso],
  );
  final item = itemRows.first;
  return SalesTotalsRow(
    transactionCount: header['transaction_count'] as int,
    totalAmount: header['total_amount'] as int,
    paidAmount: header['paid_amount'] as int,
    changeAmount: header['change_amount'] as int,
    costAmount: item['cost_amount'] as int,
    unknownCostItemCount: item['unknown_cost_item_count'] as int,
  );
}

/// Satu produk terlaris pada rentang hari lokal toko.
final class BestSellingProductRow {
  const BestSellingProductRow({
    required this.productId,
    required this.productName,
    required this.qtyBase,
    required this.revenue,
  });

  final String productId;
  final String productName;
  final int qtyBase;
  final int revenue;
}

/// Produk terlaris (qty dasar terjual) pada `[fromLocalDay, toLocalDay)`.
List<BestSellingProductRow> listBestSellingProducts(
  Database db, {
  required StoreOffset storeOffset,
  required String fromLocalDay,
  required String toLocalDay,
  int limit = 20,
}) {
  if (limit <= 0) {
    throw ArgumentError('limit wajib > 0');
  }
  final fromUtc = _localDayStartUtc(fromLocalDay, storeOffset);
  final toUtc = _localDayStartUtc(toLocalDay, storeOffset);
  if (!fromUtc.isBefore(toUtc)) {
    throw ArgumentError('Rentang hari lokal tidak valid.');
  }
  final rows = selectQuery(
    db,
    'SELECT ti.product_id, p.name AS product_name, '
    'COALESCE(SUM(ti.qty_base), 0) AS qty_base, '
    'COALESCE(SUM(ti.line_total), 0) AS revenue '
    'FROM transaction_items ti '
    'JOIN transactions t ON t.id = ti.transaction_id '
    'JOIN products p ON p.id = ti.product_id '
    "WHERE t.status = 'completed' AND t.created_at >= ? AND t.created_at < ? "
    'GROUP BY ti.product_id, p.name '
    'ORDER BY qty_base DESC, revenue DESC, p.name COLLATE NOCASE '
    'LIMIT ?',
    [formatUtcIso8601(fromUtc), formatUtcIso8601(toUtc), limit],
  );
  return [
    for (final row in rows)
      BestSellingProductRow(
        productId: row['product_id'] as String,
        productName: row['product_name'] as String,
        qtyBase: row['qty_base'] as int,
        revenue: row['revenue'] as int,
      ),
  ];
}

/// Satu transaksi yang sudah di-void pada rentang hari lokal toko.
final class VoidedTransactionRow {
  const VoidedTransactionRow({
    required this.transactionId,
    required this.invoiceNumber,
    required this.totalAmount,
    required this.voidedAt,
    required this.voidReason,
    required this.approvedByName,
  });

  final String transactionId;
  final String invoiceNumber;
  final int totalAmount;
  final String voidedAt;
  final String voidReason;
  final String? approvedByName;
}

/// Daftar transaksi void pada `[fromLocalDay, toLocalDay)`, terbaru dulu.
List<VoidedTransactionRow> listVoidedTransactionsByStoreRange(
  Database db, {
  required StoreOffset storeOffset,
  required String fromLocalDay,
  required String toLocalDay,
  int limit = 20,
}) {
  if (limit <= 0) {
    throw ArgumentError('limit wajib > 0');
  }
  final fromUtc = _localDayStartUtc(fromLocalDay, storeOffset);
  final toUtc = _localDayStartUtc(toLocalDay, storeOffset);
  if (!fromUtc.isBefore(toUtc)) {
    throw ArgumentError('Rentang hari lokal tidak valid.');
  }
  final rows = selectQuery(
    db,
    'SELECT t.id, t.invoice_number, t.total_amount, t.voided_at, '
    't.void_reason, s.name AS approved_by_name '
    'FROM transactions t '
    'LEFT JOIN staff_users s ON s.id = t.approved_by '
    "WHERE t.status = 'voided' AND t.created_at >= ? AND t.created_at < ? "
    'ORDER BY t.voided_at DESC, t.id DESC LIMIT ?',
    [formatUtcIso8601(fromUtc), formatUtcIso8601(toUtc), limit],
  );
  return [
    for (final row in rows)
      VoidedTransactionRow(
        transactionId: row['id'] as String,
        invoiceNumber: row['invoice_number'] as String,
        totalAmount: row['total_amount'] as int,
        voidedAt: (row['voided_at'] as String?) ?? '',
        voidReason: (row['void_reason'] as String?) ?? '',
        approvedByName: row['approved_by_name'] as String?,
      ),
  ];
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
