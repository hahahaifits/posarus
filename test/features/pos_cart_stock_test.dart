/// Tes indikator sisa stok ringan di keranjang Kasir.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/queries/product_queries.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/pos_service.dart';
import 'package:kasir_app/domain/services/product_service.dart';
import 'package:kasir_app/features/pos/pos_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

class _CountingPosService extends PosService {
  _CountingPosService({required super.session});

  int barcodeLookups = 0;
  int searches = 0;

  @override
  ProductCatalogRow? findByBarcode(String barcode) {
    barcodeLookups++;
    return super.findByBarcode(barcode);
  }

  @override
  List<ProductCatalogRow> searchProducts(String query, {int limit = 20}) {
    searches++;
    return super.searchProducts(query, limit: limit);
  }
}

void main() {
  late Directory directory;
  late SetupResult setup;
  late ProductService productService;

  setUp(() async {
    directory = createTestDirectory('posarus_pos_stock');
    setup = await fastSetup(testPaths(directory));
    productService = ProductService(session: setup.session);
    productService.createProduct(
      const CreateProductRequest(
        name: 'Kopi Sachet',
        units: [
          ProductUnitInput(
            name: 'pcs',
            barcode: 'PCS-001',
            conversionFactor: 1,
            isBaseUnit: true,
            sellPrice: 5000,
          ),
          ProductUnitInput(
            name: 'dus',
            isBaseUnit: false,
            barcode: 'DUS-001',
            conversionFactor: 12,
            sellPrice: 50000,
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

  Future<void> pumpPos(WidgetTester tester, {PosService? service}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PosScreen(session: setup.session, service: service),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> scan(WidgetTester tester, String code) async {
    await tester.enterText(find.byKey(const Key('pos-scan')), code);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
  }

  testWidgets('kebutuhan gabungan pcs + dus memunculkan stok kurang', (
    WidgetTester tester,
  ) async {
    await pumpPos(tester);

    await scan(tester, 'DUS-001');
    // 1 dus = 12 satuan dasar, stok hanya 10 -> kurang 2 pcs.
    expect(find.text('stok kurang 2 pcs'), findsOneWidget);

    await scan(tester, 'PCS-001');
    // 12 + 1 = 13 satuan dasar -> kurang 3 pcs di kedua baris.
    expect(find.text('stok kurang 3 pcs'), findsNWidgets(2));

    final stockText = tester.widget<Text>(
      find.byKey(const Key('line-stock-0')),
    );
    final stockContext = tester.element(find.byKey(const Key('line-stock-0')));
    expect(stockText.style?.color, Theme.of(stockContext).colorScheme.error);
  });

  testWidgets('stok kurang tetap boleh dibayar (tidak memblokir kasir)', (
    WidgetTester tester,
  ) async {
    await pumpPos(tester);

    await scan(tester, 'DUS-001');
    expect(find.text('stok kurang 2 pcs'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('paid-amount')), '50000');
    await tester.pump();
    await tester.tap(find.byKey(const Key('pay-button')));
    await tester.pumpAndSettle();

    expect(find.text('Struk Pembayaran'), findsOneWidget);
    await tester.tap(find.text('Selesai'));
    await tester.pumpAndSettle();
  });

  testWidgets('sisa stok tampil floor(stockQty ~/ conversionFactor)', (
    WidgetTester tester,
  ) async {
    productService.createProduct(
      const CreateProductRequest(
        name: 'Teh Botol',
        units: [
          ProductUnitInput(
            name: 'pcs',
            barcode: 'TEH-PCS',
            conversionFactor: 1,
            isBaseUnit: true,
            sellPrice: 4000,
          ),
          ProductUnitInput(
            name: 'dus',
            isBaseUnit: false,
            barcode: 'TEH-DUS',
            conversionFactor: 12,
            sellPrice: 45000,
          ),
        ],
        openingQty: 30,
        openingTotalValue: 90000,
      ),
    );
    await pumpPos(tester);

    await scan(tester, 'TEH-PCS');
    expect(find.text('stok 30'), findsOneWidget);

    await scan(tester, 'TEH-DUS');
    // 30 ~/ 12 = 2 dus penuh; kebutuhan 1 + 12 = 13 <= 30 jadi tidak kurang.
    expect(find.text('stok 2'), findsOneWidget);
    expect(find.textContaining('stok kurang '), findsNothing);
  });

  testWidgets('rebuild tidak memicu query barcode berulang', (
    WidgetTester tester,
  ) async {
    final service = _CountingPosService(session: setup.session);
    await pumpPos(tester, service: service);

    await scan(tester, 'PCS-001');
    expect(service.barcodeLookups, 1);
    final lookupsAfterScan = service.barcodeLookups;
    final searchesAfterScan = service.searches;

    await tester.pump();
    await tester.pump();
    await tester.enterText(find.byKey(const Key('paid-amount')), '10000');
    await tester.pump();

    expect(service.barcodeLookups, lookupsAfterScan);
    expect(service.searches, searchesAfterScan);
    expect(find.text('stok 10'), findsOneWidget);
  });
}
