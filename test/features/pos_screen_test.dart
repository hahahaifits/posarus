import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/queries/product_queries.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/pos_service.dart';
import 'package:kasir_app/domain/services/product_service.dart';
import 'package:kasir_app/domain/services/staff_pin_service.dart';
import 'package:kasir_app/features/pos/pos_screen.dart';
import 'package:kasir_app/features/pos/receipt_image_share.dart';
import 'package:kasir_app/features/pos/receipt_text.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

class _FakePinPosService extends PosService {
  _FakePinPosService({required super.session});

  @override
  Future<StaffPinCheck> verifyAdminPin(String pin) async {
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

  setUp(() async {
    directory = createTestDirectory('posarus_pos_screen');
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
  });

  tearDown(() {
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    deleteTestDirectory(directory);
  });

  Future<void> pumpPos(
    WidgetTester tester, {
    PosService? service,
    ReceiptImageSharer? shareImage,
    TextCopier? copyText,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PosScreen(
          session: setup.session,
          service: service,
          renderImage: (_) async => Uint8List.fromList(const [1, 2, 3]),
          shareImage: shareImage,
          copyText: copyText,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> payOnce(WidgetTester tester) async {
    await tester.enterText(find.byKey(const Key('pos-scan')), '8991234567890');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('paid-amount')), '10000');
    await tester.pump();
    await tester.tap(find.byKey(const Key('pay-button')));
    await tester.pumpAndSettle();
  }

  testWidgets('scan barcode lalu bayar menampilkan struk dan riwayat', (
    WidgetTester tester,
  ) async {
    await pumpPos(tester);

    await tester.enterText(find.byKey(const Key('pos-scan')), '8991234567890');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('Kopi Sachet'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('pos-total'))).data,
      'Rp 5.000',
    );

    await tester.enterText(find.byKey(const Key('paid-amount')), '10000');
    await tester.pump();
    expect(find.textContaining('Kembalian: Rp 5.000'), findsOneWidget);

    await tester.tap(find.byKey(const Key('pay-button')));
    await tester.pumpAndSettle();

    expect(find.text('Struk Pembayaran'), findsOneWidget);
    expect(find.textContaining('Kembalian'), findsWidgets);
    await tester.tap(find.text('Selesai'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('pos-history')));
    await tester.pumpAndSettle();
    expect(find.text('Void'), findsOneWidget);
  });

  testWidgets('uang kurang ditolak di layar kasir', (
    WidgetTester tester,
  ) async {
    await pumpPos(tester);

    await tester.enterText(find.byKey(const Key('pos-scan')), '8991234567890');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('paid-amount')), '1000');
    await tester.pump();
    await tester.tap(find.byKey(const Key('pay-button')));
    await tester.pump();

