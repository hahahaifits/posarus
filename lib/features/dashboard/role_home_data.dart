/// Pemuatan data ringkasan beranda per peran.
///
/// Semua angka uang tetap `int` rupiah dan diformat di lapisan tampilan.
/// Pemuatan bersifat defensif: kapabilitas diperiksa lagi di sini, dan satu
/// bagian yang gagal tidak mengosongkan kartu lain.
library;

import '../../core/utils/clock.dart';
import '../../core/utils/invoice_gen.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/reports_service.dart';
import '../../domain/services/staff_roles.dart';
import '../../domain/services/stock_service.dart';
import '../../domain/services/store_settings_service.dart';
import '../products/money_format.dart';
import '../stock/stock_format.dart';
import 'role_home_config.dart';

/// Satu kartu ringkasan siap tampil.
final class RoleHomeMetricView {
  const RoleHomeMetricView({
    required this.metric,
    required this.label,
    required this.value,
    this.hint,
  });

  final HomeMetric metric;
  final String label;
  final String value;
  final String? hint;
}

/// Hasil pemuatan beranda.
final class RoleHomeData {
  const RoleHomeData({required this.metrics, required this.hasPartialError});

  const RoleHomeData.empty()
    : metrics = const <RoleHomeMetricView>[],
      hasPartialError = false;

  final List<RoleHomeMetricView> metrics;

  /// True bila ada bagian yang gagal dimuat; UI menampilkan catatan ringan.
  final bool hasPartialError;
}

/// Memuat kartu ringkasan sesuai [RoleHomeConfig].
class RoleHomeDataLoader {
  const RoleHomeDataLoader({required this.session, this.clock});

  final AppSession session;
  final Clock? clock;

  Future<RoleHomeData> load(RoleHomeConfig config) async {
    final role = session.activeStaffRole;
    if (role == null || config.metrics.isEmpty) {
      return const RoleHomeData.empty();
    }

    final canReports = role.can(Capability.viewSalesReports);
    final canStock = role.can(Capability.viewStock);
    final canBackup = role.can(Capability.createBackup);

    var partial = false;

    final wantsSummary =
        config.metrics.contains(HomeMetric.revenueToday) ||
        config.metrics.contains(HomeMetric.grossProfitToday);
    final wantsStockValue = config.metrics.contains(HomeMetric.inventoryValue);
    final wantsCritical = config.metrics.contains(HomeMetric.criticalStock);
    final wantsUnknownCost = config.metrics.contains(HomeMetric.unknownCost);
    final wantsWarehouses = config.metrics.contains(HomeMetric.warehouseCount);
    final wantsLastVoid = config.metrics.contains(HomeMetric.lastVoid);
    final wantsLastBackup = config.metrics.contains(HomeMetric.lastBackup);

    final reports = canReports && (wantsSummary || wantsLastVoid)
        ? ReportsService(session: session, clock: clock)
        : null;
    final stock =
        canStock &&
            (wantsStockValue ||
                wantsCritical ||
                wantsUnknownCost ||
                wantsWarehouses)
        ? StockService(session: session, clock: clock)
        : null;

    SalesPeriodSummary? summary;
    if (reports != null && wantsSummary) {
      try {
        summary = reports.summaryForDay(reports.currentStoreDay());
      } on Object {
        partial = true;
      }
    }

    int? inventoryValue;
    int? criticalCount;
    int? unknownCostCount;
    int? warehouseCount;
    if (stock != null) {
      if (wantsStockValue) {
        try {
          inventoryValue = stock.inventoryValue();
        } on Object {
          partial = true;
        }
      }
      if (wantsCritical) {
        try {
          criticalCount = stock.outOfStock().length;
        } on Object {
          partial = true;
        }
      }
      if (wantsUnknownCost) {
        try {
          unknownCostCount = stock.unknownCost().length;
        } on Object {
          partial = true;
        }
      }
      if (wantsWarehouses) {
        try {
          warehouseCount = stock.activeWarehouses().length;
        } on Object {
          partial = true;
        }
      }
    }

    String? lastVoidInvoice;
    int lastVoidAmount = 0;
    String? lastVoidAt;
    var lastVoidLoaded = false;
    if (reports != null && wantsLastVoid) {
      try {
        final day = reports.currentStoreDay();
        final rows = reports.voidedTransactions(day, day, limit: 1);
        lastVoidLoaded = true;
        if (rows.isNotEmpty) {
          final row = rows.first;
          lastVoidInvoice = row.invoiceNumber;
          lastVoidAmount = row.totalAmount;
          lastVoidAt = row.voidedAt;
        }
      } on Object {
        partial = true;
      }
    }

    DateTime? lastBackupAt;
    String? lastBackupFile;
    var lastBackupLoaded = false;
    if (_shouldLoadBackup(wantsLastBackup, canBackup)) {
      try {
        final automation = await StoreSettingsService(clock: clock)
            .readBackupAutomation(session: session);
        lastBackupLoaded = true;
        lastBackupAt = automation.lastBackupAt;
        lastBackupFile = automation.lastBackupFile;
      } on Object {
        partial = true;
      }
    }

    final views = <RoleHomeMetricView>[];
    for (final metric in config.metrics) {
      final view = switch (metric) {
        HomeMetric.revenueToday =>
          summary == null
              ? _unavailable(metric)
              : RoleHomeMetricView(
                  metric: metric,
                  label: _label(metric),
                  value: formatRupiah(summary.revenue),
                  hint: '${summary.transactionCount} transaksi',
                ),
        HomeMetric.grossProfitToday =>
          summary == null
              ? _unavailable(metric)
              : RoleHomeMetricView(
                  metric: metric,
                  label: _label(metric),
                  value: formatRupiah(summary.grossProfit),
                  hint: summary.unknownCostItemCount > 0
                      ? '${summary.unknownCostItemCount} item biaya belum diketahui'
                      : 'Setelah modal barang',
                ),
        HomeMetric.inventoryValue =>
          inventoryValue == null
              ? _unavailable(metric)
              : RoleHomeMetricView(
                  metric: metric,
                  label: _label(metric),
                  value: formatRupiah(inventoryValue),
                  hint: 'Modal barang di gudang',
                ),
        HomeMetric.criticalStock =>
          criticalCount == null
              ? _unavailable(metric)
              : RoleHomeMetricView(
                  metric: metric,
                  label: _label(metric),
                  value: '$criticalCount produk',
                  hint: 'Habis atau minus',
                ),
        HomeMetric.unknownCost =>
          unknownCostCount == null
              ? _unavailable(metric)
              : RoleHomeMetricView(
                  metric: metric,
                  label: _label(metric),
                  value: '$unknownCostCount produk',
                  hint: 'Lengkapi modal di menu Produk',
                ),
        HomeMetric.warehouseCount =>
          warehouseCount == null
              ? _unavailable(metric)
              : RoleHomeMetricView(
                  metric: metric,
                  label: _label(metric),
                  value: '$warehouseCount gudang',
                  hint: 'Gudang aktif',
                ),
        HomeMetric.lastVoid =>
          !lastVoidLoaded
              ? _unavailable(metric)
              : RoleHomeMetricView(
                  metric: metric,
                  label: _label(metric),
                  value: lastVoidInvoice ?? 'Belum ada',
                  hint: lastVoidInvoice == null
                      ? 'Belum ada void hari ini'
                      : '${formatRupiah(lastVoidAmount)} • '
                            '${formatStoreDateTime(lastVoidAt!, reports!.storeOffset)}',
                ),
        HomeMetric.lastBackup =>
          !lastBackupLoaded
              ? _unavailable(metric)
              : RoleHomeMetricView(
                  metric: metric,
                  label: _label(metric),
                  value: lastBackupFile ?? 'Belum ada',
                  hint: lastBackupAt == null
                      ? 'Buat cadangan dari menu Cadangan'
                      : _backupTime(lastBackupAt),
                ),
      };
      // Jangan tampilkan kartu untuk kapabilitas yang tidak dimiliki peran.
      if (_allowed(metric, canReports, canStock, canBackup)) {
        views.add(view);
      }
    }

    return RoleHomeData(metrics: views, hasPartialError: partial);
  }

