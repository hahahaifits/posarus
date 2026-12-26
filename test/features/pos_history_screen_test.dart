import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/queries/pos_queries.dart';
import 'package:kasir_app/domain/queries/product_queries.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/pos_service.dart';
import 'package:kasir_app/domain/services/product_service.dart';
import 'package:kasir_app/domain/services/staff_pin_service.dart';
import 'package:kasir_app/features/pos/pos_history_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

class _FakePinPosService extends PosService {
  _FakePinPosService({required super.session});

  final List<String> verifiedPins = <String>[];

  @override
  Future<StaffPinCheck> verifyAdminPin(String pin) async {
    verifiedPins.add(pin);
    return const StaffPinCheck(
      outcome: StaffPinOutcome.verified,
      failedAttempts: 0,
    );
  }
}

void main() {
  late Directory directory;
  late SetupResult setup;
  late ProductCatalogRow product;
  late PosTransactionRow sale;

  setUp(() async {
    directory = createTestDirectory('posarus_pos_history');
    setup = await fastSetup(testPaths(directory));
    product = ProductService(session: setup.session).createProduct(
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
    // Satu transaksi: 2 pcs x Rp 5.000, dibayar Rp 12.000.
    final service = PosService(session: setup.session);
    service.checkout(
      transactionId: service.newDraftId(),
      lines: [
        PosCheckoutLine(
          productId: product.id,
          productUnitId: product.baseUnit!.id,
          qty: 2,
          unitPrice: 5000,
        ),
      ],
      paidAmount: 12000,
    );
    sale = service.recentTransactions().single;
  });

  tearDown(() {
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    deleteTestDirectory(directory);
  });

  Future<void> pumpHistory(WidgetTester tester, {PosService? service}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PosHistoryScreen(session: setup.session, service: service),
      ),
    );
    await tester.pumpAndSettle();
  }

  int stockQty() =>
      ProductService(session: setup.session).findProduct(product.id)!.stockQty;

  testWidgets('geser satu arah membuka rincian, kartu tetap di daftar', (
    WidgetTester tester,
  ) async {
    await pumpHistory(tester);
    expect(find.text(sale.invoiceNumber), findsOneWidget);

    await tester.drag(find.byType(Dismissible), const Offset(500, 0));
    await tester.pumpAndSettle();

    expect(find.text('Rincian ${sale.invoiceNumber}'), findsOneWidget);
    expect(find.textContaining('Status: Selesai'), findsOneWidget);
    // Item transaksi.
    expect(find.text('Kopi Sachet'), findsOneWidget);
    expect(find.text('2 pcs'), findsOneWidget);
    // Total, dibayar, kembalian (nilai rupiah utuh).
    expect(find.text('Total'), findsOneWidget);
    expect(find.text('Rp 10.000'), findsNWidgets(2));
    expect(find.text('Dibayar'), findsOneWidget);
    expect(find.text('Rp 12.000'), findsOneWidget);
    expect(find.text('Kembalian'), findsOneWidget);
    expect(find.text('Rp 2.000'), findsOneWidget);

    // Kartu sengaja tidak hilang dari daftar setelah geser.
    expect(find.byType(Dismissible), findsOneWidget);
    expect(find.text(sale.invoiceNumber), findsOneWidget);

    // Tutup lembar rincian, daftar tetap utuh.
    await tester.tapAt(const Offset(400, 10));
    await tester.pumpAndSettle();
    expect(find.text('Rincian ${sale.invoiceNumber}'), findsNothing);
    expect(find.text(sale.invoiceNumber), findsOneWidget);
  });

  testWidgets('geser arah lain pada transaksi completed membuka alur Void', (
    WidgetTester tester,
  ) async {
    final service = _FakePinPosService(session: setup.session);
    await pumpHistory(tester, service: service);
    expect(stockQty(), 8);

    await tester.drag(find.byType(Dismissible), const Offset(-500, 0));
    await tester.pumpAndSettle();

    // Dialog alasan dulu, lalu PIN admin.
    expect(find.text('Void ${sale.invoiceNumber}?'), findsOneWidget);
    expect(find.text('Alasan void'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('void-reason-input')),
      'Salah input',
    );
    await tester.tap(find.text('Lanjut'));
    await tester.pumpAndSettle();

    expect(find.text('PIN Pemilik'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '1234');
    await tester.tap(find.text('Setujui'));
    await tester.pumpAndSettle();

    expect(service.verifiedPins, ['1234']);
    expect(find.widgetWithText(Chip, 'Void'), findsOneWidget);
    expect(
      find.text('Transaksi ${sale.invoiceNumber} berhasil di-void.'),
      findsOneWidget,
    );
    // Void = mutasi cermin, stok kembali ke 10.
    expect(stockQty(), 10);
  });

  testWidgets('ketuk kartu juga membuka rincian (Windows/desktop)', (
    WidgetTester tester,
  ) async {
    await pumpHistory(tester);

    await tester.tap(find.text(sale.invoiceNumber));
    await tester.pumpAndSettle();

    expect(find.text('Rincian ${sale.invoiceNumber}'), findsOneWidget);
    expect(find.text('Kopi Sachet'), findsOneWidget);
    expect(find.text('Rp 10.000'), findsNWidgets(2));
    expect(find.textContaining('Status: Selesai'), findsOneWidget);
    expect(find.byType(Dismissible), findsOneWidget);
  });

  testWidgets('transaksi void: geser arah Void membuka rincian, bukan dialog', (
    WidgetTester tester,
  ) async {
    final service = PosService(session: setup.session);
    service.voidTransaction(
      transactionId: sale.transactionId,
      reason: 'Uji void',
    );
    await pumpHistory(tester);

    await tester.drag(find.byType(Dismissible), const Offset(-500, 0));
    await tester.pumpAndSettle();

    expect(find.text('Alasan void'), findsNothing);
    expect(find.text('Rincian ${sale.invoiceNumber}'), findsOneWidget);
    expect(find.textContaining('Status: Void'), findsOneWidget);
    expect(find.widgetWithText(Chip, 'Void'), findsOneWidget);
  });

  testWidgets('desktop: tombol Rincian eksplisit membuka dialog terbatas', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.reset);

    await pumpHistory(tester);

    // Desktop tidak memakai swipe; tombol eksplisit jadi jalur utama.
    expect(find.byType(Dismissible), findsNothing);
    expect(find.byTooltip('Rincian'), findsOneWidget);

    await tester.tap(find.byKey(Key('details-${sale.transactionId}')));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    final dialogMaterial = find
        .descendant(of: find.byType(Dialog), matching: find.byType(Material))
        .first;
    expect(tester.getSize(dialogMaterial).width, lessThanOrEqualTo(600));
    expect(find.text('Rincian ${sale.invoiceNumber}'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('riwayat dipaginasi 50 baris dan tombol halaman dinonaktifkan '
      'di ujung', (WidgetTester tester) async {
    final service = PosService(session: setup.session);
    for (var index = 0; index < 54; index++) {
      service.checkout(
        transactionId: service.newDraftId(),
        lines: [
          PosCheckoutLine(
            productId: product.id,
            productUnitId: product.baseUnit!.id,
            qty: 1,
            unitPrice: 5000,
          ),
        ],
        paidAmount: 5000,
      );
    }

    await pumpHistory(tester);

    expect(service.recentTransactions(offset: 50), hasLength(5));
    expect(find.text(sale.invoiceNumber), findsNothing);
    expect(find.byKey(const Key('history-page-1')), findsOneWidget);
    expect(find.byKey(const Key('history-page-2')), findsOneWidget);
    final prev = tester.widget<IconButton>(
      find.byKey(const Key('history-page-prev')),
    );
    final next = tester.widget<IconButton>(
      find.byKey(const Key('history-page-next')),
    );
    expect(prev.onPressed, isNull);
    expect(next.onPressed, isNotNull);

    await tester.tap(find.byKey(const Key('history-page-next')));
    await tester.pumpAndSettle();

    expect(find.text(sale.invoiceNumber), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('history-page-prev')))
          .onPressed,
      isNotNull,
    );
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('history-page-next')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('desktop: klik kanan kartu menampilkan menu Rincian dan Void', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.reset);

    await pumpHistory(tester);

    await tester.tap(find.text(sale.invoiceNumber), buttons: kSecondaryButton);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('history-menu-details')), findsOneWidget);
    expect(find.byKey(const Key('history-menu-void')), findsOneWidget);

    await tester.tap(find.byKey(const Key('history-menu-details')));
    await tester.pumpAndSettle();

    expect(find.text('Rincian ${sale.invoiceNumber}'), findsOneWidget);
    final dialogMaterial = find
        .descendant(of: find.byType(Dialog), matching: find.byType(Material))
        .first;
    expect(tester.getSize(dialogMaterial).width, lessThanOrEqualTo(600));
    expect(tester.takeException(), isNull);
  });
}
