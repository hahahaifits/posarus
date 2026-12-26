import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/db/temp/temp_database.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/services/cw_pos_facade.dart';
import 'package:kasir_app/domain/services/cw_temp_db_service.dart';
import 'package:kasir_app/features/cw/cw_history_screen.dart';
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

  testWidgets('tombol uang cepat mengisi dibayar dan uang pas ikut keranjang', (
    WidgetTester tester,
  ) async {
    seedCwCatalog(
      db,
      productId: 'p-kopi',
      unitId: 'u-kopi-pcs',
      name: 'Kopi Sachet',
      sellPrice: 2000,
    );
    await pumpScreen(tester);

    String paidText() =>
        tester.widget<TextField>(find.byKey(const Key('cw-pos-paid')))
            .controller!
            .text;

    expect(
      tester
          .widget<ActionChip>(find.byKey(const Key('cw-pos-exact-cash')))
          .onPressed,
      isNull,
    );

    await tester.enterText(
      find.byKey(const Key('cw-pos-search')),
      'indomie',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cw-pos-product-p-indomie')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('cw-pos-exact-cash')));
    await tester.pump();
    expect(paidText(), '3500');

    // Barang kedua menambah total: Uang Pas menyesuaikan otomatis.
    await tester.enterText(find.byKey(const Key('cw-pos-search')), 'kopi');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cw-pos-product-p-kopi')));
    await tester.pumpAndSettle();
    expect(paidText(), '5500');

    // Nominal cepat mematikan mode uang pas.
    await tester.tap(find.byKey(const Key('cw-pos-cash-20000')));
    await tester.pump();
    expect(paidText(), '20000');

    await tester.tap(find.byKey(const Key('cw-pos-plus-u-indomie-pcs')));
    await tester.pump();
    expect(paidText(), '20000');

    // Kembali ke Uang Pas lalu hapus satu baris: nominal ikut total baru.
    await tester.tap(find.byKey(const Key('cw-pos-exact-cash')));
    await tester.pump();
    expect(paidText(), '9000');
    await tester.tap(find.byKey(const Key('cw-pos-remove-u-kopi-pcs')));
    await tester.pump();
    expect(paidText(), '7000');

    await tester.tap(find.byKey(const Key('cw-pos-pay')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cw-pos-receipt')), findsOneWidget);
    expect(find.text('Kembalian: Rp 0'), findsOneWidget);
  });

  testWidgets('riwayat menyediakan rincian, salin struk, dan bagikan', (
    WidgetTester tester,
  ) async {
    final sale = await facade.sell(
      staffId: 'st-siti',
      paymentMethod: 'cash',
      paidAmount: 4000,
      lines: const [
        CwCartLine(productId: 'p-indomie', unitId: 'u-indomie-pcs', qty: 1),
      ],
    );
    String? copied;
    useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: CwHistoryScreen(
          facade: facade,
          staffId: 'st-siti',
          copyText: (text) async => copied = text,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(Key('cw-pos-details-${sale.invoiceNumber}')));
    await tester.pumpAndSettle();
    expect(find.text('Rincian ${sale.invoiceNumber}'), findsOneWidget);
    expect(find.text('Indomie Goreng'), findsOneWidget);
    expect(find.textContaining('Status: Selesai'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cw-history-copy-receipt')));
    await tester.pumpAndSettle();
    expect(copied, contains(sale.invoiceNumber));
    expect(copied, contains('Total: Rp 3.500'));
    expect(
      find.byKey(const Key('cw-history-receipt-feedback')),
      findsOneWidget,
    );
    expect(find.text('Struk disalin ke papan klip.'), findsOneWidget);
    expect(find.byKey(const Key('cw-history-share-receipt')), findsOneWidget);
  });

  testWidgets('riwayat lebih dari 50 baris dipaginasi', (
    WidgetTester tester,
  ) async {
    CwSaleOutcome? first;
    for (var index = 0; index < 51; index++) {
      final sale = await facade.sell(
        staffId: 'st-siti',
        paymentMethod: 'cash',
        paidAmount: 3500,
        lines: const [
          CwCartLine(productId: 'p-indomie', unitId: 'u-indomie-pcs', qty: 1),
        ],
      );
      first ??= sale;
    }
    await pumpScreen(tester);
    await tester.tap(find.byKey(const Key('cw-pos-history')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cw-history-page-2')), findsOneWidget);

    await tester.tap(find.byKey(const Key('cw-history-page-2')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(Key('cw-pos-sale-${first!.invoiceNumber}')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('cw-history-page-prev')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(Key('cw-pos-sale-${first.invoiceNumber}')),
      findsNothing,
    );
  });

  testWidgets('tidak ada ikon segarkan di layar kasir dan riwayat', (
    WidgetTester tester,
  ) async {
    await pumpScreen(tester);
    expect(find.byIcon(Icons.refresh), findsNothing);
    await tester.tap(find.byKey(const Key('cw-pos-history')));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.refresh), findsNothing);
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
    expect(
      find.byKey(Key('cw-pos-void-${sale.invoiceNumber}')),
      findsNothing,
    );
    expect(find.text('Void'), findsOneWidget);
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
