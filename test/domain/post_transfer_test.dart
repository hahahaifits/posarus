import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/domain_errors.dart';
import 'package:kasir_app/domain/services/post_adjustment.dart';
import 'package:kasir_app/domain/services/post_transfer.dart';
import 'package:sqlite3/sqlite3.dart';

import '_support.dart';

void main() {
  test('draft tidak menyentuh stok dan bisa dihapus item dulu', () {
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
    final transferId = ids.nextId();
    final result = postTransfer(
      db,
      PostTransferRequest(
        transferId: transferId,
        fromWarehouseId: 'w1',
        toWarehouseId: 'w2',
        createdBy: 's1',
        lines: const [
          TransferLineInput(productId: 'p1', productUnitId: 'u1', qty: 3),
        ],
      ),
      clock: clock,
      ids: ids,
    );
    expect(result.status, 'draft');
    expect(result.itemCount, 1);
    expect(countMovements(db, movementType: 'transfer_out'), 0);
    expect(countMovements(db, movementType: 'transfer_in'), 0);
    expect(productRow(db, 'p1')['stock_qty'], 10);
    expect(countRows(db, 'stock_transfer_items'), 1);

    deleteTransferDraft(db, transferId: transferId);
    expect(countRows(db, 'stock_transfers'), 0);
    expect(countRows(db, 'stock_transfer_items'), 0);
  });

  test('completed menulis transfer_out dan transfer_in dengan ref_id sama', () {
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
    final transferId = ids.nextId();
    final result = postTransfer(
      db,
      PostTransferRequest(
        transferId: transferId,
        fromWarehouseId: 'w1',
        toWarehouseId: 'w2',
        createdBy: 's1',
        complete: true,
        lines: const [
          TransferLineInput(productId: 'p1', productUnitId: 'u1', qty: 3),
        ],
      ),
      clock: clock,
      ids: ids,
    );
    expect(result.status, 'completed');
    final movements = db.select(
      'SELECT movement_type, warehouse_id, qty_delta, value_delta '
      'FROM stock_movements WHERE ref_type = ? AND ref_id = ? '
      'ORDER BY movement_type',
      ['transfer', transferId],
    );
    expect(movements, hasLength(2));
    expect(movements[0]['movement_type'], 'transfer_in');
    expect(movements[0]['warehouse_id'], 'w2');
    expect(movements[0]['qty_delta'], 3);
    expect(movements[1]['movement_type'], 'transfer_out');
    expect(movements[1]['warehouse_id'], 'w1');
    expect(movements[1]['qty_delta'], -3);
    for (final movement in movements) {
      expect(movement['value_delta'], 0);
    }
    expect(productRow(db, 'p1')['stock_qty'], 10);
    final header = db.select(
      'SELECT status, completed_at FROM stock_transfers WHERE id = ?',
      [transferId],
    ).single;
    expect(header['status'], 'completed');
    expect(header['completed_at'], isNotNull);
  });

  test('completeTransfer menyelesaikan draft yang sudah ada', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);
    final transferId = ids.nextId();

    postTransfer(
      db,
      PostTransferRequest(
        transferId: transferId,
        fromWarehouseId: 'w1',
        toWarehouseId: 'w2',
        createdBy: 's1',
        lines: const [
          TransferLineInput(productId: 'p1', productUnitId: 'u1b', qty: 1),
        ],
      ),
      clock: clock,
      ids: ids,
    );
    expect(countMovements(db, movementType: 'transfer_out'), 0);

    final result = completeTransfer(
      db,
      transferId: transferId,
      clock: clock,
      ids: ids,
    );
    expect(result.status, 'completed');
    expect(countMovements(db, movementType: 'transfer_out'), 1);
    expect(countMovements(db, movementType: 'transfer_in'), 1);
    final out = db
        .select(
          "SELECT qty_delta FROM stock_movements WHERE movement_type = 'transfer_out'",
        )
        .single;
    expect(out['qty_delta'], -12);
    expect(
      () =>
          completeTransfer(db, transferId: transferId, clock: clock, ids: ids),
      throwsA(isA<DomainValidationException>()),
    );
  });

  test('validasi gudang sama dan qty <= 0', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);

    expect(
      () => postTransfer(
        db,
        PostTransferRequest(
          transferId: ids.nextId(),
          fromWarehouseId: 'w1',
          toWarehouseId: 'w1',
          createdBy: 's1',
          lines: const [
            TransferLineInput(productId: 'p1', productUnitId: 'u1', qty: 1),
          ],
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    expect(
      () => postTransfer(
        db,
        PostTransferRequest(
          transferId: ids.nextId(),
          fromWarehouseId: 'w1',
          toWarehouseId: 'w2',
          createdBy: 's1',
          lines: const [
            TransferLineInput(productId: 'p1', productUnitId: 'u1', qty: 0),
          ],
        ),
        clock: clock,
        ids: ids,
      ),
      throwsA(isA<DomainValidationException>()),
    );
  });

  test('transfer completed terkunci untuk hapus/ubah', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final ids = fixtureIds(clock: clock);
    final transferId = ids.nextId();

    postTransfer(
      db,
      PostTransferRequest(
        transferId: transferId,
        fromWarehouseId: 'w1',
        toWarehouseId: 'w2',
        createdBy: 's1',
        complete: true,
        lines: const [
          TransferLineInput(productId: 'p1', productUnitId: 'u1', qty: 1),
        ],
      ),
      clock: clock,
      ids: ids,
    );

    expect(
      () => deleteTransferDraft(db, transferId: transferId),
      throwsA(isA<DomainValidationException>()),
    );
    expect(
      () => db.execute('UPDATE stock_transfers SET note = ? WHERE id = ?', [
        'ubah',
        transferId,
      ]),
      throwsA(isA<SqliteException>()),
    );
    expect(
      () => db.execute(
        'UPDATE stock_transfer_items SET qty = 2 WHERE transfer_id = ?',
        [transferId],
      ),
      throwsA(isA<SqliteException>()),
    );
    expect(
      () => db.execute(
        'DELETE FROM stock_transfer_items WHERE transfer_id = ?',
        [transferId],
      ),
      throwsA(isA<SqliteException>()),
    );
    expect(countRows(db, 'stock_transfers'), 1);
    expect(countRows(db, 'stock_transfer_items'), 1);
  });
}
