import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/utils/invoice_gen.dart';
import 'package:kasir_app/domain/queries/sales_queries.dart';
import 'package:kasir_app/domain/queries/stock_queries.dart';
import 'package:kasir_app/domain/services/domain_errors.dart';
import 'package:kasir_app/domain/services/post_adjustment.dart';
import 'package:kasir_app/domain/services/post_sale.dart';

import '_support.dart';

void main() {
  test('ringkasan penjualan per hari lokal zona toko', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final ids = fixtureIds(clock: fixtureClock());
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
      clock: fixtureClock(),
      ids: ids,
    );

    PostSaleRequest sale(int unitPrice) => PostSaleRequest(
      transactionId: ids.nextId(),
      warehouseId: 'w1',
      staffId: 's2',
      paymentMethod: 'cash',
      paidAmount: unitPrice,
      lines: [
        SaleLineInput(
          productId: 'p1',
          productUnitId: 'u1',
          qty: 1,
          unitPrice: unitPrice,
        ),
      ],
    );

    postSale(
      db,
      sale(1000),
      clock: fixtureClock(at: DateTime.utc(2026, 12, 19, 16, 59)),
      ids: ids,
    );
    postSale(
      db,
      sale(2000),
      clock: fixtureClock(at: DateTime.utc(2026, 12, 19, 17, 0)),
      ids: ids,
    );

    final firstDay = salesSummaryByStoreDay(
      db,
      storeOffset: StoreOffset.wib,
      fromLocalDay: '2026-12-19',
      toLocalDay: '2026-12-20',
    ).single;
    expect(firstDay.day, '2026-12-19');
    expect(firstDay.transactionCount, 1);
    expect(firstDay.totalAmount, 1000);

    final secondDay = salesSummaryByStoreDay(
      db,
      storeOffset: StoreOffset.wib,
      fromLocalDay: '2026-12-20',
      toLocalDay: '2026-12-21',
    ).single;
    expect(secondDay.day, '2026-12-20');
    expect(secondDay.transactionCount, 1);
    expect(secondDay.totalAmount, 2000);

    expect(
      () => salesSummaryByStoreDay(
        db,
        storeOffset: StoreOffset.wib,
        fromLocalDay: '2026-12-21',
        toLocalDay: '2026-12-20',
      ),
      throwsArgumentError,
    );
    expect(
      () => salesSummaryByStoreDay(
        db,
        storeOffset: StoreOffset.wib,
        fromLocalDay: '2026-02-30',
        toLocalDay: '2026-03-02',
      ),
      throwsArgumentError,
    );
  });

  test('agregat query overflow menjadi QueryOverflowException', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    const t = '2026-12-19T03:04:05.000Z';
    for (final row in [
      ('mv-overflow-1', '9223372036854775807'),
      ('mv-overflow-2', '1'),
    ]) {
      db.execute(
        'INSERT INTO stock_movements (id, product_id, warehouse_id, '
        'movement_type, qty_delta, value_delta, ref_type, ref_id, created_by, '
        "created_at) VALUES (?, 'p1', 'w1', 'opening', ?, 0, 'opening', "
        "NULL, 's1', ?)",
        [row.$1, int.parse(row.$2), t],
      );
    }
    expect(
      () => warehouseStockQty(db, productId: 'p1', warehouseId: 'w1'),
      throwsA(isA<QueryOverflowException>()),
    );
  });
}
