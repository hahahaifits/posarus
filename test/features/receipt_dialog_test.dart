import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/features/pos/pos_controller.dart';
import 'package:kasir_app/features/pos/receipt_dialog.dart';
import 'package:kasir_app/features/pos/receipt_image.dart';
import 'package:kasir_app/features/pos/receipt_image_share.dart';
import 'package:material_ui/material_ui.dart';

PosReceipt _receipt() => PosReceipt(
  transactionId: '01900000-0000-7000-8000-000000000002',
  invoiceNumber: 'AB12-261222-0001',
  lines: const [
    PosReceiptLine(
      productName: 'Kopi Sachet',
      unitName: 'pcs',
      qty: 2,
      unitPrice: 5000,
      lineTotal: 10000,
    ),
  ],
  totalAmount: 10000,
  paidAmount: 20000,
  changeAmount: 10000,
  stockShortage: false,
);

ReceiptImageData _imageData() => ReceiptImageData(
  storeName: 'Warung Ari',
  invoiceNumber: 'AB12-261222-0001',
  lines: const [
    ReceiptImageLine(
      productName: 'Kopi Sachet',
      unitName: 'pcs',
      qty: 2,
      unitPrice: 5000,
      lineTotal: 10000,
    ),
  ],
  totalAmount: 10000,
  paidAmount: 20000,
  changeAmount: 10000,
);

void main() {
  testWidgets('tombol Gambar membuka pratinjau dan membagikan PNG', (
    WidgetTester tester,
  ) async {
    final png = await tester.runAsync(() => renderReceiptPng(_imageData()));
    expect(png, isNotNull);

    Uint8List? sharedBytes;
    String? sharedFileName;
    String? sharedCaption;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReceiptDialog(
            storeName: 'Warung Ari',
            cashierName: 'Siti',
            receipt: _receipt(),
            renderImage: (_) async => png!,
            shareImage:
                ({
                  required Uint8List pngBytes,
                  required String fileName,
                  required String caption,
                }) async {
                  sharedBytes = pngBytes;
                  sharedFileName = fileName;
                  sharedCaption = caption;
                  return const ReceiptImageShareResult(
                    shared: true,
                    message: 'Gambar struk siap dibagikan.',
                  );
                },
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('receipt-image')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('receipt-image-preview')), findsOneWidget);
    expect(find.byKey(const Key('receipt-image-preview-png')), findsOneWidget);
    expect(find.textContaining('Periksa gambar'), findsOneWidget);

    await tester.tap(find.byKey(const Key('receipt-image-share')));
    await tester.pumpAndSettle();

    expect(sharedBytes, png);
    expect(sharedFileName, startsWith('struk-AB12-261222-0001-'));
    expect(sharedFileName, endsWith('.png'));
    expect(sharedCaption, 'Struk AB12-261222-0001 - Warung Ari');
    expect(find.text('Gambar struk siap dibagikan.'), findsOneWidget);
  });

  testWidgets('gagal merender menampilkan pesan tanpa tombol bagikan', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReceiptDialog(
            storeName: 'Warung Ari',
            receipt: _receipt(),
            renderImage: (_) async => throw Exception('boom'),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('receipt-image')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('receipt-image-error')), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('receipt-image-share')))
          .onPressed,
      isNull,
    );
  });
}
