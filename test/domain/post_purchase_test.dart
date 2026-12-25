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
      supplierName: 'Pemasok Uji',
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

  test('batch restok menyimpan satu dokumen pembelian per pemasok', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);
    final refId = ids.nextId();

    final first = postPurchase(
      db,
      PostPurchaseRequest(
        purchaseRefId: refId,
        supplierName: 'CV Sumber Rejeki',
        warehouseId: 'w1',
        staffId: 's1',
        note: 'kulakan mingguan',
        lines: const [
          PurchaseLineInput(
            productId: 'p1',
            productUnitId: 'u1',
            qty: 10,
            unitCost: 100,
          ),
          PurchaseLineInput(
            productId: 'p2',
            productUnitId: 'u2',
            qty: 2,
            unitCost: 500,
          ),
        ],
      ),
      clock: clock,
      ids: ids,
    );

    expect(first.totalAmount, 2000);
    final supplier = db
        .select('SELECT id, name FROM suppliers')
        .single;
    expect(supplier['name'], 'CV Sumber Rejeki');
    final purchase = db.select('SELECT * FROM purchases').single;
    expect(purchase['id'], refId);
    expect(purchase['supplier_id'], supplier['id']);
    expect(purchase['warehouse_id'], 'w1');
    expect(purchase['staff_id'], 's1');
    expect(purchase['business_date'], '2026-12-19');
    expect(purchase['total_amount'], 2000);
    expect(purchase['note'], 'kulakan mingguan');
    expect(purchase['source'], 'owner');
    final items = db
        .select(
          'SELECT line_no, product_id, qty, conversion_factor, qty_base, '
          'unit_cost, line_total FROM purchase_items ORDER BY line_no',
        )
        .toList();
    expect(items, hasLength(2));
    expect(items[0]['line_no'], 1);
    expect(items[0]['product_id'], 'p1');
    expect(items[0]['qty_base'], 10);
    expect(items[0]['line_total'], 1000);
    expect(items[1]['line_no'], 2);
    expect(items[1]['product_id'], 'p2');
    expect(items[1]['line_total'], 1000);

    final replay = postPurchase(
      db,
      PostPurchaseRequest(
        purchaseRefId: refId,
        supplierName: 'CV Sumber Rejeki',
        warehouseId: 'w1',
        staffId: 's1',
        note: 'kulakan mingguan',
        lines: const [
          PurchaseLineInput(
            productId: 'p1',
            productUnitId: 'u1',
            qty: 10,
            unitCost: 100,
          ),
          PurchaseLineInput(
            productId: 'p2',
            productUnitId: 'u2',
            qty: 2,
            unitCost: 500,
          ),
        ],
      ),
      clock: clock,
      ids: ids,
    );
    expect(replay.reusedExisting, isTrue);
    expect(replay.totalAmount, 2000);
    expect(db.select('SELECT COUNT(*) AS n FROM purchases').single['n'], 1);
    expect(db.select('SELECT COUNT(*) AS n FROM suppliers').single['n'], 1);
    expect(countMovements(db, refType: 'purchase', refId: refId), 2);

    expect(
      () => postPurchase(
        db,
        PostPurchaseRequest(
          purchaseRefId: refId,
          supplierName: 'Pemasok Lain',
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
      ),
      throwsA(isA<IdempotencyConflictException>()),
    );
    expect(db.select('SELECT COUNT(*) AS n FROM purchases').single['n'], 1);
    expect(db.select('SELECT COUNT(*) AS n FROM suppliers').single['n'], 1);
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
        supplierName: 'Pemasok Uji',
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
        supplierName: 'Pemasok Uji',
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
