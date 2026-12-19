/// Pengendali layar laporan: muat ringkasan penjualan, persediaan, terlaris,
/// dan transaksi void untuk satu rentang hari toko.
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/queries/sales_queries.dart';
import '../../domain/services/domain_errors.dart';
import '../../domain/services/reports_service.dart';

class ReportsController extends ChangeNotifier {
  ReportsController({required this.service}) {
    final today = service.currentStoreDay();
    _fromDay = today;
    _toDay = today;
    load();
  }

  final ReportsService service;
  late DateTime _fromDay;
  late DateTime _toDay;
  SalesPeriodSummary? _summary;
  List<SalesDaySummaryRow> _daily = const [];
  InventoryReport? _inventory;
  List<BestSellingProductRow> _bestSellers = const [];
  List<VoidedTransactionRow> _voided = const [];
  String? _error;

  DateTime get fromDay => _fromDay;
  DateTime get toDay => _toDay;
  SalesPeriodSummary? get summary => _summary;
  List<SalesDaySummaryRow> get daily => _daily;
  InventoryReport? get inventory => _inventory;
  List<BestSellingProductRow> get bestSellers => _bestSellers;
  List<VoidedTransactionRow> get voided => _voided;
  String? get error => _error;

  /// Mengubah rentang (inklusif) lalu memuat ulang.
  void setRange(DateTime fromDay, DateTime toDay) {
    final from = DateTime(fromDay.year, fromDay.month, fromDay.day);
    final to = DateTime(toDay.year, toDay.month, toDay.day);
    if (from.isAfter(to)) {
      _error = 'Tanggal awal tidak boleh melewati tanggal akhir.';
      notifyListeners();
      return;
    }
    _fromDay = from;
    _toDay = to;
    load();
  }

  /// Hari ini menurut zona waktu toko.
  void presetToday() =>
      setRange(service.currentStoreDay(), service.currentStoreDay());

  /// [days] hari terakhir termasuk hari ini.
  void presetLastDays(int days) {
    final today = service.currentStoreDay();
    setRange(today.subtract(Duration(days: days - 1)), today);
  }

  void load() {
    try {
      _summary = service.summaryForRange(_fromDay, _toDay);
      _daily = service.dailyBreakdown(_fromDay, _toDay);
      _inventory = service.inventoryReport();
      _bestSellers = service.bestSellers(_fromDay, _toDay);
      _voided = service.voidedTransactions(_fromDay, _toDay);
      _error = null;
    } on QueryOverflowException {
      _error =
          'Angka laporan terlalu besar untuk dijumlahkan. Persempit rentang '
          'tanggal atau periksa data stok.';
    } on DomainException catch (error) {
      _error = error.message;
    } catch (_) {
      _error = 'Laporan tidak dapat dibaca. Coba lagi.';
    }
    notifyListeners();
  }
}