    expect(find.textContaining('kurang dari total'), findsOneWidget);
    expect(find.text('Struk Pembayaran'), findsNothing);
  });

  testWidgets('struk dibagikan sebagai gambar lalu teksnya bisa disalin', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1400);
    addTearDown(tester.view.reset);
    Uint8List? sharedBytes;
    String? sharedCaption;
    String? copied;
    await pumpPos(
      tester,
      shareImage:
          ({
            required Uint8List pngBytes,
            required String fileName,
            required String caption,
          }) async {
            sharedBytes = pngBytes;
            sharedCaption = caption;
            return const ReceiptImageShareResult(
              shared: true,
              message: 'Gambar struk siap dibagikan.',
            );
          },
      copyText: (text) async {
        copied = text;
      },
    );
    await payOnce(tester);
    expect(find.text('Struk Pembayaran'), findsOneWidget);
    expect(find.byKey(const Key('receipt-wa')), findsNothing);
    expect(find.byKey(const Key('receipt-image')), findsNothing);

    await tester.tap(find.byKey(const Key('receipt-share')));
    await tester.pumpAndSettle();

    expect(sharedBytes, isNotNull);
    expect(sharedCaption, contains('Struk'));
    expect(copied, isNull);
    expect(find.text('Gambar struk siap dibagikan.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('receipt-copy')));
    await tester.pumpAndSettle();
    expect(copied, contains('Kopi Sachet'));
    expect(copied, contains('Total: Rp 5.000'));
    expect(find.text('Struk disalin ke papan klip.'), findsOneWidget);
  });

  testWidgets('gagal berbagi gambar menyarankan salin struk', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1400);
    addTearDown(tester.view.reset);
    String? copied;
    await pumpPos(
      tester,
      shareImage:
          ({
            required Uint8List pngBytes,
            required String fileName,
            required String caption,
          }) async => const ReceiptImageShareResult(
            shared: false,
            message: 'Aplikasi berbagi tidak dapat dibuka di perangkat ini.',
          ),
      copyText: (text) async {
        copied = text;
      },
    );
    await payOnce(tester);

    await tester.tap(find.byKey(const Key('receipt-share')));
    await tester.pumpAndSettle();

    expect(
      find.text('Aplikasi berbagi tidak dapat dibuka di perangkat ini.'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('receipt-copy')));
    await tester.pumpAndSettle();
    expect(copied, contains('Total: Rp 5.000'));
  });

  testWidgets('void dari riwayat meminta alasan dan PIN admin', (
    WidgetTester tester,
  ) async {
    final service = _FakePinPosService(session: setup.session);
    await pumpPos(tester, service: service);

    await tester.enterText(find.byKey(const Key('pos-scan')), '8991234567890');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('paid-amount')), '5000');
    await tester.pump();
    await tester.tap(find.byKey(const Key('pay-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selesai'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('pos-history')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Void'));
    await tester.pumpAndSettle();
    expect(find.text('Alasan void'), findsOneWidget);
    await tester.tap(find.text('Lanjut'));
    await tester.pumpAndSettle();
    expect(find.textContaining('PIN Pemilik'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '1234');
    await tester.tap(find.text('Setujui'));
    await tester.pumpAndSettle();

    expect(find.text('Void'), findsOneWidget);
    expect(
      ProductService(session: setup.session).findProduct(product.id)?.stockQty,
      10,
    );
  });

  testWidgets('layout kasir tidak overflow saat keyboard aktif dan ada saran', (
    WidgetTester tester,
  ) async {
    // Layar sempit + keyboard terbuka: dulu panel pembayaran menabrak batas
    // bawah (BOTTOM OVERFLOWED). Sekarang daftar produk yang menggulir.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 720);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.reset);

    await pumpPos(tester);

    await tester.enterText(find.byKey(const Key('pos-scan')), 'Kopi');
    await tester.pumpAndSettle();
    expect(find.text('Kopi Sachet'), findsOneWidget);

    await tester.tap(find.text('Kopi Sachet'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pos-scan')), findsOneWidget);
    expect(find.byKey(const Key('pay-button')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ketuk qty lalu isi 25 memperbarui subtotal', (
    WidgetTester tester,
  ) async {
    await pumpPos(tester);
    await tester.enterText(find.byKey(const Key('pos-scan')), '8991234567890');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('qty-value-0')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('line-qty-input')), '25');
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();

    expect(find.text('25'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('pos-total'))).data,
      'Rp 125.000',
    );
  });

  testWidgets('qty 0 menghapus baris keranjang', (WidgetTester tester) async {
    await pumpPos(tester);
    await tester.enterText(find.byKey(const Key('pos-scan')), '8991234567890');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('qty-value-0')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('line-qty-input')), '0');
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();

    expect(find.text('Kopi Sachet'), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const Key('pos-total'))).data,
      'Rp 0',
    );
  });

  testWidgets('qty di atas batas dijepit ke 999999', (
    WidgetTester tester,
  ) async {
    await pumpPos(tester);
    await tester.enterText(find.byKey(const Key('pos-scan')), '8991234567890');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('qty-value-0')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('line-qty-input')), '1000000');
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();

    expect(find.text('999999'), findsOneWidget);
    expect(find.textContaining('maksimal 999999'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('pos-total'))).data,
      'Rp 4.999.995.000',
    );
  });

  testWidgets('input qty hanya menerima angka', (WidgetTester tester) async {
    await pumpPos(tester);
    await tester.enterText(find.byKey(const Key('pos-scan')), '8991234567890');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('qty-value-0')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('line-qty-input')), '1a2');
    await tester.pump();
    final editable = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const Key('line-qty-input')),
        matching: find.byType(EditableText),
      ),
    );
    expect(editable.controller.text, '12');
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();

    expect(find.text('12'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('pos-total'))).data,
      'Rp 60.000',
    );
  });

  testWidgets('barcode satuan ditambahkan otomatis tanpa menekan Enter', (
    WidgetTester tester,
  ) async {
    await pumpPos(tester);

    await tester.enterText(find.byKey(const Key('pos-scan')), '8991234567890');
    await tester.pump(kPosScanAutoAddDelay + const Duration(milliseconds: 60));
    await tester.pumpAndSettle();

    expect(
      tester.widget<Text>(find.byKey(const Key('pos-total'))).data,
      'Rp 5.000',
    );
    expect(
      tester
          .widget<EditableText>(
            find.descendant(
              of: find.byKey(const Key('pos-scan')),
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text,
      isEmpty,
    );
  });

  testWidgets('Enter susulan setelah auto-add tidak menambah qty dua kali', (
    WidgetTester tester,
  ) async {
    await pumpPos(tester);

    await tester.enterText(find.byKey(const Key('pos-scan')), '8991234567890');
    await tester.pump(kPosScanAutoAddDelay + const Duration(milliseconds: 60));
    await tester.pumpAndSettle();

    // Scanner USB yang mengirim Enter setelah barcode mengetik seluruh kode.
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(
      tester.widget<Text>(find.byKey(const Key('pos-total'))).data,
      'Rp 5.000',
    );
  });

  testWidgets('mengetik nama produk tidak menambahkan otomatis', (
    WidgetTester tester,
  ) async {
    await pumpPos(tester);

    await tester.enterText(find.byKey(const Key('pos-scan')), 'Kopi');
    await tester.pump(kPosScanAutoAddDelay + const Duration(milliseconds: 60));
    await tester.pumpAndSettle();

    // Saran tampil, tetapi keranjang tetap kosong sampai kasir memilih.
    expect(find.text('Kopi Sachet'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('pos-total'))).data,
      'Rp 0',
    );
  });

  testWidgets('desktop menampilkan dua panel tanpa overflow', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.reset);

    await pumpPos(tester);

    expect(find.byKey(const Key('pos-scan')), findsOneWidget);
    expect(find.byKey(const Key('pay-button')), findsOneWidget);
    // Panel pembayaran berada di kanan area scan/keranjang.
    final scanX = tester.getTopLeft(find.byKey(const Key('pos-scan'))).dx;
    final payX = tester.getTopLeft(find.byKey(const Key('pay-button'))).dx;
    expect(payX, greaterThan(scanX));
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop: fokus kembali ke scan setelah struk ditutup', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.reset);

    EditableText scanField() => tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const Key('pos-scan')),
        matching: find.byType(EditableText),
      ),
    );

    await pumpPos(tester);
    expect(scanField().focusNode.hasFocus, isTrue);

    await tester.enterText(find.byKey(const Key('pos-scan')), '8991234567890');
    await tester.pump(kPosScanAutoAddDelay + const Duration(milliseconds: 60));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('paid-amount')), '5000');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(find.text('Struk Pembayaran'), findsOneWidget);
    await tester.tap(find.text('Selesai'));
    await tester.pumpAndSettle();

    expect(find.text('Struk Pembayaran'), findsNothing);
    expect(scanField().focusNode.hasFocus, isTrue);
  });

  testWidgets('QRIS dan transfer tercatat sebagai pembayaran non-tunai', (
    WidgetTester tester,
  ) async {
    await pumpPos(tester);
    await tester.enterText(find.byKey(const Key('pos-scan')), '8991234567890');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pos-method-qris')), findsOneWidget);
    expect(find.byKey(const Key('pos-method-transfer')), findsOneWidget);

    await tester.tap(find.byKey(const Key('pos-method-qris')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('paid-amount')), findsNothing);
    expect(find.byKey(const Key('pos-noncash-note')), findsOneWidget);

    await tester.tap(find.byKey(const Key('pay-button')));
    await tester.pumpAndSettle();
    expect(find.text('Struk Pembayaran'), findsOneWidget);
    await tester.tap(find.text('Selesai'));
    await tester.pumpAndSettle();

    final row = setup.session.database.select(
      'SELECT payment_method, total_amount, paid_amount, change_amount '
      'FROM transactions ORDER BY created_at DESC LIMIT 1',
    ).single;
    expect(row['payment_method'], 'qris');
    expect(row['total_amount'], 5000);
    expect(row['paid_amount'], 5000);
    expect(row['change_amount'], 0);

    await tester.enterText(find.byKey(const Key('pos-scan')), '8991234567890');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pos-method-transfer')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pay-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selesai'));
    await tester.pumpAndSettle();

    final transfer = setup.session.database.select(
      'SELECT payment_method, paid_amount, change_amount FROM transactions '
      'ORDER BY created_at DESC LIMIT 1',
    ).single;
    expect(transfer['payment_method'], 'transfer');
    expect(transfer['paid_amount'], 5000);
    expect(transfer['change_amount'], 0);
  });

  testWidgets('Kasir Android hanya menampilkan satu tombol kamera scan', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await pumpPos(tester);

    final cameraButton = find.byKey(const Key('pos-scan-camera'));
    expect(cameraButton, findsOneWidget);
    expect(tester.widget<IconButton>(cameraButton).tooltip, 'Scan barcode');
    expect(find.byKey(const Key('pos-scan-continuous')), findsNothing);
  });
}
