import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/core/utils/id_gen.dart';
import 'package:kasir_app/domain/queries/product_queries.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/domain_errors.dart';
import 'package:kasir_app/domain/services/pos_service.dart';
import 'package:kasir_app/domain/services/product_service.dart';
import 'package:kasir_app/domain/services/reports_service.dart';
import 'package:kasir_app/features/reports/reports_controller.dart';

import '_support.dart';

void main() {
  late Directory directory;
  late SetupResult setup;
  late ProductService products;
  late ReportsService reports;
  late ProductCatalogRow product;
  final clock = Clock.fixed(DateTime.utc(2026, 12, 20, 3));

  setUp(() async {
    directory = createTestDirectory('posarus_reports_service');
    setup = await fastSetup(testPaths(directory));
    products = ProductService(session: setup.session, clock: clock);
    reports = ReportsService(session: setup.session, clock: clock);
    product = products.createProduct(
      const CreateProductRequest(
        name: 'Kopi Sachet',
        units: [
          ProductUnitInput(
            name: 'pcs',
            barcode: '8991234567890',
            conversionFactor: 1,
            isBaseUnit: true,
            sellPrice: 5000,
          ),
        ],
        openingQty: 10,
        openingTotalValue: 40000,
      ),
    );
  });

  tearDown(() {
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    deleteTestDirectory(directory);
  });

  PosService posAt(DateTime utc) => PosService(
    session: setup.session,
    clock: Clock.fixed(utc),
    ids: UuidV7Generator(clock: Clock.fixed(utc)),
  );

  String sell(
    DateTime utc, {
    int qty = 1,
    ProductCatalogRow? item,
    int unitPrice = 5000,
  }) {
    final pos = posAt(utc);
    final target = item ?? product;
    final result = pos.checkout(
      transactionId: pos.newDraftId(),
      lines: [
        PosCheckoutLine(
          productId: target.id,
          productUnitId: target.baseUnit!.id,
          qty: qty,
          unitPrice: unitPrice,
        ),
      ],
      paidAmount: unitPrice * qty,
      rejectIfInsufficientStock: true,
    );
    return result.invoiceNumber;
  }

  test('ringkasan harian menghitung omzet, modal, dan laba kotor', () {
    sell(clock.nowUtc(), qty: 2);

    final summary = reports.summaryForDay(DateTime(2026, 12, 20));

    expect(summary.transactionCount, 1);
    expect(summary.revenue, 10000);
    expect(summary.cost, 8000);
    expect(summary.grossProfit, 2000);
    expect(summary.unknownCostItemCount, 0);

    final daily = reports.dailyBreakdown(
      DateTime(2026, 12, 20),
      DateTime(2026, 12, 20),
    );
    expect(daily, hasLength(1));
    expect(daily.single.day, '2026-12-20');
    expect(daily.single.totalAmount, 10000);

    final best = reports.bestSellers(
      DateTime(2026, 12, 20),
      DateTime(2026, 12, 20),
    );
    expect(best, hasLength(1));
    expect(best.single.qtyBase, 2);
    expect(best.single.revenue, 10000);
  });

  test('batas hari laporan memakai zona toko, bukan UTC mentah', () {
    sell(DateTime.utc(2026, 12, 20, 16, 59));
    sell(DateTime.utc(2026, 12, 20, 17));

    final lateNight = reports.summaryForDay(DateTime(2026, 12, 20));
    final afterMidnight = reports.summaryForDay(DateTime(2026, 12, 21));

    expect(lateNight.transactionCount, 1);
    expect(lateNight.revenue, 5000);
    expect(afterMidnight.transactionCount, 1);
    expect(afterMidnight.revenue, 5000);

    final range = reports.summaryForRange(
      DateTime(2026, 12, 20),
      DateTime(2026, 12, 21),
    );
    expect(range.transactionCount, 2);
    expect(range.revenue, 10000);
  });

  test('produk tanpa modal memunculkan peringatan cost_known = 0', () {
    final unknown = products.createProduct(
      const CreateProductRequest(
        name: 'Gula Pasir',
        units: [
          ProductUnitInput(
            name: 'pcs',
            barcode: '8990000000009',
            conversionFactor: 1,
            isBaseUnit: true,
            sellPrice: 5000,
          ),
        ],
        openingQty: 5,
      ),
    );
    sell(clock.nowUtc(), item: unknown);

    final summary = reports.summaryForDay(DateTime(2026, 12, 20));
    expect(summary.transactionCount, 1);
    expect(summary.revenue, 5000);
    expect(summary.cost, 0);
    expect(summary.unknownCostItemCount, 1);

    final inventory = reports.inventoryReport();
    expect(
      inventory.unknownCost.map((row) => row.name),
      contains('Gula Pasir'),
    );
  });

  test('transaksi void tidak dihitung omzet tetapi tampil di daftar void', () {
    final invoice = sell(clock.nowUtc(), qty: 1);
    final pos = posAt(clock.nowUtc());
    pos.voidTransaction(
      transactionId: pos.recentTransactions().single.transactionId,
      reason: 'Salah input',
    );

    final summary = reports.summaryForDay(DateTime(2026, 12, 20));
    expect(summary.transactionCount, 0);
    expect(summary.revenue, 0);

    final voids = reports.voidedTransactions(
      DateTime(2026, 12, 20),
      DateTime(2026, 12, 20),
    );
    expect(voids, hasLength(1));
    expect(voids.single.invoiceNumber, invoice);
    expect(voids.single.voidReason, 'Salah input');

    final best = reports.bestSellers(
      DateTime(2026, 12, 20),
      DateTime(2026, 12, 20),
    );
    expect(best, isEmpty);
  });

  test('overflow total penjualan tampil sebagai pesan ramah', () {
    final expensive = products.createProduct(
      const CreateProductRequest(
        name: 'Barang Mahal',
        units: [
          ProductUnitInput(
            name: 'pcs',
            barcode: '8990000000010',
            conversionFactor: 1,
            isBaseUnit: true,
            sellPrice: 9223372036854775807,
          ),
        ],
        openingQty: 2,
      ),
    );
    sell(clock.nowUtc(), item: expensive, unitPrice: 9223372036854775807);
    sell(clock.nowUtc());

    expect(
      () => reports.summaryForDay(DateTime(2026, 12, 20)),
      throwsA(isA<QueryOverflowException>()),
    );

    final controller = ReportsController(service: reports);
    expect(controller.error, isNotNull);
    expect(controller.error, contains('terlalu besar'));
  });
}
