import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/post_adjustment.dart';
import 'package:kasir_app/domain/services/post_sale.dart';
import 'package:sqlite3/sqlite3.dart';

import '_support.dart';

void main() {
  test('produk dan customer terpakai tidak boleh dihapus (1811)', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    const t = '2026-12-19T03:04:05.000Z';
    db.execute(
      'INSERT INTO customers (id, name, created_at, updated_at) '
      "VALUES ('c1', 'Pelanggan', ?, ?)",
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
    postSale(
      db,
      PostSaleRequest(
        transactionId: ids.nextId(),
        warehouseId: 'w1',
        customerId: 'c1',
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
    for (final statement in [
      "DELETE FROM products WHERE id = 'p1'",
      "DELETE FROM customers WHERE id = 'c1'",
    ]) {
      try {
        db.execute(statement);
        fail('penghapusan seharusnya ditolak: $statement');
      } on SqliteException catch (error) {
        expect(
          error.extendedResultCode,
          SqlExtendedError.SQLITE_CONSTRAINT_TRIGGER,
        );
      }
    }
    expect(snapshotDomain(db), before);
  });
}
