import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/domain_errors.dart';
import 'package:kasir_app/domain/services/post_adjustment.dart';
import 'package:kasir_app/domain/services/post_sale.dart';
import 'package:kasir_app/domain/services/post_void.dart';

import '_support.dart';

void main() {
  test('void wajib admin aktif dan alasan non-kosong', () {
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
        qty: 5,
        totalValue: 500,
        createdBy: 's1',
      ),
      clock: clock,
      ids: ids,
    );
    final transactionId = ids.nextId();
    postSale(
      db,
      PostSaleRequest(
        transactionId: transactionId,
        warehouseId: 'w1',
        staffId: 's2',
        paymentMethod: 'cash',
        paidAmount: 2000,
        lines: const [
          SaleLineInput(
            productId: 'p1',
            productUnitId: 'u1',
            qty: 2,
            unitPrice: 1000,
          ),
        ],
      ),
      clock: clock,
      ids: ids,
    );

    expect(
      () => postVoid(
        db,
        PostVoidRequest(
          transactionId: transactionId,
          approvedBy: 's1',
          voidReason: '   ',
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    expect(
      () => postVoid(
        db,
        PostVoidRequest(
          transactionId: transactionId,
          approvedBy: 's2',
          voidReason: 'salah input',
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    expect(
      () => postVoid(
        db,
        PostVoidRequest(
          transactionId: transactionId,
          approvedBy: ' ',
          voidReason: 'salah input',
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    expect(
      db.select('SELECT status FROM transactions WHERE id = ?', [
        transactionId,
      ]).single['status'],
      'completed',
    );
    expect(countMovements(db, movementType: 'void_sale'), 0);
  });

  test('void menulis mutasi cermin tepat dan audit, menolak void ulang', () {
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
        qty: 5,
        totalValue: 500,
        createdBy: 's1',
      ),
      clock: clock,
      ids: ids,
    );
    final transactionId = ids.nextId();
    postSale(
      db,
      PostSaleRequest(
        transactionId: transactionId,
        warehouseId: 'w1',
        staffId: 's2',
        paymentMethod: 'cash',
        paidAmount: 2000,
        lines: const [
          SaleLineInput(
            productId: 'p1',
            productUnitId: 'u1',
            qty: 2,
            unitPrice: 1000,
          ),
        ],
      ),
      clock: clock,
      ids: ids,
    );
    expect(productRow(db, 'p1')['stock_qty'], 3);
    expect(productRow(db, 'p1')['stock_value'], 300);

    final result = postVoid(
      db,
      PostVoidRequest(
        transactionId: transactionId,
        approvedBy: 's1',
        voidReason: 'salah input',
      ),
      clock: clock,
      ids: ids,
    );
    expect(result.mirroredQty, 2);
    expect(result.mirroredValue, 200);
    expect(productRow(db, 'p1')['stock_qty'], 5);
    expect(productRow(db, 'p1')['stock_value'], 500);

    final transaction = db.select(
      'SELECT status, approved_by, voided_at, void_reason '
      'FROM transactions WHERE id = ?',
      [transactionId],
    ).single;
    expect(transaction['status'], 'voided');
    expect(transaction['approved_by'], 's1');
    expect(transaction['voided_at'], isNotNull);
    expect(transaction['void_reason'], 'salah input');

    final sale = db.select(
      "SELECT qty_delta, value_delta FROM stock_movements "
      "WHERE movement_type = 'sale' AND ref_id = ?",
      [transactionId],
    ).single;
    final mirror = db.select(
      "SELECT qty_delta, value_delta FROM stock_movements "
      "WHERE movement_type = 'void_sale' AND ref_id = ?",
      [transactionId],
    ).single;
    expect(mirror['qty_delta'], -(sale['qty_delta'] as int));
    expect(mirror['value_delta'], -(sale['value_delta'] as int));

    final audit = db.select(
      "SELECT actor_id, approved_by, details FROM audit_log "
      "WHERE event_type = 'void_sale' AND entity_id = ?",
      [transactionId],
    ).single;
    expect(audit['actor_id'], 's2');
    expect(audit['approved_by'], 's1');
    expect(audit['details'], contains('salah input'));

    expect(
      () => postVoid(
        db,
        PostVoidRequest(
          transactionId: transactionId,
          approvedBy: 's1',
          voidReason: 'dobel',
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    expect(countMovements(db, movementType: 'void_sale'), 1);
    expect(productRow(db, 'p1')['stock_qty'], 5);
    expect(productRow(db, 'p1')['stock_value'], 500);
  });

  test('void multi item dan produk berulang cocok dengan value_applied', () {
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
    postOpeningStock(
      db,
      PostOpeningRequest(
        openingRefId: ids.nextId(),
        warehouseId: 'w1',
        productId: 'p2',
        qty: 5,
        totalValue: 500,
        createdBy: 's1',
      ),
      clock: clock,
      ids: ids,
    );

    final transactionId = ids.nextId();
    postSale(
      db,
      PostSaleRequest(
        transactionId: transactionId,
        warehouseId: 'w1',
        staffId: 's2',
        paymentMethod: 'cash',
        paidAmount: 4000,
        lines: const [
          SaleLineInput(
            productId: 'p1',
            productUnitId: 'u1',
            qty: 2,
            unitPrice: 1000,
          ),
          SaleLineInput(
            productId: 'p2',
            productUnitId: 'u2',
            qty: 1,
            unitPrice: 1000,
          ),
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
    );
    expect(productRow(db, 'p1')['stock_qty'], 7);
    expect(productRow(db, 'p1')['stock_value'], 700);
    expect(productRow(db, 'p2')['stock_qty'], 4);
    expect(productRow(db, 'p2')['stock_value'], 400);

    final applied = {
      for (final row in db.select(
        'SELECT product_id, SUM(value_applied) AS value FROM transaction_items '
        'WHERE transaction_id = ? GROUP BY product_id',
        [transactionId],
      ))
        row['product_id'] as String: row['value'] as int,
    };
    expect(applied['p1'], 300);
    expect(applied['p2'], 100);

    final result = postVoid(
      db,
      PostVoidRequest(
        transactionId: transactionId,
        approvedBy: 's1',
        voidReason: 'salah input',
      ),
      clock: clock,
      ids: ids,
    );
    expect(result.mirroredQty, 4);
    expect(result.mirroredValue, 400);
    expect(productRow(db, 'p1')['stock_qty'], 10);
    expect(productRow(db, 'p1')['stock_value'], 1000);
    expect(productRow(db, 'p2')['stock_qty'], 5);
    expect(productRow(db, 'p2')['stock_value'], 500);

    final mirror = {
      for (final row in db.select(
        "SELECT product_id, SUM(qty_delta) AS qty, SUM(value_delta) AS value "
        "FROM stock_movements WHERE movement_type = 'void_sale' "
        'AND ref_id = ? GROUP BY product_id',
        [transactionId],
      ))
        row['product_id'] as String: (row['qty'] as int, row['value'] as int),
    };
    expect(mirror['p1'], (3, 300));
    expect(mirror['p2'], (1, 100));

    final afterVoid = snapshotDomain(db);
    expect(
      () => postVoid(
        db,
        PostVoidRequest(
          transactionId: transactionId,
          approvedBy: 's1',
          voidReason: 'dobel',
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    expect(snapshotDomain(db), afterVoid);
  });

  test('void memakai pembulatan value_applied setengah ke atas', () {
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
        qty: 2,
        totalValue: 3,
        createdBy: 's1',
      ),
      clock: clock,
      ids: ids,
    );
    final transactionId = ids.nextId();
    postSale(
      db,
      PostSaleRequest(
        transactionId: transactionId,
        warehouseId: 'w1',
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
      ),
      clock: clock,
      ids: ids,
    );
    final valueApplied = db.select(
      'SELECT value_applied FROM transaction_items WHERE transaction_id = ?',
      [transactionId],
    ).single['value_applied'];
    expect(valueApplied, 2);
    expect(productRow(db, 'p1')['stock_qty'], 1);
    expect(productRow(db, 'p1')['stock_value'], 1);

    final result = postVoid(
      db,
      PostVoidRequest(
        transactionId: transactionId,
        approvedBy: 's1',
        voidReason: 'salah input',
      ),
      clock: clock,
      ids: ids,
    );
    expect(result.mirroredQty, 1);
    expect(result.mirroredValue, 2);
    expect(productRow(db, 'p1')['stock_qty'], 2);
    expect(productRow(db, 'p1')['stock_value'], 3);
  });

  test('void non-LIFO yang melanggar invarian ditolak tanpa mutasi', () {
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
    final firstTransaction = ids.nextId();
    postSale(
      db,
      PostSaleRequest(
        transactionId: firstTransaction,
        warehouseId: 'w1',
        staffId: 's2',
        paymentMethod: 'cash',
        paidAmount: 8000,
        lines: const [
          SaleLineInput(
            productId: 'p1',
            productUnitId: 'u1',
            qty: 8,
            unitPrice: 1000,
          ),
        ],
      ),
      clock: clock,
      ids: ids,
    );
    final secondTransaction = ids.nextId();
    postSale(
      db,
      PostSaleRequest(
        transactionId: secondTransaction,
        warehouseId: 'w1',
        staffId: 's2',
        paymentMethod: 'cash',
        paidAmount: 20000,
        lines: const [
          SaleLineInput(
            productId: 'p1',
            productUnitId: 'u1',
            qty: 20,
            unitPrice: 1000,
          ),
        ],
      ),
      clock: clock,
      ids: ids,
    );
    expect(productRow(db, 'p1')['stock_qty'], -18);
    expect(productRow(db, 'p1')['stock_value'], 0);

    final beforeConflict = snapshotDomain(db);
    expect(
      () => postVoid(
        db,
        PostVoidRequest(
          transactionId: firstTransaction,
          approvedBy: 's1',
          voidReason: 'non-LIFO',
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<VoidInvariantConflictException>()),
    );
    expect(snapshotDomain(db), beforeConflict);

    postVoid(
      db,
      PostVoidRequest(
        transactionId: secondTransaction,
        approvedBy: 's1',
        voidReason: 'urutan benar',
      ),
      clock: clock,
      ids: ids,
    );
    expect(productRow(db, 'p1')['stock_qty'], 2);
    expect(productRow(db, 'p1')['stock_value'], 200);

    postVoid(
      db,
      PostVoidRequest(
        transactionId: firstTransaction,
        approvedBy: 's1',
        voidReason: 'urutan benar',
      ),
      clock: clock,
      ids: ids,
    );
    expect(productRow(db, 'p1')['stock_qty'], 10);
    expect(productRow(db, 'p1')['stock_value'], 1000);
  });

  test('void menolak admin nonaktif atau tidak ditemukan tanpa mutasi', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    const t = '2026-12-19T03:04:05.000Z';
    db.execute(
      'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
      'failed_attempts, locked_until, is_active, created_at, updated_at) '
      "VALUES ('s3', 'Admin Nonaktif', 'owner', 'h', 's', 0, NULL, 0, ?, ?)",
      [t, t],
    );
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);

    postOpeningStock(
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
    final transactionId = ids.nextId();
    postSale(
      db,
      PostSaleRequest(
        transactionId: transactionId,
        warehouseId: 'w1',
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
      ),
      clock: clock,
      ids: ids,
    );

    final before = snapshotDomain(db);
    expect(
      () => postVoid(
        db,
        PostVoidRequest(
          transactionId: transactionId,
          approvedBy: 's3',
          voidReason: 'salah input',
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    expect(
      () => postVoid(
        db,
        PostVoidRequest(
          transactionId: transactionId,
          approvedBy: ids.nextId(),
          voidReason: 'salah input',
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<DomainNotFoundException>()),
    );
    expect(snapshotDomain(db), before);
  });
}
