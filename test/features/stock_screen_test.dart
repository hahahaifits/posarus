import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/product_service.dart';
import 'package:kasir_app/domain/services/stock_service.dart';
import 'package:kasir_app/features/stock/stock_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

void main() {
  late Directory directory;
  late SetupResult setup;
  late ProductService products;
  late StockService stock;
  final clock = Clock.fixed(DateTime.utc(2026, 12, 20, 3));

  setUp(() async {
    directory = createTestDirectory('posarus_stock_screen');
    setup = await fastSetup(testPaths(directory));
    products = ProductService(session: setup.session, clock: clock);
    stock = StockService(session: setup.session, clock: clock);
    products.createProduct(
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

  testWidgets('layar stok menampilkan qty global, nilai modal, dan gudang', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: StockScreen(session: setup.session, service: stock),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Kopi Sachet'), findsOneWidget);
    expect(find.text('Stok: 10'), findsOneWidget);
    expect(find.text('Gudang Utama: 10'), findsOneWidget);
    expect(find.text('Rp 40.000'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('stock-total-value'))).data,
      'Rp 40.000',
    );
  });

  testWidgets('restok dari layar stok menambah qty dan nilai modal', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: StockScreen(session: setup.session, service: stock),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Restok'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('purchase-supplier')),
      'Pemasok Uji',
    );
    await tester.enterText(find.byKey(const Key('purchase-qty')), '5');
    await tester.enterText(find.byKey(const Key('purchase-price')), '5000');
    await tester.pump();
    await tester.tap(find.byKey(const Key('purchase-add-line')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('purchase-draft-0')), findsOneWidget);
    await tester.tap(find.byKey(const Key('purchase-save')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Stok'));
    await tester.pumpAndSettle();

    expect(find.text('Stok: 15'), findsOneWidget);
    expect(find.text('Rp 65.000'), findsWidgets);
  });

  testWidgets('koreksi stok wajib alasan dan langsung mengubah qty', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: StockScreen(session: setup.session, service: stock),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Koreksi'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('adjustment-qty')), '3');
    await tester.tap(find.byKey(const Key('adjustment-save')));
    await tester.pumpAndSettle();

    expect(find.text('Alasan koreksi wajib diisi.'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('adjustment-reason')),
      'Rusak kena air',
    );
    await tester.tap(find.byKey(const Key('adjustment-save')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Stok'));
    await tester.pumpAndSettle();

    expect(find.text('Stok: 13'), findsOneWidget);
  });

  testWidgets('tab transfer memberi penjelasan ramah saat hanya satu gudang', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: StockScreen(session: setup.session, service: stock),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Transfer'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('transfer-single-warehouse')), findsOneWidget);
    expect(find.text('Toko ini baru punya satu gudang'), findsOneWidget);
    expect(find.byKey(const Key('transfer-save')), findsNothing);
  });
}
