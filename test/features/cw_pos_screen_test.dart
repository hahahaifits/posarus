import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/db/temp/temp_database.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/services/cw_pos_facade.dart';
import 'package:kasir_app/domain/services/cw_temp_db_service.dart';
import 'package:kasir_app/features/cw/cw_pos_screen.dart';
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
  late CwPosFacade facade;

  final clock = Clock.fixed(DateTime.utc(2026, 12, 23, 4));

  setUp(() {
    directory = createTestDirectory('posarus_cw_pos_screen');
    path = '${directory.path}${Platform.pathSeparator}cashier.db';
    db = openCwDb(path);
    seedCwSettings(db, role: 'cashier');
    _seedPairedDevice(db);
    _seedStaff(db, id: 'st-siti', name: 'Siti');
    seedCwCatalog(
      db,
      productId: 'p-indomie',
      unitId: 'u-indomie-pcs',
      name: 'Indomie Goreng',
      sellPrice: 3500,
    );
    temp = CwTempDb(role: 'cashier', path: path, database: db);
    facade = CwPosFacade(
      temp: temp,
      clock: clock,
      ids: fixtureIds(clock: clock),
    );
  });

  tearDown(() {
    db.close();
    deleteTestDirectory(directory);
  });

  Future<void> pumpScreen(WidgetTester tester) async {
    useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: CwPosScreen(
          facade: facade,
          staffId: 'st-siti',
          staffName: 'Siti',
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('scan barcode kamera menambah barang ke keranjang', (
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
        home: CwPosScreen(
          facade: facade,
          staffId: 'st-siti',
          staffName: 'Siti',
          scanBarcode: (_) async => '8991002101001',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('cw-pos-scan-camera')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cw-pos-line-u-kopi-pcs')), findsOneWidget);
  });

  testWidgets('cari katalog lalu bayar menulis antrean lokal', (
    WidgetTester tester,
  ) async {
    await pumpScreen(tester);
    await tester.enterText(
      find.byKey(const Key('cw-pos-search')),
      'indomie',
    );
    await tester.pumpAndSettle();
    expect(find.text('Indomie Goreng'), findsOneWidget);
    expect(find.text('Rp 3.500'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cw-pos-product-p-indomie')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cw-pos-line-u-indomie-pcs')), findsOneWidget);
    expect(find.text('Rp 3.500'), findsWidgets);

    await tester.enterText(find.byKey(const Key('cw-pos-paid')), '10000');
    await tester.tap(find.byKey(const Key('cw-pos-pay')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cw-pos-receipt')), findsOneWidget);
    expect(find.text('Invoice: KSR1-261223-0001'), findsOneWidget);
    expect(find.text('Kembalian: Rp 6.500'), findsOneWidget);
    expect(find.byKey(const Key('cw-pos-receipt-share')), findsOneWidget);

    final event = db
        .select(
          'SELECT event_type, business_date, staff_id, payment_method, '
          'total_amount, paid_amount, change_amount FROM pending_events',
        )
        .single;
    expect(event['event_type'], 'sale');
    expect(event['business_date'], '2026-12-23');
    expect(event['staff_id'], 'st-siti');
    expect(event['payment_method'], 'cash');
    expect(event['total_amount'], 3500);
    expect(event['paid_amount'], 10000);
    expect(event['change_amount'], 6500);
    final line = db
        .select(
          'SELECT product_id, unit_id, qty, unit_price, line_total '
          'FROM pending_event_lines',
        )
        .single;
    expect(line['product_id'], 'p-indomie');
    expect(line['unit_id'], 'u-indomie-pcs');
    expect(line['qty'], 1);
    expect(line['line_total'], 3500);

    await tester.tap(find.byKey(const Key('cw-pos-receipt-done')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cw-pos-history')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('cw-pos-sale-KSR1-261223-0001')),
      findsOneWidget,
    );
  });

  testWidgets('bayar kurang ditolak tanpa menulis peristiwa', (
    WidgetTester tester,
  ) async {
    await pumpScreen(tester);
    await tester.enterText(
      find.byKey(const Key('cw-pos-search')),
      'indomie',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cw-pos-product-p-indomie')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('cw-pos-paid')), '1000');
    await tester.tap(find.byKey(const Key('cw-pos-pay')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cw-pos-receipt')), findsNothing);
    expect(find.textContaining('kurang dari total'), findsOneWidget);
    expect(db.select('SELECT 1 FROM pending_events'), isEmpty);
  });

  testWidgets('void penjualan hari ini menulis void_sale', (
    WidgetTester tester,
  ) async {
    final sale = await facade.sell(
      staffId: 'st-siti',
      paymentMethod: 'cash',
      paidAmount: 3500,
      lines: const [
        CwCartLine(productId: 'p-indomie', unitId: 'u-indomie-pcs', qty: 1),
      ],
    );
    await pumpScreen(tester);
    await tester.tap(find.byKey(const Key('cw-pos-history')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(Key('cw-pos-sale-${sale.invoiceNumber}')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(Key('cw-pos-sale-${sale.invoiceNumber}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('cw-pos-void-${sale.invoiceNumber}')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('cw-pos-void-reason')),
      'Salah input',
    );
    await tester.tap(find.byKey(const Key('cw-pos-void-confirm')));
    await tester.pumpAndSettle();

    final voidRow = db
        .select(
          "SELECT event_type, void_ref_id, reason FROM pending_events "
          "WHERE event_type = 'void_sale'",
        )
        .single;
    expect(voidRow['void_ref_id'], sale.eventId);
    expect(voidRow['reason'], 'Salah input');
    expect(find.textContaining('Dibatalkan'), findsWidgets);
    expect(find.byKey(Key('cw-pos-void-${sale.invoiceNumber}')), findsNothing);
  });
}

void _seedPairedDevice(Database db) {
  writeTemporarySetting(
    db,
    key: 'device_id',
    value: 'dev-ksr',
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
    [id, name, 'cashier', '', '', cwFixtureTime, cwFixtureTime],
  );
}
