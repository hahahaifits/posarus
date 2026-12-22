/// Facade laporan penjualan & persediaan untuk `lib/features/reports/`.
///
/// Batas hari selalu memakai zona waktu toko (`AppSession.storeTimezone`),
/// bukan batas UTC mentah. Semua angka uang/qty tetap integer.
library;

import 'package:sqlite3/sqlite3.dart';

import '../../core/utils/clock.dart';
import '../../core/utils/invoice_gen.dart';
import '../queries/sales_queries.dart';
import '../queries/stock_queries.dart';
import 'app_bootstrap.dart';
import 'costing.dart';
import 'domain_errors.dart';
import 'session_guard.dart';
import 'staff_roles.dart';

/// Kesalahan laporan dengan pesan ramah untuk UI.
class ReportsServiceException extends DomainException {
  const ReportsServiceException(super.message);
}

/// Ringkasan penjualan satu rentang hari lokal toko.
final class SalesPeriodSummary {
  const SalesPeriodSummary({
    required this.fromLocalDay,
    required this.toLocalDay,
    required this.transactionCount,
    required this.revenue,
    required this.cost,
    required this.grossProfit,
    required this.unknownCostItemCount,
  });

  final String fromLocalDay;
  final String toLocalDay;
  final int transactionCount;
  final int revenue;
  final int cost;
  final int grossProfit;
  final int unknownCostItemCount;
}

/// Ringkasan nilai persediaan.
final class InventoryReport {
  const InventoryReport({
    required this.totalStockValue,
    required this.outOfStock,
    required this.unknownCost,
  });

  final int totalStockValue;
  final List<ProductStockRow> outOfStock;
  final List<ProductStockRow> unknownCost;
}

/// Format `YYYY-MM-DD` dari komponen tanggal [day].
String localDayIso(DateTime day) {
  final year = day.year.toString().padLeft(4, '0');
  final month = day.month.toString().padLeft(2, '0');
  final date = day.day.toString().padLeft(2, '0');
  return '$year-$month-$date';
}

DateTime _normalizeDay(DateTime day) => DateTime(day.year, day.month, day.day);

/// Layanan laporan: penjualan harian/rentang, persediaan, terlaris, void.
class ReportsService {
  ReportsService({required this.session, Clock? clock})
    : _clock = clock ?? Clock();

  final AppSession session;
  final Clock _clock;

  Database get _db => session.database;

  /// Offset zona waktu toko dari `settings.store_timezone`.
  StoreOffset get storeOffset => StoreOffset.parse(session.storeTimezone);

  /// Hari toko saat ini (komponen tanggal mengikuti zona toko).
  DateTime currentStoreDay() {
    final storeTime = storeOffset.toStoreTime(_clock.nowUtc());
    return DateTime(storeTime.year, storeTime.month, storeTime.day);
  }

  /// Ringkasan satu hari toko.
  SalesPeriodSummary summaryForDay(DateTime day) => summaryForRange(day, day);

  /// Ringkasan rentang hari toko inklusif `[fromDay, toDay]`.
  SalesPeriodSummary summaryForRange(DateTime fromDay, DateTime toDay) {
    requireCapability(session, Capability.viewSalesReports);
    final from = _normalizeDay(fromDay);
    final to = _normalizeDay(toDay);
    if (from.isAfter(to)) {
      throw const ReportsServiceException(
        'Tanggal awal tidak boleh melewati tanggal akhir.',
      );
    }
    final toExclusive = to.add(const Duration(days: 1));
    final totals = salesTotalsByStoreRange(
      _db,
      storeOffset: storeOffset,
      fromLocalDay: localDayIso(from),
      toLocalDay: localDayIso(toExclusive),
    );
    return SalesPeriodSummary(
      fromLocalDay: localDayIso(from),
      toLocalDay: localDayIso(to),
      transactionCount: totals.transactionCount,
      revenue: totals.totalAmount,
      cost: totals.costAmount,
      grossProfit: subtractInt64(totals.totalAmount, totals.costAmount),
      unknownCostItemCount: totals.unknownCostItemCount,
    );
  }

  /// Rincian omzet per hari toko pada rentang inklusif.
  List<SalesDaySummaryRow> dailyBreakdown(DateTime fromDay, DateTime toDay) {
    requireCapability(session, Capability.viewSalesReports);
    final from = _normalizeDay(fromDay);
    final to = _normalizeDay(toDay);
    if (from.isAfter(to)) {
      throw const ReportsServiceException(
        'Tanggal awal tidak boleh melewati tanggal akhir.',
      );
    }
    return salesSummaryByStoreDay(
      _db,
      storeOffset: storeOffset,
      fromLocalDay: localDayIso(from),
      toLocalDay: localDayIso(to.add(const Duration(days: 1))),
    );
  }

  /// Nilai modal persediaan, stok habis/minus, dan produk tanpa modal.
  InventoryReport inventoryReport() {
    requireCapability(session, Capability.viewStock);
    return InventoryReport(
      totalStockValue: totalStockValue(_db),
      outOfStock: listOutOfStockProducts(_db),
      unknownCost: listUnknownCostProducts(_db),
    );
  }

  /// Produk terlaris pada rentang hari toko inklusif.
  List<BestSellingProductRow> bestSellers(
    DateTime fromDay,
    DateTime toDay, {
    int limit = 20,
  }) {
    requireCapability(session, Capability.viewSalesReports);
    final range = _rangeArguments(fromDay, toDay);
    return listBestSellingProducts(
      _db,
      storeOffset: storeOffset,
      fromLocalDay: range.from,
      toLocalDay: range.to,
      limit: limit,
    );
  }

  /// Transaksi void pada rentang hari toko inklusif.
  List<VoidedTransactionRow> voidedTransactions(
    DateTime fromDay,
    DateTime toDay, {
    int limit = 20,
  }) {
    requireCapability(session, Capability.viewSalesReports);
    final range = _rangeArguments(fromDay, toDay);
    return listVoidedTransactionsByStoreRange(
      _db,
      storeOffset: storeOffset,
      fromLocalDay: range.from,
      toLocalDay: range.to,
      limit: limit,
    );
  }

  ({String from, String to}) _rangeArguments(DateTime fromDay, DateTime toDay) {
    final from = _normalizeDay(fromDay);
    final to = _normalizeDay(toDay);
    if (from.isAfter(to)) {
      throw const ReportsServiceException(
        'Tanggal awal tidak boleh melewati tanggal akhir.',
      );
    }
    return (
      from: localDayIso(from),
      to: localDayIso(to.add(const Duration(days: 1))),
    );
  }
}
