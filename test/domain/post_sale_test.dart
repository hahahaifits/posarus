import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/domain_errors.dart';
import 'package:kasir_app/domain/services/post_adjustment.dart';
import 'package:kasir_app/domain/services/post_sale.dart';

import '_support.dart';

void main() {
  test(
    'idempoten: payload sama mengembalikan hasil lama tanpa mutasi ganda',
    () {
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

      final transactionId = ids.nextId();
      final request = PostSaleRequest(
        transactionId: transactionId,
        warehouseId: 'w1',
        staffId: 's2',
        paymentMethod: 'cash',
        paidAmount: 20000,
        lines: const [
          SaleLineInput(
            productId: 'p1',
            productUnitId: 'u1',
            qty: 2,
            unitPrice: 5000,
          ),
        ],
      );

      final first = postSale(db, request, clock: clock, ids: ids);
      expect(first.reusedExisting, isFalse);
      expect(first.totalAmount, 10000);
      expect(first.paidAmount, 20000);
      expect(first.changeAmount, 10000);
      expect(first.invoiceNumber, 'AB12-261219-0001');
      expect(first.stockShortage, isFalse);

      final second = postSale(db, request, clock: clock, ids: ids);
      expect(second.reusedExisting, isTrue);
      expect(second.invoiceNumber, first.invoiceNumber);
      expect(second.totalAmount, first.totalAmount);
      expect(countRows(db, 'transactions'), 1);
      expect(
        countMovements(db, refType: 'transaction', refId: transactionId),
        1,
      );
      final product = productRow(db, 'p1');
      expect(product['stock_qty'], 8);
      expect(product['stock_value'], 800);
      expect(
        db
            .select('SELECT value_applied FROM transaction_items')
            .single['value_applied'],
        200,
      );
    },
  );

  test('payload berbeda dengan id sama melempar idempotency_conflict', () {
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
    final transactionId = ids.nextId();
    PostSaleRequest request(int qty) => PostSaleRequest(
      transactionId: transactionId,
      warehouseId: 'w1',
      staffId: 's2',
      paymentMethod: 'cash',
      paidAmount: 20000,
      lines: [
        SaleLineInput(
          productId: 'p1',
          productUnitId: 'u1',
          qty: qty,
          unitPrice: 5000,
        ),
      ],
    );

    postSale(db, request(2), clock: clock, ids: ids);
    final before = productRow(db, 'p1');

    expect(
      () => postSale(db, request(3), clock: clock, ids: ids),
      throwsA(isA<IdempotencyConflictException>()),
    );
    expect(countRows(db, 'transactions'), 1);
    expect(countMovements(db, movementType: 'sale'), 1);
    expect(productRow(db, 'p1')['stock_qty'], before['stock_qty']);
    expect(productRow(db, 'p1')['stock_value'], before['stock_value']);
  });

  test('stok minus diizinkan dengan sinyal peringatan', () {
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
    final result = postSale(
      db,
      PostSaleRequest(
        transactionId: ids.nextId(),
        warehouseId: 'w1',
        staffId: 's2',
        paymentMethod: 'cash',
        paidAmount: 3000,
        lines: const [
          SaleLineInput(
            productId: 'p1',
            productUnitId: 'u1',
            qty: 3,
            unitPrice: 1000,
          ),
        ],
      ),
      clock: clock,
      ids: ids,
    );
    expect(result.stockShortage, isTrue);
    final product = productRow(db, 'p1');
    expect(product['stock_qty'], -2);
    expect(product['stock_value'], 0);
    final sale = db
        .select(
          "SELECT qty_delta, value_delta FROM stock_movements WHERE movement_type = 'sale'",
        )
        .single;
    expect(sale['qty_delta'], -3);
    expect(sale['value_delta'], -100);
  });

  test('opsi tolak stok kurang menolak tanpa menulis apa pun', () {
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
    expect(
      () => postSale(
        db,
        PostSaleRequest(
          transactionId: ids.nextId(),
          warehouseId: 'w1',
          staffId: 's2',
          paymentMethod: 'cash',
          paidAmount: 2000,
          rejectIfInsufficientStock: true,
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
      ),
      throwsA(isA<InsufficientStockException>()),
    );
    expect(countRows(db, 'transactions'), 0);
    expect(countMovements(db, movementType: 'sale'), 0);
    expect(productRow(db, 'p1')['stock_qty'], 1);
    expect(productRow(db, 'p1')['stock_value'], 100);
  });

  test('rollback saat error di tengah transaksi', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    seedInactiveProduct(db);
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
    final auditBefore = countRows(db, 'audit_log');

    expect(
      () => postSale(
        db,
        PostSaleRequest(
          transactionId: ids.nextId(),
          warehouseId: 'w1',
          staffId: 's2',
          paymentMethod: 'cash',
          paidAmount: 20000,
          lines: const [
            SaleLineInput(
              productId: 'p1',
              productUnitId: 'u1',
              qty: 1,
              unitPrice: 5000,
            ),
            SaleLineInput(
              productId: 'p3',
              productUnitId: 'u3',
              qty: 1,
              unitPrice: 5000,
            ),
          ],
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<DomainValidationException>()),
    );

    expect(countRows(db, 'transactions'), 0);
    expect(countRows(db, 'transaction_items'), 0);
    expect(countMovements(db, movementType: 'sale'), 0);
    expect(countRows(db, 'audit_log'), auditBefore);
    final product = productRow(db, 'p1');
    expect(product['stock_qty'], 10);
    expect(product['stock_value'], 1000);
    expect(
      db
          .select(
            "SELECT value FROM settings WHERE \"key\" = 'last_invoice_seq'",
          )
          .single['value'],
      '0',
    );
  });

  test('replay penjualan mengembalikan stockShortage tersimpan', () {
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

    final request = PostSaleRequest(
      transactionId: ids.nextId(),
      warehouseId: 'w1',
      staffId: 's2',
      paymentMethod: 'cash',
      paidAmount: 3000,
      lines: const [
        SaleLineInput(
          productId: 'p1',
          productUnitId: 'u1',
          qty: 3,
          unitPrice: 1000,
        ),
      ],
    );
    final first = postSale(db, request, clock: clock, ids: ids);
    expect(first.stockShortage, isTrue);
    final replay = postSale(db, request, clock: clock, ids: ids);
    expect(replay.reusedExisting, isTrue);
    expect(replay.stockShortage, isTrue);
    expect(countMovements(db, movementType: 'sale'), 1);
  });

  test('penjualan lintas gudang memakai stok gudang penjualan', () {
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

    expect(
      () => postSale(
        db,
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
    expect(countRows(db, 'transactions'), 0);
    expect(productRow(db, 'p1')['stock_qty'], 10);

    final allowed = postSale(
      db,
      PostSaleRequest(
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
      ),
      clock: clock,
      ids: ids,
    );
    expect(allowed.stockShortage, isTrue);
    expect(productRow(db, 'p1')['stock_qty'], 9);
    final perWarehouse = {
      for (final row in db.select(
        'SELECT warehouse_id, SUM(qty_delta) AS qty FROM stock_movements '
        'GROUP BY warehouse_id',
      ))
        row['warehouse_id'] as String: row['qty'] as int,
    };
    expect(perWarehouse['w1'], 10);
    expect(perWarehouse['w2'], -1);
  });

  test('replay penjualan aman saat conversion_factor berubah', () {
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
        qty: 20,
        totalValue: 2000,
        createdBy: 's1',
      ),
      clock: clock,
      ids: ids,
    );

    final request = PostSaleRequest(
      transactionId: ids.nextId(),
      warehouseId: 'w1',
      staffId: 's2',
      paymentMethod: 'cash',
      paidAmount: 5000,
      lines: const [
        SaleLineInput(
          productId: 'p1',
          productUnitId: 'u1b',
          qty: 1,
          unitPrice: 5000,
        ),
      ],
    );
    final first = postSale(db, request, clock: clock, ids: ids);
    db.execute(
      "UPDATE product_units SET conversion_factor = 24 WHERE id = 'u1b'",
    );
    final replay = postSale(db, request, clock: clock, ids: ids);
    expect(replay.reusedExisting, isTrue);
    expect(replay.invoiceNumber, first.invoiceNumber);
    expect(countMovements(db, movementType: 'sale'), 1);
  });

  test(
    'invoice eksplisit menaikkan counter dan allocator melewati yang ada',
    () {
      final db = openDomainDb();
      addTearDown(db.close);
      seedDomain(db);
      final clock = fixtureClock();
      final ids = fixtureIds(clock: clock);

      PostSaleRequest request({String? invoice}) => PostSaleRequest(
        transactionId: ids.nextId(),
        warehouseId: 'w1',
        staffId: 's2',
        paymentMethod: 'cash',
        paidAmount: 0,
        invoiceNumber: invoice,
        lines: const [
          SaleLineInput(
            productId: 'p1',
            productUnitId: 'u1',
            qty: 1,
            unitPrice: 0,
          ),
        ],
      );

      final explicit = postSale(
        db,
        request(invoice: 'AB12-261219-0001'),
        clock: clock,
        ids: ids,
      );
      expect(explicit.invoiceNumber, 'AB12-261219-0001');
      expect(
        db
            .select(
              "SELECT value FROM settings WHERE \"key\" = 'last_invoice_seq'",
            )
            .single['value'],
        '1',
      );

      db.execute(
        "UPDATE settings SET value = '0' WHERE \"key\" = 'last_invoice_seq'",
      );
      final stale = postSale(db, request(), clock: clock, ids: ids);
      expect(stale.invoiceNumber, 'AB12-261219-0002');

      final higher = postSale(
        db,
        request(invoice: 'AB12-261219-0005'),
        clock: clock,
        ids: ids,
      );
      expect(higher.invoiceNumber, 'AB12-261219-0005');
      final automatic = postSale(db, request(), clock: clock, ids: ids);
      expect(automatic.invoiceNumber, 'AB12-261219-0006');

      expect(
        () => postSale(
          db,
          request(invoice: 'AB12-261219-0005'),
          clock: clock,
          ids: ids,
        ),
        throwsA(isA<InvoiceConflictException>()),
      );
      expect(countRows(db, 'transactions'), 4);
    },
  );

  test('invoice memakai zona toko dan urutan naik', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final at = DateTime.utc(2026, 12, 19, 18, 0);
    final clock = fixtureClock(at: at);
    final ids = fixtureIds(clock: clock);

    PostSaleRequest request() => PostSaleRequest(
      transactionId: ids.nextId(),
      warehouseId: 'w1',
      staffId: 's2',
      paymentMethod: 'cash',
      paidAmount: 0,
      lines: const [
        SaleLineInput(
          productId: 'p1',
          productUnitId: 'u1',
          qty: 1,
          unitPrice: 0,
        ),
      ],
    );

    expect(
      postSale(db, request(), clock: clock, ids: ids).invoiceNumber,
      'AB12-261220-0001',
    );
    expect(
      postSale(db, request(), clock: clock, ids: ids).invoiceNumber,
      'AB12-261220-0002',
    );
    expect(
      db
          .select(
            "SELECT value FROM settings WHERE \"key\" = 'last_invoice_seq'",
          )
          .single['value'],
      '2',
    );
  });
}
