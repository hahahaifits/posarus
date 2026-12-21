/// Tes integrasi tombol scan kamera Android dengan pemindai palsu.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/product_service.dart';
import 'package:kasir_app/features/pos/pos_screen.dart';
import 'package:kasir_app/features/products/product_form_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

void main() {
  late Directory directory;
  late SetupResult setup;
  late ProductService productService;

  void usePlatform(TargetPlatform platform) {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  }

  setUp(() async {
    directory = createTestDirectory('posarus_barcode_scan');
    setup = await fastSetup(testPaths(directory));
    productService = ProductService(session: setup.session);
    productService.createProduct(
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

  testWidgets(
    'Kasir Android hanya punya satu tombol kamera "Scan barcode" yang langsung '
    'membuka layar scan',
    (WidgetTester tester) async {
      usePlatform(TargetPlatform.android);
      final camera = FakeContinuousScanCamera();
      await tester.pumpWidget(
        MaterialApp(
          home: PosScreen(session: setup.session, scanCamera: camera),
        ),
      );
      await tester.pumpAndSettle();

      final scanButton = find.byKey(const Key('pos-scan-camera'));
      expect(scanButton, findsOneWidget);
      expect(find.byKey(const Key('pos-scan-continuous')), findsNothing);
      final button = tester.widget<IconButton>(scanButton);
      expect(button.tooltip, 'Scan barcode');
      expect(find.textContaining('beruntun'), findsNothing);

      await tester.tap(scanButton);
      await tester.pumpAndSettle();

      // Layar scan bawaan (bukan lembar sekali-scan) langsung terbuka.
      expect(find.text('Scan barcode'), findsOneWidget);
      expect(find.byKey(const Key('fake-camera-preview')), findsOneWidget);

      camera.emit('8991234567890');
      await tester.pumpAndSettle();
      expect(find.textContaining('Kopi Sachet × 1'), findsOneWidget);

      await tester.tap(find.byKey(const Key('continuous-scan-done')));
      await tester.pumpAndSettle();

      expect(find.text('Scan barcode'), findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const Key('pos-total'))).data,
        'Rp 5.000',
      );
    },
  );

  testWidgets('scan kamera Android mengisi barcode satuan di form produk', (
    WidgetTester tester,
  ) async {
    usePlatform(TargetPlatform.android);
    useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: ProductFormScreen(
          service: productService,
          scanBarcode: (_) async => '8991234567890',
        ),
      ),
    );
    await tester.pumpAndSettle();

    final scanButton = find.byKey(const Key('unit-barcode-scan-0'));
    expect(scanButton, findsOneWidget);
    await tester.ensureVisible(scanButton);
    await tester.pumpAndSettle();
    await tester.tap(scanButton);
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(
      find.byKey(const Key('unit-barcode-0')),
    );
    expect(field.controller!.text, '8991234567890');
  });

  testWidgets('tombol scan kamera tidak tampil di Windows', (
    WidgetTester tester,
  ) async {
    usePlatform(TargetPlatform.windows);
    await tester.pumpWidget(
      MaterialApp(
        home: PosScreen(
          session: setup.session,
          scanCamera: FakeContinuousScanCamera(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pos-scan-camera')), findsNothing);
    expect(find.byKey(const Key('pos-scan-continuous')), findsNothing);
  });
}
