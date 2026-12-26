import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/db/temp/temp_database.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/services/cw_pos_facade.dart';
import 'package:kasir_app/domain/services/cw_temp_db_service.dart';
import 'package:kasir_app/features/cw/cw_warehouse_screen.dart';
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
    directory = createTestDirectory('posarus_cw_warehouse_screen');
    path = '${directory.path}${Platform.pathSeparator}warehouse.db';
    db = openCwDb(path);
    seedCwSettings(db, role: 'warehouse', deviceCode: 'GDG1');
    _seedPairedDevice(db);
    _seedStaff(db, id: 'st-gudang', name: 'Budi');
    seedCwCatalog(
      db,
      productId: 'p-indomie',
      unitId: 'u-indomie-pcs',
      name: 'Indomie Goreng',
      sellPrice: 3500,
    );
    temp = CwTempDb(role: 'warehouse', path: path, database: db);
  });

  tearDown(() {
    db.close();
    deleteTestDirectory(directory);
  });

  CwPosFacade facade() => CwPosFacade(
    temp: temp,
    clock: clock,
    ids: fixtureIds(clock: clock, seed: 11),
  );

  Future<void> pumpScreen(WidgetTester tester) async {
    useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: CwWarehouseScreen(
          facade: facade(),
          staffId: 'st-gudang',
          staffName: 'Budi',
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('scan barcode Gudang membuka baris stok masuk', (
    WidgetTester tester,
  ) async {
    seedCwCatalog(
      db,
      productId: 'p-kopi',
      unitId: 'u-kopi-pcs',
      name: 'Kopi Sachet',
      sellPrice: 2000,
      barcode: '8991002101001',
    );
    useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: CwWarehouseScreen(
          facade: facade(),
          staffId: 'st-gudang',
          staffName: 'Budi',
          scanBarcode: (_) async => '8991002101001',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('cw-wh-supplier')),
      'PT Sumber Rejeki',
    );
    await tester.tap(find.byKey(const Key('cw-wh-scan-camera')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cw-wh-stock-dialog')), findsOneWidget);
    expect(find.textContaining('Tambah Kopi Sachet'), findsOneWidget);
  });

  testWidgets('pemasok wajib diisi sebelum barang ditambahkan', (
    WidgetTester tester,
  ) async {
    await pumpScreen(tester);
    await tester.enterText(find.byKey(const Key('cw-wh-search')), 'indomie');
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('cw-wh-product-p-indomie')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cw-wh-stock-dialog')), findsNothing);
    expect(find.textContaining('Isi pemasok'), findsOneWidget);
  });

  testWidgets('batch stok masuk menulis satu peristiwa purchase', (
    WidgetTester tester,
  ) async {
    await pumpScreen(tester);
    await tester.enterText(
      find.byKey(const Key('cw-wh-supplier')),
      'PT Sumber Rejeki',
    );
    await tester.enterText(find.byKey(const Key('cw-wh-search')), 'indomie');
    await tester.pumpAndSettle();
    expect(find.text('Indomie Goreng'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cw-wh-product-p-indomie')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cw-wh-stock-dialog')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('cw-wh-stock-qty')), '5');
    await tester.enterText(find.byKey(const Key('cw-wh-stock-price')), '2500');
    await tester.pump();
    expect(find.text('Total baris: Rp 12.500'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cw-wh-stock-submit')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cw-wh-draft-0')), findsOneWidget);
    expect(find.byKey(const Key('cw-wh-draft-total')), findsOneWidget);
    await tester.tap(find.byKey(const Key('cw-wh-save-batch')));
    await tester.pumpAndSettle();

    final event = db
        .select(
          "SELECT event_type, total_bayar, supplier_name FROM pending_events "
          "WHERE event_type = 'purchase'",
        )
        .single;
    expect(event['total_bayar'], 12500);
    expect(event['supplier_name'], 'PT Sumber Rejeki');
    final line = db
        .select(
          'SELECT product_id, unit_id, qty, unit_price, line_total, note '
          'FROM pending_event_lines',
        )
        .single;
    expect(line['product_id'], 'p-indomie');
    expect(line['unit_id'], 'u-indomie-pcs');
    expect(line['qty'], 5);
    expect(line['unit_price'], 2500);
    expect(find.textContaining('Batch dari PT Sumber Rejeki tersimpan'), findsOneWidget);
    expect(find.textContaining('1 peristiwa menunggu'), findsOneWidget);
    expect(find.byKey(const Key('cw-wh-draft-0')), findsNothing);

    final batchId = db
        .select('SELECT event_id FROM pending_events')
        .single['event_id'];
    final tile = find.descendant(
      of: find.byKey(Key('cw-wh-batch-$batchId')),
      matching: find.byType(ExpansionTile),
    );
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.textContaining('5 × Rp 2.500'), findsOneWidget);
  });

  testWidgets('barang di batch bisa dibatalkan sebelum disimpan', (
    WidgetTester tester,
  ) async {
    await pumpScreen(tester);
    await tester.enterText(
      find.byKey(const Key('cw-wh-supplier')),
      'PT Sumber Rejeki',
    );
    await tester.enterText(find.byKey(const Key('cw-wh-search')), 'indomie');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cw-wh-product-p-indomie')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('cw-wh-stock-qty')), '3');
    await tester.enterText(find.byKey(const Key('cw-wh-stock-price')), '2500');
    await tester.tap(find.byKey(const Key('cw-wh-stock-submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cw-wh-draft-0')), findsOneWidget);

    final cancel = find.byKey(const Key('cw-wh-cancel-batch'));
    await tester.ensureVisible(cancel);
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cw-wh-cancel-batch-dialog')), findsOneWidget);

    await tester.tap(
      find.byKey(const Key('cw-wh-cancel-batch-keep')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cw-wh-draft-0')), findsOneWidget);

    await tester.ensureVisible(cancel);
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cw-wh-cancel-batch-confirm')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cw-wh-draft-0')), findsNothing);
    expect(find.byKey(const Key('cw-wh-save-batch')), findsNothing);
    expect(find.textContaining('Batch dibatalkan. 1 barang'), findsOneWidget);
    expect(find.byKey(const Key('cw-wh-supplier')), findsOneWidget);
    final events = db.select('SELECT COUNT(*) AS total FROM pending_events');
    expect(events.single['total'], 0);
  });

  testWidgets('usul barang baru tersimpan sebagai local_temp', (
    WidgetTester tester,
  ) async {
    await pumpScreen(tester);
    await tester.enterText(
      find.byKey(const Key('cw-wh-supplier')),
      'CV Kopi Nusantara',
    );
    await tester.tap(find.byKey(const Key('cw-wh-new-product')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cw-wh-new-dialog')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('cw-wh-new-name')),
      'Kopi Bubuk',
    );
    await tester.enterText(
      find.byKey(const Key('cw-wh-new-category')),
      'Minuman',
    );
    await tester.enterText(
      find.byKey(const Key('cw-wh-new-barcode')),
      '8991002102002',
    );
    await tester.enterText(find.byKey(const Key('cw-wh-new-sell')), '15000');
    await tester.enterText(find.byKey(const Key('cw-wh-new-qty')), '10');
    await tester.enterText(find.byKey(const Key('cw-wh-new-price')), '9000');
    await tester.pump();
    expect(find.text('Total bayar: Rp 90.000'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cw-wh-new-submit')));
    await tester.pumpAndSettle();

    final product = db
        .select(
          "SELECT name, category, status, is_active FROM catalog_products "
          "WHERE name = 'Kopi Bubuk'",
        )
        .single;
    expect(product['category'], 'Minuman');
    expect(product['status'], 'local_temp');
    expect(product['is_active'], 1);
    final unit = db
        .select(
          'SELECT i.name, i.conversion_factor, i.is_base_unit, i.sell_price, '
          'i.barcode FROM catalog_items i JOIN catalog_products p '
          'ON p.id = i.product_id WHERE p.name = ?',
          ['Kopi Bubuk'],
        )
        .single;
    expect(unit['conversion_factor'], 1);
    expect(unit['is_base_unit'], 1);
    expect(unit['sell_price'], 15000);
    expect(unit['barcode'], '8991002102002');
    final event = db
        .select(
          "SELECT event_type, total_bayar, supplier_name FROM pending_events "
          "WHERE event_type = 'purchase'",
        )
        .single;
    expect(event['total_bayar'], 90000);
    expect(event['supplier_name'], 'CV Kopi Nusantara');
    expect(find.textContaining('Usulan Kopi Bubuk tersimpan'), findsOneWidget);
  });
}

void _seedPairedDevice(Database db) {
  writeTemporarySetting(
    db,
    key: 'device_id',
    value: 'dev-gdg',
    updatedAt: cwFixtureTime,
  );
  writeTemporarySetting(
    db,
    key: 'warehouse_id',
    value: 'wh-01',
    updatedAt: cwFixtureTime,
  );
}

void _seedStaff(Database db, {required String id, required String name}) {
  db.execute(
    'INSERT INTO local_staff (id, name, role, pin_hash, pin_salt, '
    'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
    [id, name, 'warehouse', '', '', cwFixtureTime, cwFixtureTime],
  );
}
