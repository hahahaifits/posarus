import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/services/cw_pos_facade.dart';
import 'package:kasir_app/domain/services/cw_temp_db_service.dart';
import 'package:kasir_app/features/cw/cw_catalog_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import '../domain/_support.dart';
import '../domain/cw_support.dart';
import '_support.dart';

void main() {
  late Directory directory;
  late String path;
  late Database db;
  late CwTempDb temp;

  final clock = Clock.fixed(DateTime.utc(2026, 12, 23, 4));

  setUp(() {
    directory = createTestDirectory('posarus_cw_catalog_screen');
    path = '${directory.path}${Platform.pathSeparator}cashier.db';
    db = openCwDb(path);
    seedCwSettings(db, role: 'cashier');
    seedCwCatalog(
      db,
      productId: 'p-indomie',
      unitId: 'u-indomie-pcs',
      name: 'Indomie Goreng',
      sellPrice: 3500,
      category: 'Makanan',
      barcode: '8991002101001',
    );
    seedCwCatalog(
      db,
      productId: 'p-kopi',
      unitId: 'u-kopi-pcs',
      name: 'Kopi Sachet',
      sellPrice: 2000,
      category: 'Minuman',
    );
    seedCwCatalog(
      db,
      productId: 'p-lain',
      unitId: 'u-lain-pcs',
      name: 'Barang Tanpa Kategori',
      sellPrice: 1000,
    );
    seedCwCatalog(
      db,
      productId: 'p-usulan',
      unitId: 'u-usulan-pcs',
      name: 'Kopi Usulan',
      sellPrice: 2500,
      status: 'local_temp',
      category: 'Minuman',
    );
    temp = CwTempDb(role: 'cashier', path: path, database: db);
  });

  tearDown(() {
    db.close();
    deleteTestDirectory(directory);
  });

  CwPosFacade facade() =>
      CwPosFacade(temp: temp, clock: clock, ids: fixtureIds(clock: clock));

  Future<void> pumpScreen(WidgetTester tester, {String role = 'cashier'}) async {
    useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(home: CwCatalogScreen(facade: facade(), role: role)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('katalog dikelompokkan per kategori yang bisa dibuka', (
    WidgetTester tester,
  ) async {
    await pumpScreen(tester);

    expect(find.byKey(const Key('cw-catalog-category-Makanan')), findsOneWidget);
    expect(find.byKey(const Key('cw-catalog-category-Minuman')), findsOneWidget);
    expect(
      find.byKey(const Key('cw-catalog-category-Tanpa kategori')),
      findsOneWidget,
    );
    expect(find.text('Indomie Goreng'), findsOneWidget);
    expect(find.text('Kopi Sachet'), findsOneWidget);
    expect(find.text('Barang Tanpa Kategori'), findsOneWidget);

    await tester.tap(find.text('Makanan'));
    await tester.pumpAndSettle();
    expect(find.text('Indomie Goreng'), findsNothing);
  });

  testWidgets('pencarian kategori dan barcode menyaring daftar', (
    WidgetTester tester,
  ) async {
    await pumpScreen(tester);

    await tester.enterText(
      find.byKey(const Key('cw-catalog-search')),
      'minuman',
    );
    await tester.pumpAndSettle();
    expect(find.text('Kopi Sachet'), findsOneWidget);
    expect(find.text('Indomie Goreng'), findsNothing);

    await tester.enterText(
      find.byKey(const Key('cw-catalog-search')),
      '8991002101001',
    );
    await tester.pumpAndSettle();
    expect(find.text('Indomie Goreng'), findsOneWidget);
    expect(find.text('Kopi Sachet'), findsNothing);
  });

  testWidgets('peran kasir hanya melihat barang resmi', (
    WidgetTester tester,
  ) async {
    await pumpScreen(tester);
    expect(find.text('Kopi Usulan'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await pumpScreen(tester, role: 'warehouse');
    expect(find.text('Kopi Usulan'), findsOneWidget);
  });
}
