import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/core/utils/id_gen.dart';
import 'package:kasir_app/domain/queries/product_queries.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/pos_service.dart';
import 'package:kasir_app/domain/services/product_service.dart';
import 'package:kasir_app/domain/services/reports_service.dart';
import 'package:kasir_app/features/reports/reports_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

void main() {
  late Directory directory;
  late SetupResult setup;
  late ProductService products;
  late ReportsService reports;
  late ProductCatalogRow product;
  final clock = Clock.fixed(DateTime.utc(2026, 12, 20, 3));

  setUp(() async {
    directory = createTestDirectory('posarus_reports_screen');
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

  void sell({int qty = 1}) {
    final pos = PosService(
      session: setup.session,
      clock: clock,
      ids: UuidV7Generator(clock: clock),
    );
    pos.checkout(
      transactionId: pos.newDraftId(),
      lines: [
        PosCheckoutLine(
          productId: product.id,
          productUnitId: product.baseUnit!.id,
          qty: qty,
          unitPrice: 5000,
        ),
      ],
      paidAmount: 5000 * qty,
      rejectIfInsufficientStock: true,
    );
  }

  testWidgets('laporan harian menampilkan omzet, modal, dan laba', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    sell(qty: 2);

    await tester.pumpWidget(
      MaterialApp(
        home: ReportsScreen(session: setup.session, service: reports),
      ),
    );
    await tester.pumpAndSettle();

    String valueOf(String key) =>
        tester.widget<Text>(find.byKey(Key(key))).data!;

    expect(valueOf('reports-revenue'), 'Rp 10.000');
    expect(valueOf('reports-profit'), 'Rp 2.000');
    expect(find.byKey(const Key('reports-cost-warning')), findsNothing);
    expect(find.text('Produk terlaris'), findsOneWidget);
    expect(find.textContaining('Kopi Sachet'), findsWidgets);
    expect(valueOf('reports-inventory-value'), 'Rp 32.000');
  });

  testWidgets('laporan menampilkan peringatan bila modal belum diketahui', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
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
    final pos = PosService(
      session: setup.session,
      clock: clock,
      ids: UuidV7Generator(clock: clock),
    );
    pos.checkout(
      transactionId: pos.newDraftId(),
      lines: [
        PosCheckoutLine(
          productId: unknown.id,
          productUnitId: unknown.baseUnit!.id,
          qty: 1,
          unitPrice: 5000,
        ),
      ],
      paidAmount: 5000,
      rejectIfInsufficientStock: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ReportsScreen(session: setup.session, service: reports),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('reports-cost-warning')), findsOneWidget);
    expect(find.textContaining('belum punya modal'), findsOneWidget);
    expect(find.textContaining('Gula Pasir'), findsWidgets);
  });
}
