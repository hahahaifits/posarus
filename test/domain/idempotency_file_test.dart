import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/domain_errors.dart';
import 'package:kasir_app/domain/services/post_adjustment.dart';
import 'package:kasir_app/domain/services/post_purchase.dart';
import 'package:kasir_app/domain/services/post_sale.dart';
import 'package:sqlite3/sqlite3.dart';

import '_support.dart';

void main() {
  test('replay penjualan lintas koneksi, buka ulang, dan stok gudang', () {
    final directory = Directory.systemTemp.createTempSync('kasir_sale_');
    final path = '${directory.path}${Platform.pathSeparator}pos.db';
    Database? first;
    Database? second;
    Database? third;
    addTearDown(() {
      for (final db in [first, second, third]) {
        try {
          db?.close();
        } on Object {
          continue;
        }
      }
      directory.deleteSync(recursive: true);
    });

    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);
    first = openDomainFileDb(path);
    seedDomain(first);
    postOpeningStock(
      first,
      PostOpeningRequest(
        openingRefId: ids.nextId(),
        warehouseId: 'w1',
        productId: 'p1',
        qty: 10,
        totalValue: 1000,
        createdBy: 's1',
      ),
      clock: clock,
      ids: ids,
    );
    final request = PostSaleRequest(
      transactionId: ids.nextId(),
      warehouseId: 'w2',
      staffId: 's2',
      paymentMethod: 'cash',
      paidAmount: 1000,
      lines: const [
        SaleLineInput(
          productId: 'p1',
          productUnitId: 'u1',
          qty: 1,
          unitPrice: 1000,
        ),
      ],
    );
    final sale = postSale(first, request, clock: clock, ids: ids);
    expect(sale.stockShortage, isTrue);

    second = openDomainFileDb(path);
    final replay = postSale(second, request, clock: clock, ids: ids);
    expect(replay.reusedExisting, isTrue);
    expect(replay.stockShortage, isTrue);
    expect(replay.invoiceNumber, sale.invoiceNumber);
    expect(countMovements(second, movementType: 'sale'), 1);

    first.close();
    first = null;
    second.close();
    second = null;

    third = openDomainFileDb(path);
    final reopened = postSale(third, request, clock: clock, ids: ids);
    expect(reopened.reusedExisting, isTrue);
    expect(reopened.stockShortage, isTrue);
    expect(countMovements(third, movementType: 'sale'), 1);

    expect(
      () => postSale(
        third!,
        PostSaleRequest(
          transactionId: ids.nextId(),
          warehouseId: 'w2',
          staffId: 's2',
          paymentMethod: 'cash',
          paidAmount: 1000,
          rejectIfInsufficientStock: true,
          lines: const [
            SaleLineInput(
              productId: 'p1',
              productUnitId: 'u1',
              qty: 1,
              unitPrice: 1000,
            ),
          ],
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<InsufficientStockException>()),
    );
    expect(countRows(third, 'transactions'), 1);
  });

  test('pembelian replay aman saat faktor berubah dan unit terkunci riwayat', () {
    final directory = Directory.systemTemp.createTempSync('kasir_purchase_');
    final path = '${directory.path}${Platform.pathSeparator}pos.db';
    Database? first;
    Database? second;
    Database? third;
    addTearDown(() {
      for (final db in [first, second, third]) {
        try {
          db?.close();
        } on Object {
          continue;
        }
      }
      directory.deleteSync(recursive: true);
    });

    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);
    final purchaseRef = ids.nextId();
    first = openDomainFileDb(path);
    seedDomain(first);
    final request = PostPurchaseRequest(
      purchaseRefId: purchaseRef,
      supplierName: 'Pemasok Uji',
      warehouseId: 'w1',
      staffId: 's1',
      lines: const [
        PurchaseLineInput(
          productId: 'p1',
          productUnitId: 'u1b',
          qty: 1,
          unitCost: 1200,
        ),
      ],
    );
    final purchase = postPurchase(first, request, clock: clock, ids: ids);
    expect(purchase.totalAmount, 1200);
    expect(productRow(first, 'p1')['stock_qty'], 12);
    expect(productRow(first, 'p1')['stock_value'], 1200);

    second = openDomainFileDb(path);
    second.execute(
      "UPDATE product_units SET conversion_factor = 24 WHERE id = 'u1b'",
    );
    final replay = postPurchase(second, request, clock: clock, ids: ids);
    expect(replay.reusedExisting, isTrue);
    expect(replay.totalAmount, 1200);
    expect(replay.valueAdded, 1200);
    expect(productRow(second, 'p1')['stock_qty'], 12);

    // `purchase_items` menyimpan referensi satuan, jadi satuan yang sudah
    // dipakai di dokumen pembelian tidak boleh dihapus (RESTRICT).
    expect(
      () => second!.execute("DELETE FROM product_units WHERE id = 'u1b'"),
      throwsA(isA<SqliteException>()),
    );
    final replayWithoutUnit = postPurchase(
      second,
      request,
      clock: clock,
      ids: ids,
    );
    expect(replayWithoutUnit.reusedExisting, isTrue);
    expect(countMovements(second, refType: 'purchase', refId: purchaseRef), 1);

    expect(
      () => postPurchase(
        second!,
        PostPurchaseRequest(
          purchaseRefId: purchaseRef,
          supplierName: 'Pemasok Uji',
          warehouseId: 'w1',
          staffId: 's2',
          lines: const [
            PurchaseLineInput(
              productId: 'p1',
              productUnitId: 'u1b',
              qty: 1,
              unitCost: 1200,
            ),
          ],
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<IdempotencyConflictException>()),
    );

    first.close();
    first = null;
    second.close();
    second = null;

    third = openDomainFileDb(path);
    final reopened = postPurchase(third, request, clock: clock, ids: ids);
    expect(reopened.reusedExisting, isTrue);
    expect(reopened.valueAdded, 1200);
    expect(productRow(third, 'p1')['stock_qty'], 12);
  });
}
