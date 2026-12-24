import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/product_service.dart';
import 'package:kasir_app/domain/services/staff_directory_service.dart';
import 'package:kasir_app/domain/services/staff_roles.dart';
import 'package:kasir_app/features/products/products_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

void main() {
  late Directory directory;
  late SetupResult setup;

  setUp(() async {
    directory = createTestDirectory('posarus_products_screen');
    setup = await fastSetup(testPaths(directory));
  });

  tearDown(() {
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    deleteTestDirectory(directory);
  });

  testWidgets('tambah produk dari layar produk menampilkan harga dan stok', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: ProductsScreen(session: setup.session)),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Belum ada produk'), findsOneWidget);

    await tester.tap(find.text('Tambah Produk'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('product-name')),
      'Kopi Sachet',
    );
    await tester.enterText(
      find.byKey(const Key('product-category')),
      'Minuman',
    );
    await tester.enterText(find.byKey(const Key('unit-price-0')), '15000');
    await tester.enterText(find.byKey(const Key('opening-qty')), '5');
    await tester.enterText(
      find.byKey(const Key('opening-total-value')),
      '50000',
    );
    await tester.ensureVisible(find.byKey(const Key('save-product')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('save-product')));
    await tester.pumpAndSettle();

    expect(find.text('Kopi Sachet'), findsOneWidget);
    expect(find.textContaining('Rp 15.000'), findsWidgets);
    expect(find.textContaining('Stok 5'), findsOneWidget);
  });

  testWidgets('barcode duplikat menampilkan pesan ramah di form', (
    WidgetTester tester,
  ) async {
    final service = ProductService(session: setup.session);
    service.createProduct(
      const CreateProductRequest(
        name: 'Produk Lama',
        units: [
          ProductUnitInput(
            name: 'pcs',
            barcode: '8991234567890',
            conversionFactor: 1,
            isBaseUnit: true,
            sellPrice: 1000,
          ),
        ],
      ),
    );

    await tester.pumpWidget(
      MaterialApp(home: ProductsScreen(session: setup.session)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tambah Produk'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('product-name')),
      'Produk Baru',
    );
    await tester.enterText(
      find.byKey(const Key('unit-barcode-0')),
      '8991234567890',
    );
    await tester.enterText(find.byKey(const Key('unit-price-0')), '2000');
    await tester.ensureVisible(find.byKey(const Key('save-product')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('save-product')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Barcode sudah dipakai'), findsOneWidget);
  });

  Future<String> createDeletableProduct() async {
    ProductService(session: setup.session).createProduct(
      const CreateProductRequest(
        name: 'Produk Hapus',
        units: [
          ProductUnitInput(
            name: 'pcs',
            conversionFactor: 1,
            isBaseUnit: true,
            sellPrice: 5000,
          ),
        ],
      ),
    );
    return ProductService(session: setup.session)
        .listProducts()
        .firstWhere((row) => row.name == 'Produk Hapus')
        .id;
  }

  testWidgets('Admin tidak melihat hapus produk permanen', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await createDeletableProduct();
    final directory = StaffDirectoryService(session: setup.session);
    final admin = await directory.createStaff(
      name: 'Rina',
      role: StaffRole.admin,
    );
    setup.session.activateStaff(staffId: admin.id);

    await tester.pumpWidget(
      MaterialApp(home: ProductsScreen(session: setup.session)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Produk Hapus'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('product-name')), findsOneWidget);
    expect(find.byKey(const Key('delete-product')), findsNothing);
    expect(find.text('Hapus Produk'), findsNothing);
  });

  testWidgets('Gudang tidak melihat hapus produk permanen', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await createDeletableProduct();
    final directory = StaffDirectoryService(session: setup.session);
    final gudang = await directory.createStaff(
      name: 'Gudang Pagi',
      role: StaffRole.warehouse,
    );
    setup.session.activateStaff(staffId: gudang.id);

    await tester.pumpWidget(
      MaterialApp(home: ProductsScreen(session: setup.session)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Produk Hapus'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('delete-product')), findsNothing);
  });

  testWidgets('Pemilik tetap melihat hapus produk permanen', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await createDeletableProduct();

    await tester.pumpWidget(
      MaterialApp(home: ProductsScreen(session: setup.session)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Produk Hapus'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('delete-product')), findsOneWidget);
    expect(find.text('Hapus Produk'), findsOneWidget);
  });
}
