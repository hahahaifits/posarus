/// Tes satuan produk: pilihan cepat satuan dasar, prefill satuan tambahan,
/// dan teks bantuan `1 <satuan> = <isi> <satuan dasar>` yang langsung berubah.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/product_service.dart';
import 'package:kasir_app/features/products/product_form_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

void main() {
  late Directory directory;
  late SetupResult setup;
  late ProductService service;

  setUp(() async {
    directory = createTestDirectory('posarus_product_form');
    setup = await fastSetup(testPaths(directory));
    service = ProductService(session: setup.session);
  });

  tearDown(() {
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    deleteTestDirectory(directory);
  });

  Future<void> pumpForm(WidgetTester tester) async {
    useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(home: ProductFormScreen(service: service)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> addUnit(WidgetTester tester) async {
    final add = find.text('Tambah satuan');
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
  }

  String fieldText(WidgetTester tester, String key) =>
      tester.widget<TextField>(find.byKey(Key(key))).controller!.text;

  testWidgets('satuan gram terisi kg dengan isi 1000', (
    WidgetTester tester,
  ) async {
    await pumpForm(tester);

    final gramChip = find.byKey(const Key('base-unit-gram'));
    await tester.ensureVisible(gramChip);
    await tester.pumpAndSettle();
    await tester.tap(gramChip);
    await tester.pumpAndSettle();

    await addUnit(tester);

    expect(fieldText(tester, 'unit-name-1'), 'kg');
    expect(fieldText(tester, 'unit-conversion-1'), '1000');
    expect(find.text('1 kg = 1000 gram'), findsOneWidget);
  });

  testWidgets('satuan pcs diarahkan ke dus tanpa menebak isi', (
    WidgetTester tester,
  ) async {
    await pumpForm(tester);

    expect(fieldText(tester, 'unit-name-0'), 'pcs');
    await addUnit(tester);

    expect(fieldText(tester, 'unit-name-1'), 'dus');
    expect(fieldText(tester, 'unit-conversion-1'), '');
    expect(find.text('1 dus = ... pcs'), findsOneWidget);
  });

  testWidgets('harga satuan tambahan otomatis dari harga dasar dan isian '
      'manual tidak ditimpa', (WidgetTester tester) async {
    await pumpForm(tester);

    await tester.enterText(find.byKey(const Key('unit-buy-price-0')), '4000');
    await tester.enterText(find.byKey(const Key('unit-price-0')), '5000');
    await tester.pumpAndSettle();

    await addUnit(tester);
    await tester.enterText(find.byKey(const Key('unit-conversion-1')), '10');
    await tester.pumpAndSettle();

    expect(fieldText(tester, 'unit-price-1'), '50.000');
    expect(fieldText(tester, 'unit-buy-price-1'), '40.000');

    await tester.enterText(find.byKey(const Key('unit-price-1')), '45000');
    await tester.pumpAndSettle();
    expect(fieldText(tester, 'unit-price-1'), '45.000');

    await tester.enterText(find.byKey(const Key('unit-price-0')), '6000');
    await tester.pumpAndSettle();
    expect(fieldText(tester, 'unit-price-1'), '45.000');

    await tester.enterText(find.byKey(const Key('unit-price-1')), '');
    await tester.pumpAndSettle();
    expect(fieldText(tester, 'unit-price-1'), '60.000');
  });

  testWidgets('teks bantuan mengikuti nama dan isi yang diketik', (
    WidgetTester tester,
  ) async {
    await pumpForm(tester);

    await tester.enterText(find.byKey(const Key('unit-name-0')), 'ar');
    await tester.pumpAndSettle();
    await addUnit(tester);

    // Nama satuan tambahan masih kosong: pakai sebutan `satuan 2`.
    expect(find.text('1 satuan 2 = ... ar'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('unit-name-1')), 'sar');
    await tester.pumpAndSettle();
    expect(find.text('1 sar = ... ar'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('unit-conversion-1')), '1');
    await tester.pumpAndSettle();
    expect(find.text('1 sar = 1 ar'), findsOneWidget);
  });
}