  bool _shouldLoadBackup(bool wanted, bool canBackup) => wanted && canBackup;

  bool _allowed(
    HomeMetric metric,
    bool canReports,
    bool canStock,
    bool canBackup,
  ) => switch (metric) {
    HomeMetric.revenueToday ||
    HomeMetric.grossProfitToday ||
    HomeMetric.lastVoid => canReports,
    HomeMetric.inventoryValue ||
    HomeMetric.criticalStock ||
    HomeMetric.unknownCost ||
    HomeMetric.warehouseCount => canStock,
    HomeMetric.lastBackup => canBackup,
  };

  RoleHomeMetricView _unavailable(HomeMetric metric) => RoleHomeMetricView(
    metric: metric,
    label: _label(metric),
    value: 'Belum tersedia',
    hint: 'Muat ulang beranda untuk mencoba lagi',
  );

  String _label(HomeMetric metric) => switch (metric) {
    HomeMetric.revenueToday => 'Omzet hari ini',
    HomeMetric.grossProfitToday => 'Laba kotor hari ini',
    HomeMetric.inventoryValue => 'Nilai persediaan',
    HomeMetric.criticalStock => 'Stok kritis',
    HomeMetric.unknownCost => 'Biaya belum diketahui',
    HomeMetric.warehouseCount => 'Jumlah gudang',
    HomeMetric.lastVoid => 'Void terakhir hari ini',
    HomeMetric.lastBackup => 'Cadangan terakhir',
  };

  String _backupTime(DateTime utc) {
    try {
      return formatStoreDateTime(
        utc.toUtc().toIso8601String(),
        StoreOffset.parse(session.storeTimezone),
      );
    } on Object {
      return utc.toUtc().toIso8601String();
    }
  }
}
