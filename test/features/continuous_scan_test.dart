/// Tes mode scan beruntun dengan kamera palsu.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/pos_service.dart';
import 'package:kasir_app/domain/services/product_service.dart';
import 'package:kasir_app/features/pos/continuous_scan_screen.dart';
import 'package:kasir_app/features/pos/pos_controller.dart';
import 'package:kasir_app/features/pos/pos_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

class _FakeCamera implements ContinuousScanCamera {
  final ValueNotifier<ScanTorchState> _torch = ValueNotifier<ScanTorchState>(
    ScanTorchState.off,
  );
  ValueChanged<String>? _handler;
  int stopCount = 0;
  int disposeCount = 0;
  int toggleCount = 0;

  @override
  set onDetect(ValueChanged<String>? handler) => _handler = handler;

  @override
  Widget buildPreview(BuildContext context) =>
      const ColoredBox(key: Key('fake-camera-preview'), color: Colors.black);

  @override
  ValueListenable<ScanTorchState> get torch => _torch;

  @override
  Future<void> toggleTorch() async {
    toggleCount++;
    _torch.value = _torch.value == ScanTorchState.on
        ? ScanTorchState.off
        : ScanTorchState.on;
  }

  @override
  Future<void> stop() async {
    stopCount++;
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
  }

  void emit(String code) => _handler?.call(code);
}

void main() {
  late Directory directory;
  late SetupResult setup;
  late PosService service;

  setUp(() async {
    directory = createTestDirectory('posarus_continuous_scan');
    setup = await fastSetup(testPaths(directory));
    service = PosService(session: setup.session);
    ProductService(session: setup.session).createProduct(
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

  Future<PosController> pumpScanScreen(
    WidgetTester tester, {
    required _FakeCamera camera,
    required DateTime Function() now,
  }) async {
    final controller = PosController(service: service);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const Key('open-scan'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ContinuousScanScreen(
                      controller: controller,
                      service: service,
                      camera: camera,
                      now: now,
                    ),
                  ),
                ),
                child: const Text('Buka'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open-scan')));
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets('barcode sama dalam < 1,2 detik diabaikan (cooldown)', (
    WidgetTester tester,
  ) async {
    var now = DateTime.utc(2026, 12, 20, 10);
    final camera = _FakeCamera();
    final controller = await pumpScanScreen(
      tester,
      camera: camera,
      now: () => now,
    );

    camera.emit('PCS-001');
    await tester.pump();
    expect(controller.lines.length, 1);
    expect(controller.lines.single.qty, 1);
    expect(find.textContaining('Kopi Sachet × 1'), findsOneWidget);

    now = now.add(const Duration(milliseconds: 500));
    camera.emit('PCS-001');
    await tester.pump();
    expect(controller.lines.single.qty, 1);

    now = now.add(const Duration(milliseconds: 400));
    camera.emit('PCS-001');
    await tester.pump();
    expect(controller.lines.single.qty, 1);
  });

  testWidgets('barcode sama setelah >= 1,2 detik menambah qty +1', (
    WidgetTester tester,
  ) async {
    var now = DateTime.utc(2026, 12, 20, 10);
    final camera = _FakeCamera();
    final controller = await pumpScanScreen(
      tester,
      camera: camera,
      now: () => now,
    );

    camera.emit('PCS-001');
    await tester.pump();
    now = now.add(kContinuousScanCooldown);
    camera.emit('PCS-001');
    await tester.pump();

    expect(controller.lines.length, 1);
    expect(controller.lines.single.qty, 2);
    expect(find.textContaining('Kopi Sachet × 2'), findsOneWidget);
    expect(find.byKey(const Key('continuous-qty-0')), findsOneWidget);
  });

  testWidgets('barcode dus masuk sebagai satuan dus dengan stok kurang', (
    WidgetTester tester,
  ) async {
    final now = DateTime.utc(2026, 12, 20, 10);
    final camera = _FakeCamera();
    final controller = await pumpScanScreen(
      tester,
      camera: camera,
      now: () => now,
    );

    camera.emit('DUS-001');
    await tester.pump();

    expect(controller.lines.single.unitName, 'dus');
    expect(controller.lines.single.conversionFactor, 12);
    expect(find.text('Kopi Sachet × 1 | stok kurang 2 pcs'), findsOneWidget);
  });

  testWidgets(
    'barcode tidak ditemukan memunculkan banner merah tanpa menutup',
    (WidgetTester tester) async {
      final now = DateTime.utc(2026, 12, 20, 10);
      final camera = _FakeCamera();
      final controller = await pumpScanScreen(
        tester,
        camera: camera,
        now: () => now,
      );

      camera.emit('TIDAK-ADA');
      await tester.pump();

      expect(find.text('Barcode tidak ditemukan'), findsOneWidget);
      final banner = tester.widget<Container>(
        find.byKey(const Key('continuous-scan-feedback')),
      );
      final bannerContext = tester.element(
        find.byKey(const Key('continuous-scan-feedback')),
      );
      expect(
        (banner.decoration! as BoxDecoration).color,
        Theme.of(bannerContext).colorScheme.error,
      );
      expect(find.byKey(const Key('continuous-scan-done')), findsOneWidget);
      expect(controller.lines, isEmpty);
    },
  );

  testWidgets('tombol Selesai menutup layar dan mempertahankan keranjang', (
    WidgetTester tester,
  ) async {
    final now = DateTime.utc(2026, 12, 20, 10);
    final camera = _FakeCamera();
    final controller = await pumpScanScreen(
      tester,
      camera: camera,
      now: () => now,
    );

    camera.emit('PCS-001');
    await tester.pump();
    await tester.tap(find.byKey(const Key('continuous-scan-done')));
    await tester.pumpAndSettle();

    expect(find.text('Scan Beruntun'), findsNothing);
    expect(camera.stopCount, 1);
    expect(controller.lines.single.qty, 1);
  });

  testWidgets('angka qty di keranjang ringkas bisa diketuk untuk diubah', (
    WidgetTester tester,
  ) async {
    final now = DateTime.utc(2026, 12, 20, 10);
    final camera = _FakeCamera();
    final controller = await pumpScanScreen(
      tester,
      camera: camera,
      now: () => now,
    );

    camera.emit('PCS-001');
    await tester.pump();
    await tester.tap(find.byKey(const Key('continuous-qty-0')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('line-qty-input')), '4');
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();

    expect(controller.lines.single.qty, 4);
    expect(
      tester.widget<Text>(find.byKey(const Key('continuous-scan-total'))).data,
      'Rp 20.000',
    );
  });

  testWidgets('tombol scan beruntun tampil di Android dan membuka layar', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final camera = _FakeCamera();

    await tester.pumpWidget(
      MaterialApp(
        home: PosScreen(
          session: setup.session,
          service: service,
          continuousScanCamera: camera,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pos-scan-continuous')), findsOneWidget);
    await tester.tap(find.byKey(const Key('pos-scan-continuous')));
    await tester.pumpAndSettle();

    expect(find.text('Scan Beruntun'), findsOneWidget);
    expect(find.byKey(const Key('fake-camera-preview')), findsOneWidget);
  });

  testWidgets('tombol scan beruntun tidak tampil di Windows', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    await tester.pumpWidget(
      MaterialApp(
        home: PosScreen(
          session: setup.session,
          service: service,
          continuousScanCamera: _FakeCamera(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pos-scan-continuous')), findsNothing);
  });
}
