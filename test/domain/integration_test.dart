import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/db/db_audit.dart';
import 'package:kasir_app/domain/queries/sales_queries.dart';
import 'package:kasir_app/domain/queries/stock_queries.dart';
import 'package:kasir_app/domain/services/post_adjustment.dart';
import 'package:kasir_app/domain/services/post_purchase.dart';
import 'package:kasir_app/domain/services/post_sale.dart';
import 'package:kasir_app/domain/services/post_transfer.dart';
import 'package:kasir_app/domain/services/post_void.dart';

import '_support.dart';

void main() {
  test('skenario campuran menjaga buku besar, cache, dan query read-only', () {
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
    postPurchase(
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
            unitCost: 120,
          ),
        ],
      ),
      clock: clock,
      ids: ids,
    );

    final transactionId = ids.nextId();
    final sale = postSale(
      db,
      PostSaleRequest(
        transactionId: transactionId,
        warehouseId: 'w1',
        staffId: 's2',
        paymentMethod: 'cash',
        paidAmount: 30000,
        lines: const [
          SaleLineInput(
            productId: 'p1',
            productUnitId: 'u1',
            qty: 25,
            unitPrice: 1000,
          ),
        ],
      ),
      clock: clock,
      ids: ids,
    );
    expect(sale.stockShortage, isTrue);
    expect(productRow(db, 'p1')['stock_qty'], -5);
    expect(productRow(db, 'p1')['stock_value'], 0);

    postPurchase(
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
    expect(productRow(db, 'p1')['stock_qty'], 5);
    expect(productRow(db, 'p1')['stock_value'], 500);

    postVoid(
      db,
      PostVoidRequest(
        transactionId: transactionId,
        approvedBy: 's1',
        voidReason: 'uji integrasi',
      ),
      clock: clock,
      ids: ids,
    );
    expect(productRow(db, 'p1')['stock_qty'], 30);
    expect(productRow(db, 'p1')['stock_value'], 2700);

    postAdjustment(
      db,
      PostAdjustmentRequest(
        adjustmentRefId: ids.nextId(),
        warehouseId: 'w1',
        productId: 'p1',
        qtyDelta: -5,
        createdBy: 's1',
        note: 'rusak',
      ),
      clock: clock,
      ids: ids,
    );
    expect(productRow(db, 'p1')['stock_qty'], 25);
    expect(productRow(db, 'p1')['stock_value'], 2250);

    postTransfer(
      db,
      PostTransferRequest(
        transferId: ids.nextId(),
        fromWarehouseId: 'w1',
        toWarehouseId: 'w2',
        createdBy: 's1',
        complete: true,
        lines: const [
          TransferLineInput(productId: 'p1', productUnitId: 'u1', qty: 5),
        ],
      ),
      clock: clock,
      ids: ids,
    );

    expect(productRow(db, 'p1')['stock_qty'], 25);
    expect(productRow(db, 'p1')['stock_value'], 2250);
    expect(auditStockCache(db), isEmpty);
    expect(isStockCacheConsistent(db), isTrue);

    final auditCount = countRows(db, 'audit_log');
    final movementCount = countRows(db, 'stock_movements');
    final beforeQueries = snapshotDomain(db);

    final stocks = listProductStock(db);
    expect(stocks, hasLength(2));
    final kopi = stocks.firstWhere((row) => row.productId == 'p1');
    expect(kopi.stockQty, 25);
    expect(kopi.stockValue, 2250);
    expect(kopi.costKnown, isTrue);

    expect(warehouseStockQty(db, productId: 'p1', warehouseId: 'w1'), 20);
    expect(warehouseStockQty(db, productId: 'p1', warehouseId: 'w2'), 5);

    final perWarehouse = listWarehouseStock(db, productId: 'p1');
    expect(perWarehouse, hasLength(2));
    expect(perWarehouse[0].warehouseId, 'w1');
    expect(perWarehouse[0].qty, 20);
    expect(perWarehouse[1].warehouseId, 'w2');
    expect(perWarehouse[1].qty, 5);

    expect(
      salesSummaryByUtcDay(
        db,
        fromUtc: '2026-12-19T00:00:00.000Z',
        toUtc: '2026-12-20T00:00:00.000Z',
      ),
      isEmpty,
    );
    final summary = salesSummaryByUtcDay(
      db,
      fromUtc: '2026-12-19T00:00:00.000Z',
      toUtc: '2026-12-20T00:00:00.000Z',
      includeVoided: true,
    ).single;
    expect(summary.day, '2026-12-19');
    expect(summary.transactionCount, 1);
    expect(summary.totalAmount, 25000);
    expect(summary.paidAmount, 30000);
    expect(summary.changeAmount, 5000);

    final transactions = listTransactions(db);
    expect(transactions, hasLength(1));
    expect(transactions.single.status, 'voided');
    expect(transactions.single.invoiceNumber, 'AB12-261219-0001');
    expect(listTransactions(db, includeVoided: false), isEmpty);

    expect(countRows(db, 'audit_log'), auditCount);
    expect(countRows(db, 'stock_movements'), movementCount);
    expect(snapshotDomain(db), beforeQueries);
  });
}
