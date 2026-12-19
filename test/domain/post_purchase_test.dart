import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/domain_errors.dart';
import 'package:kasir_app/domain/services/post_purchase.dart';
import 'package:kasir_app/domain/services/post_sale.dart';

import '_support.dart';

void main() {
  test('pembelian dari stok >= 0 menambah total bayar dan idempoten', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);
    final refId = ids.nextId();

    PostPurchaseRequest request(int qty) => PostPurchaseRequest(
      purchaseRefId: refId,
      warehouseId: 'w1',
      staffId: 's1',
      lines: [
        PurchaseLineInput(
          productId: 'p1',
          productUnitId: 'u1',
          qty: qty,
          unitCost: 100,
        ),
      ],
    );

    final first = postPurchase(db, request(10), clock: clock, ids: ids);
    expect(first.reusedExisting, isFalse);
    expect(first.totalAmount, 1000);
    expect(first.valueAdded, 1000);
    var product = productRow(db, 'p1');
    expect(product['stock_qty'], 10);
    expect(product['stock_value'], 1000);
    expect(product['last_cost'], 100);
    expect(product['cost_known'], 1);

    final replay = postPurchase(db, request(10), clock: clock, ids: ids);
    expect(replay.reusedExisting, isTrue);
    expect(replay.totalAmount, 1000);
    expect(replay.valueAdded, 1000);
    expect(countMovements(db, refType: 'purchase', refId: refId), 1);
    product = productRow(db, 'p1');
    expect(product['stock_qty'], 10);
    expect(product['stock_value'], 1000);

    expect(
      () => postPurchase(db, request(11), clock: clock, ids: ids),
      throwsA(isA<IdempotencyConflictException>()),
    );
    expect(countMovements(db, refType: 'purchase', refId: refId), 1);
    expect(productRow(db, 'p1')['stock_qty'], 10);
    expect(productRow(db, 'p1')['stock_value'], 1000);
  });

  test('pembelian saat stok negatif mengikuti aturan prorata', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);

    postSale(
      db,
      PostSaleRequest(
        transactionId: ids.nextId(),
        warehouseId: 'w1',
        staffId: 's2',
        paymentMethod: 'cash',
        paidAmount: 5000,
        lines: const [
          SaleLineInput(
            productId: 'p1',
            productUnitId: 'u1',
            qty: 5,
            unitPrice: 1000,
          ),
        ],
      ),
      clock: clock,
      ids: ids,
    );
    expect(productRow(db, 'p1')['stock_qty'], -5);
    expect(productRow(db, 'p1')['stock_value'], 0);

    final stillNegative = postPurchase(
      db,
      PostPurchaseRequest(
        purchaseRefId: ids.nextId(),
        warehouseId: 'w1',
        staffId: 's1',
        lines: const [
          PurchaseLineInput(
            productId: 'p1',
            productUnitId: 'u1',
            qty: 3,
            unitCost: 100,
          ),
        ],
      ),
      clock: clock,
      ids: ids,
    );
    expect(stillNegative.valueAdded, 0);
    expect(productRow(db, 'p1')['stock_qty'], -2);
    expect(productRow(db, 'p1')['stock_value'], 0);
    expect(productRow(db, 'p1')['last_cost'], 100);

    final crossing = postPurchase(
      db,
      PostPurchaseRequest(
        purchaseRefId: ids.nextId(),
        warehouseId: 'w1',
        staffId: 's1',
        lines: const [
          PurchaseLineInput(
            productId: 'p1',
            productUnitId: 'u1',
            qty: 10,
            unitCost: 100,
          ),
        ],
      ),
      clock: clock,
      ids: ids,
    );
    expect(crossing.valueAdded, 800);
    expect(productRow(db, 'p1')['stock_qty'], 8);
    expect(productRow(db, 'p1')['stock_value'], 800);
  });

  test('pembelian memakai snapshot conversion_factor satuan', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);

    final result = postPurchase(
      db,
      PostPurchaseRequest(
        purchaseRefId: ids.nextId(),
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
      ),
      clock: clock,
      ids: ids,
    );
    expect(result.totalAmount, 1200);
    expect(result.valueAdded, 1200);
    final product = productRow(db, 'p1');
    expect(product['stock_qty'], 12);
    expect(product['stock_value'], 1200);
    expect(product['last_cost'], 100);
    final movement = db
        .select(
          "SELECT qty_delta, value_delta FROM stock_movements WHERE movement_type = 'purchase'",
        )
        .single;
    expect(movement['qty_delta'], 12);
    expect(movement['value_delta'], 1200);
  });
}
