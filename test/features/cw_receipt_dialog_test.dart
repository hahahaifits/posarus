import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/features/cw/cw_receipt_dialog.dart';
import 'package:kasir_app/features/pos/receipt_image.dart';
import 'package:kasir_app/features/pos/receipt_image_share.dart';
import 'package:material_ui/material_ui.dart';

ReceiptImageData _data() => ReceiptImageData(
  invoiceNumber: 'KSR1-261223-0001',
  cashierName: 'Siti',
  lines: const [
    ReceiptImageLine(
      productName: 'Indomie Goreng',
      unitName: 'pcs',
      qty: 1,
      unitPrice: 3500,
      lineTotal: 3500,
    ),
  ],
  totalAmount: 3500,
  paidAmount: 10000,
  changeAmount: 6500,
);

void main() {
  testWidgets('bagikan merender PNG lalu membuka lembar berbagi', (
    WidgetTester tester,
  ) async {
    Uint8List? sharedBytes;
    String? sharedCaption;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CwReceiptDialog(
            data: _data(),
            caption: 'Struk KSR1-261223-0001',
            renderImage: (_) async => Uint8List.fromList(const [1, 2, 3]),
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
          ),
        ),
      ),
    );

    expect(find.text('Invoice: KSR1-261223-0001'), findsOneWidget);
    expect(find.text('Total: Rp 3.500'), findsOneWidget);
    expect(find.text('Kembalian: Rp 6.500'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cw-pos-receipt-share')));
    await tester.pumpAndSettle();

    expect(sharedBytes, isNotNull);
    expect(sharedCaption, 'Struk KSR1-261223-0001');
    expect(find.text('Gambar struk siap dibagikan.'), findsOneWidget);
  });

  testWidgets('gagal merender menampilkan pesan kesalahan', (
    WidgetTester tester,
  ) async {
    var shares = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CwReceiptDialog(
            data: _data(),
            caption: 'Struk KSR1-261223-0001',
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

    await tester.tap(find.byKey(const Key('cw-pos-receipt-share')));
    await tester.pumpAndSettle();

    expect(shares, 0);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('cw-pos-receipt-feedback')))
          .data,
      contains('gagal dibuat'),
    );
  });

  testWidgets('berbagi dibatalkan tidak diberi warna kesalahan', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CwReceiptDialog(
            data: _data(),
            caption: 'Struk KSR1-261223-0001',
            renderImage: (_) async => Uint8List.fromList(const [1, 2, 3]),
            shareImage:
                ({
                  required Uint8List pngBytes,
                  required String fileName,
                  required String caption,
                }) async => const ReceiptImageShareResult(
                  shared: false,
                  cancelled: true,
                  message: 'Berbagi struk dibatalkan.',
                ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('cw-pos-receipt-share')));
    await tester.pumpAndSettle();

    final theme = Theme.of(tester.element(find.byType(CwReceiptDialog)));
    expect(
      tester
          .widget<Text>(find.byKey(const Key('cw-pos-receipt-feedback')))
          .style
          ?.color,
      isNot(theme.colorScheme.error),
    );
  });
}
