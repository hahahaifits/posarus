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
  testWidgets('tombol Bagikan langsung membagikan PNG tanpa pratinjau', (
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
            receipt: _receipt(),
            imageData: _imageData(),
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

    expect(find.byKey(const Key('receipt-share')), findsOneWidget);
    expect(find.byKey(const Key('receipt-wa')), findsNothing);
    expect(find.byKey(const Key('receipt-image')), findsNothing);

    await tester.tap(find.byKey(const Key('receipt-share')));
    await tester.pumpAndSettle();

    expect(sharedBytes, png);
    expect(sharedFileName, startsWith('struk-AB12-261222-0001-'));
    expect(sharedFileName, endsWith('.png'));
    expect(sharedCaption, 'Struk AB12-261222-0001 - Warung Ari');
    expect(find.text('Gambar struk siap dibagikan.'), findsOneWidget);
  });

  testWidgets('gagal merender menampilkan pesan dan tidak membagikan', (
    WidgetTester tester,
  ) async {
    var shares = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReceiptDialog(
            receipt: _receipt(),
            imageData: _imageData(),
            renderImage: (_) async => throw Exception('boom'),
            shareImage:
                ({
                  required Uint8List pngBytes,
                  required String fileName,
                  required String caption,
                }) async {
                  shares++;
                  return const ReceiptImageShareResult(
                    shared: true,
                    message: 'Gambar struk siap dibagikan.',
                  );
                },
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('receipt-share')));
    await tester.pumpAndSettle();

    expect(shares, 0);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('receipt-feedback')))
          .data,
      contains('gagal dibuat'),
    );
  });

  testWidgets('Salin struk menyalin teks tanpa membuka lembar berbagi', (
    WidgetTester tester,
  ) async {
    String? copied;
    var shares = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReceiptDialog(
            receipt: _receipt(),
            imageData: _imageData(),
            copyText: (text) async => copied = text,
            shareImage:
                ({
                  required Uint8List pngBytes,
                  required String fileName,
                  required String caption,
                }) async {
                  shares++;
                  return const ReceiptImageShareResult(
                    shared: true,
                    message: 'Gambar struk siap dibagikan.',
                  );
                },
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('receipt-copy')));
    await tester.pumpAndSettle();

    expect(shares, 0);
    expect(copied, contains('Struk AB12-261222-0001'));
    expect(copied, contains('Total: Rp 10.000'));
    expect(find.text('Struk disalin ke papan klip.'), findsOneWidget);
  });
}
