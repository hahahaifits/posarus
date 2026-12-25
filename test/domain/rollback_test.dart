import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/post_adjustment.dart';
import 'package:kasir_app/domain/services/post_purchase.dart';
import 'package:kasir_app/domain/services/post_sale.dart';
import 'package:kasir_app/domain/services/post_transfer.dart';
import 'package:kasir_app/domain/services/post_void.dart';

import '_support.dart';

void main() {
  test('pembelian rollback penuh saat kegagalan di tengah', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final refs = fixtureIds(clock: clock, seed: 21);
    final before = snapshotDomain(db);

    expect(
      () => postPurchase(
        db,
        PostPurchaseRequest(
          purchaseRefId: refs.nextId(),
          supplierName: 'Pemasok Uji',
          warehouseId: 'w1',
          staffId: 's1',
          lines: const [
            PurchaseLineInput(
              productId: 'p1',
              productUnitId: 'u1',
              qty: 2,
              unitCost: 100,
            ),
            PurchaseLineInput(
              productId: 'p2',
              productUnitId: 'u2',
              qty: 1,
              unitCost: 50,
            ),
          ],
        ),
        clock: clock,
        ids: FailingUuidV7Generator(failOnCall: 2, clock: clock),
      ),
      throwsA(isA<StateError>()),
    );
    expect(snapshotDomain(db), before);
  });

  test('void rollback penuh saat audit gagal ditulis', () {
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
          approvedBy: 's1',
          voidReason: 'salah input',
        ),
        clock: clock,
        ids: FailingUuidV7Generator(failOnCall: 2, clock: clock),
      ),
      throwsA(isA<StateError>()),
    );
    expect(snapshotDomain(db), before);
  });

  test('adjustment dan opening rollback penuh saat audit gagal', () {
    final db = openDomainDb();
    addTearDown(db.close);
    seedDomain(db);
    final clock = fixtureClock();
    final refs = fixtureIds(clock: clock, seed: 22);

    final beforeAdjustment = snapshotDomain(db);
    expect(
      () => postAdjustment(
        db,
        PostAdjustmentRequest(
          adjustmentRefId: refs.nextId(),
          warehouseId: 'w1',
          productId: 'p1',
          qtyDelta: 3,
          unitCost: 100,
          createdBy: 's1',
        ),
        clock: clock,
        ids: FailingUuidV7Generator(failOnCall: 2, clock: clock),
      ),
      throwsA(isA<StateError>()),
    );
    expect(snapshotDomain(db), beforeAdjustment);

    final beforeOpening = snapshotDomain(db);
    expect(
      () => postOpeningStock(
        db,
        PostOpeningRequest(
          openingRefId: refs.nextId(),
          warehouseId: 'w1',
          productId: 'p1',
          qty: 3,
          totalValue: 300,
          createdBy: 's1',
        ),
        clock: clock,
        ids: FailingUuidV7Generator(failOnCall: 2, clock: clock),
      ),
      throwsA(isA<StateError>()),
    );
    expect(snapshotDomain(db), beforeOpening);
  });

  test('transfer langsung completed rollback setelah transfer_out', () {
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
    final before = snapshotDomain(db);

    expect(
      () => postTransfer(
        db,
        PostTransferRequest(
          transferId: ids.nextId(),
          fromWarehouseId: 'w1',
          toWarehouseId: 'w2',
          createdBy: 's1',
          complete: true,
          lines: const [
            TransferLineInput(productId: 'p1', productUnitId: 'u1', qty: 3),
          ],
        ),
        clock: clock,
        ids: FailingUuidV7Generator(failOnCall: 3, clock: clock),
      ),
      throwsA(isA<StateError>()),
    );
    expect(snapshotDomain(db), before);
  });

  test('completeTransfer rollback setelah transfer_out', () {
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
    postTransfer(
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
    final before = snapshotDomain(db);

    expect(
      () => completeTransfer(
        db,
        transferId: transferId,
        clock: clock,
        ids: FailingUuidV7Generator(failOnCall: 2, clock: clock),
      ),
      throwsA(isA<StateError>()),
    );
    expect(snapshotDomain(db), before);
  });
}
