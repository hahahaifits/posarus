import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/core/utils/id_gen.dart';
import 'package:kasir_app/domain/services/domain_errors.dart';
import 'package:kasir_app/domain/services/post_adjustment.dart';
import 'package:kasir_app/domain/services/post_sale.dart';
import 'package:sqlite3/sqlite3.dart';

import '_support.dart';

void _makeNegativeStock(Database db, Clock clock, UuidV7Generator ids) {
  postSale(
    db,
    PostSaleRequest(
      transactionId: ids.nextId(),
      warehouseId: 'w1',
      staffId: 's2',
      paymentMethod: 'cash',
      paidAmount: 0,
      lines: const [
        SaleLineInput(
          productId: 'p1',
          productUnitId: 'u1',
          qty: 5,
          unitPrice: 0,
        ),
      ],
    ),
    clock: clock,
    ids: ids,
  );
}

void main() {
  test('opening membuat stok awal, last_cost, dan cost_known', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);

    final result = postOpeningStock(
      db,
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
    expect(result.qtyDelta, 10);
    expect(result.valueDelta, 1000);
    expect(result.stockQty, 10);
    expect(result.stockValue, 1000);
    final product = productRow(db, 'p1');
    expect(product['last_cost'], 100);
    expect(product['cost_known'], 1);
    expect(
      db
          .select("SELECT movement_type, ref_type FROM stock_movements")
          .single['movement_type'],
      'opening',
    );
  });

  test('adjustment negatif mengurangi nilai proporsional', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);

    postOpeningStock(
      db,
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
    final result = postAdjustment(
      db,
      PostAdjustmentRequest(
        adjustmentRefId: ids.nextId(),
        warehouseId: 'w1',
        productId: 'p1',
        qtyDelta: -3,
        createdBy: 's1',
        note: 'rusak',
      ),
      clock: clock,
      ids: ids,
    );
    expect(result.valueDelta, -300);
    expect(result.stockQty, 7);
    expect(result.stockValue, 700);
  });

  test('adjustment negatif melewati nol memotong seluruh nilai', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);

    postOpeningStock(
      db,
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
    final result = postAdjustment(
      db,
      PostAdjustmentRequest(
        adjustmentRefId: ids.nextId(),
        warehouseId: 'w1',
        productId: 'p1',
        qtyDelta: -10,
        createdBy: 's1',
      ),
      clock: clock,
      ids: ids,
    );
    expect(result.valueDelta, -1000);
    expect(result.stockQty, 0);
    expect(result.stockValue, 0);
    expect(productRow(db, 'p1')['stock_value'], 0);
  });

  test('adjustment positif dengan/ tanpa unitCost', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);

    postOpeningStock(
      db,
      PostOpeningRequest(
        openingRefId: ids.nextId(),
        warehouseId: 'w1',
        productId: 'p1',
        qty: 1,
        totalValue: 100,
        createdBy: 's1',
      ),
      clock: clock,
      ids: ids,
    );
    final withCost = postAdjustment(
      db,
      PostAdjustmentRequest(
        adjustmentRefId: ids.nextId(),
        warehouseId: 'w1',
        productId: 'p1',
        qtyDelta: 5,
        createdBy: 's1',
        unitCost: 50,
      ),
      clock: clock,
      ids: ids,
    );
    expect(withCost.valueDelta, 250);
    expect(withCost.stockQty, 6);
    expect(withCost.stockValue, 350);
    expect(productRow(db, 'p1')['last_cost'], 50);
    expect(productRow(db, 'p1')['cost_known'], 1);

    final withoutCost = postAdjustment(
      db,
      PostAdjustmentRequest(
        adjustmentRefId: ids.nextId(),
        warehouseId: 'w1',
        productId: 'p1',
        qtyDelta: 2,
        createdBy: 's1',
      ),
      clock: clock,
      ids: ids,
    );
    expect(withoutCost.valueDelta, 0);
    expect(withoutCost.stockQty, 8);
    expect(withoutCost.stockValue, 350);
    expect(productRow(db, 'p1')['last_cost'], 50);
  });

  test('adjustment 10 -> -2 memotong seluruh nilai', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);
    postOpeningStock(
      db,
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

    final result = postAdjustment(
      db,
      PostAdjustmentRequest(
        adjustmentRefId: ids.nextId(),
        warehouseId: 'w1',
        productId: 'p1',
        qtyDelta: -12,
        createdBy: 's1',
      ),
      clock: clock,
      ids: ids,
    );
    expect(result.qtyDelta, -12);
    expect(result.valueDelta, -1000);
    expect(result.stockQty, -2);
    expect(result.stockValue, 0);
    expect(productRow(db, 'p1')['stock_value'], 0);
  });

  test('adjustment -5 + 3 @ 100 bernilai 0', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);
    _makeNegativeStock(db, clock, ids);

    final result = postAdjustment(
      db,
      PostAdjustmentRequest(
        adjustmentRefId: ids.nextId(),
        warehouseId: 'w1',
        productId: 'p1',
        qtyDelta: 3,
        unitCost: 100,
        createdBy: 's1',
      ),
      clock: clock,
      ids: ids,
    );
    expect(result.stockQty, -2);
    expect(result.valueDelta, 0);
    expect(result.stockValue, 0);
  });

  test('adjustment -5 + 5 @ 100 bernilai 0', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);
    _makeNegativeStock(db, clock, ids);

    final result = postAdjustment(
      db,
      PostAdjustmentRequest(
        adjustmentRefId: ids.nextId(),
        warehouseId: 'w1',
        productId: 'p1',
        qtyDelta: 5,
        unitCost: 100,
        createdBy: 's1',
      ),
      clock: clock,
      ids: ids,
    );
    expect(result.stockQty, 0);
    expect(result.valueDelta, 0);
    expect(result.stockValue, 0);
  });

  test('adjustment -5 + 8 @ 100 bernilai 300', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);
    _makeNegativeStock(db, clock, ids);

    final result = postAdjustment(
      db,
      PostAdjustmentRequest(
        adjustmentRefId: ids.nextId(),
        warehouseId: 'w1',
        productId: 'p1',
        qtyDelta: 8,
        unitCost: 100,
        createdBy: 's1',
      ),
      clock: clock,
      ids: ids,
    );
    expect(result.stockQty, 3);
    expect(result.valueDelta, 300);
    expect(result.stockValue, 300);
    expect(productRow(db, 'p1')['last_cost'], 100);
    expect(productRow(db, 'p1')['cost_known'], 1);
  });

  test('opening -5 + 3 @ 100 bernilai 0', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);
    _makeNegativeStock(db, clock, ids);

    final result = postOpeningStock(
      db,
      PostOpeningRequest(
        openingRefId: ids.nextId(),
        warehouseId: 'w1',
        productId: 'p1',
        qty: 3,
        totalValue: 300,
        createdBy: 's1',
      ),
      clock: clock,
      ids: ids,
    );
    expect(result.stockQty, -2);
    expect(result.valueDelta, 0);
    expect(result.stockValue, 0);
  });

  test('opening -5 + 5 @ 100 bernilai 0', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);
    _makeNegativeStock(db, clock, ids);

    final result = postOpeningStock(
      db,
      PostOpeningRequest(
        openingRefId: ids.nextId(),
        warehouseId: 'w1',
        productId: 'p1',
        qty: 5,
        totalValue: 500,
        createdBy: 's1',
      ),
      clock: clock,
      ids: ids,
    );
    expect(result.stockQty, 0);
    expect(result.valueDelta, 0);
    expect(result.stockValue, 0);
  });

  test('opening -5 + 8 @ 100 bernilai 300', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);
    _makeNegativeStock(db, clock, ids);

    final result = postOpeningStock(
      db,
      PostOpeningRequest(
        openingRefId: ids.nextId(),
        warehouseId: 'w1',
        productId: 'p1',
        qty: 8,
        totalValue: 800,
        createdBy: 's1',
      ),
      clock: clock,
      ids: ids,
    );
    expect(result.stockQty, 3);
    expect(result.valueDelta, 300);
    expect(result.stockValue, 300);
    expect(productRow(db, 'p1')['last_cost'], 100);
  });

  test('opening totalValue 0 mempertahankan cost_known 0', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);

    final result = postOpeningStock(
      db,
      PostOpeningRequest(
        openingRefId: ids.nextId(),
        warehouseId: 'w1',
        productId: 'p1',
        qty: 5,
        totalValue: 0,
        createdBy: 's1',
      ),
      clock: clock,
      ids: ids,
    );
    expect(result.stockQty, 5);
    expect(result.valueDelta, 0);
    expect(result.stockValue, 0);
    expect(productRow(db, 'p1')['cost_known'], 0);
    expect(productRow(db, 'p1')['last_cost'], 0);
  });

  test('adjustment dan opening idempoten per ref', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);

    final openingRef = ids.nextId();
    final opening = PostOpeningRequest(
      openingRefId: openingRef,
      warehouseId: 'w1',
      productId: 'p1',
      qty: 10,
      totalValue: 1000,
      createdBy: 's1',
    );
    final firstOpening = postOpeningStock(db, opening, clock: clock, ids: ids);
    final replayOpening = postOpeningStock(db, opening, clock: clock, ids: ids);
    expect(replayOpening.valueDelta, firstOpening.valueDelta);
    expect(countMovements(db, refType: 'opening', refId: openingRef), 1);

    final adjustmentRef = ids.nextId();
    final adjustment = PostAdjustmentRequest(
      adjustmentRefId: adjustmentRef,
      warehouseId: 'w1',
      productId: 'p1',
      qtyDelta: 2,
      unitCost: 50,
      createdBy: 's1',
    );
    final firstAdjustment = postAdjustment(
      db,
      adjustment,
      clock: clock,
      ids: ids,
    );
    final replayAdjustment = postAdjustment(
      db,
      adjustment,
      clock: clock,
      ids: ids,
    );
    expect(replayAdjustment.valueDelta, firstAdjustment.valueDelta);
    expect(countMovements(db, refType: 'adjustment', refId: adjustmentRef), 1);

    expect(
      () => postOpeningStock(
        db,
        PostOpeningRequest(
          openingRefId: openingRef,
          warehouseId: 'w1',
          productId: 'p1',
          qty: 11,
          totalValue: 1100,
          createdBy: 's1',
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<IdempotencyConflictException>()),
    );
    expect(
      () => postAdjustment(
        db,
        PostAdjustmentRequest(
          adjustmentRefId: adjustmentRef,
          warehouseId: 'w1',
          productId: 'p1',
          qtyDelta: 3,
          unitCost: 50,
          createdBy: 's1',
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<IdempotencyConflictException>()),
    );
  });

  test('validasi adjustment dan opening', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);

    expect(
      () => postAdjustment(
        db,
        PostAdjustmentRequest(
          adjustmentRefId: ids.nextId(),
          warehouseId: 'w1',
          productId: 'p1',
          qtyDelta: 0,
          createdBy: 's1',
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    expect(
      () => postAdjustment(
        db,
        PostAdjustmentRequest(
          adjustmentRefId: ids.nextId(),
          warehouseId: 'w1',
          productId: 'p1',
          qtyDelta: -1,
          createdBy: 's1',
          unitCost: 10,
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    expect(
      () => postAdjustment(
        db,
        PostAdjustmentRequest(
          adjustmentRefId: 'bukan-uuid',
          warehouseId: 'w1',
          productId: 'p1',
          qtyDelta: 1,
          createdBy: 's1',
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    expect(
      () => postOpeningStock(
        db,
        PostOpeningRequest(
          openingRefId: ids.nextId(),
          warehouseId: 'w1',
          productId: 'p1',
          qty: 0,
          totalValue: 0,
          createdBy: 's1',
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    expect(
      () => postOpeningStock(
        db,
        PostOpeningRequest(
          openingRefId: ids.nextId(),
          warehouseId: 'w1',
          productId: 'p1',
          qty: 1,
          totalValue: -1,
          createdBy: 's1',
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<DomainValidationException>()),
    );
  });
}
