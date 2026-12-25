import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:kasir_app/core/db/database.dart';
import 'package:kasir_app/domain/services/post_purchase.dart';
import 'package:kasir_app/domain/services/post_sale.dart';
import 'package:kasir_app/domain/services/service_support.dart';
import 'package:kasir_app/domain/sync/batch_closing.dart';
import 'package:kasir_app/domain/sync/reaudit.dart';
import 'package:kasir_app/domain/sync/replay_order.dart';
import 'package:kasir_app/domain/sync/staged_event.dart';
import 'package:kasir_app/domain/sync/staging_store.dart';
import 'package:kasir_app/domain/sync/sync_errors.dart';

import '../_support.dart';
import 'sync_support.dart';

void main() {
  group('AT-08 - dedup impor ganda dan urutan replay', () {
    test('urutan berkas tiba tidak mengubah vektor terkunci', () {
      final ksrFirst = _runVector(ksrFirst: true);
      final gdgFirst = _runVector(ksrFirst: false);
      expect(gdgFirst, ksrFirst);
      expect(ksrFirst['indomie_qty'], 35);
      expect(ksrFirst['indomie_value'], 107333);
      expect(ksrFirst['indomie_last_cost'], 3100);
      expect(ksrFirst['kopi_qty'], 30);
      expect(ksrFirst['kopi_value'], 200000);
      expect(ksrFirst['kopi_last_cost'], 6667);
      expect(ksrFirst['total_inventory'], 307333);
      expect(ksrFirst['sale_cost'], 76667);
      expect(ksrFirst['gross_profit'], 10833);
      expect(ksrFirst['sale_event_count'], 1);
      expect(ksrFirst['applied_event_count'], 3);
      expect(ksrFirst['catalog_version'], 2);
      expect(ksrFirst['replay_seq'], '1,2,3');
    });

    test('pembanding negatif urutan salah tetap 108500 dan laba 27500', () {
      final db = openDomainDb();
      addTearDown(db.close);
      seedSyncVector(db);
      final clock = fixtureClock(at: DateTime.utc(2026, 12, 23, 4));
      final ids = syncIds(301);

      db.inTransaction(() {
        postSaleInTransaction(
          db,
          PostSaleRequest(
            transactionId: ids.nextId(),
            warehouseId: 'wh-01',
            staffId: 'siti',
            paymentMethod: 'cash',
            paidAmount: 100000,
            invoiceNumber: 'KSR1-261223-0009',
            lines: const [
              SaleLineInput(
                productId: 'p-indomie',
                productUnitId: 'u-indomie-pcs',
                qty: 25,
                unitPrice: 3500,
              ),
            ],
          ),
          clock: clock,
          ids: ids,
        );
        postPurchaseInTransaction(
          db,
          PostPurchaseRequest(
            purchaseRefId: ids.nextId(),
            supplierName: 'Pemasok Uji',
            warehouseId: 'wh-01',
            staffId: 'budi',
            lines: const [
              PurchaseLineInput(
                productId: 'p-indomie',
                productUnitId: 'u-indomie-dus',
                qty: 1,
                unitCost: 124000,
              ),
            ],
          ),
          clock: clock,
          ids: ids,
        );
      });

      final product = productRow(db, 'p-indomie');
      expect(product['stock_qty'], 35);
      expect(product['stock_value'], 108500);
      final saleMovement = db.select(
        'SELECT value_delta FROM stock_movements WHERE movement_type = ?',
        ['sale'],
      ).first;
      final applied = -(saleMovement['value_delta'] as int);
      expect(87500 - applied, 27500);
    });

    test('komparator total order menaruh barang masuk sebelum penjualan', () {
      StagedEvent event(String id, String type, String createdAt) => StagedEvent(
        eventId: id,
        deviceId: 'dev',
        eventType: type,
        businessDate: syncBusinessDate,
        createdAt: createdAt,
        warehouseId: 'wh-01',
        lines: const [],
      );
      final sale = event('b', 'sale', '2026-12-23T04:00:00.000Z');
      final purchase = event('a', 'purchase', '2026-12-23T04:00:00.000Z');
      final voidSale = event('c', 'void_sale', '2026-12-23T04:00:00.000Z');
      final sorted = sortStagedEventsForReplay([sale, voidSale, purchase]);
      expect(sorted.map((item) => item.eventType).toList(), [
        'purchase',
        'sale',
        'void_sale',
      ]);
      expect(isPhaseOneReplayType('adjustment'), isFalse);
      expect(replayTypePriority('adjustment'), 0);
    });
  });

  group('AT-09 - Batch Closing atomik', () {
    test('sukses memakai batch open, replay_seq unik, katalog naik 1', () {
      final db = openDomainDb();
      addTearDown(db.close);
      seedSyncVector(db);
      const t = '2026-12-23T01:00:00.000Z';
      final ids = syncIds(401);
      final closingId = ids.nextId();
      db.execute(
        'INSERT INTO batch_closings (id, business_date, status, opened_by, '
        'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)',
        [closingId, syncBusinessDate, 'open', 'adm', t, t],
      );

      final purchaseId = ids.nextId();
      _stage(
        db,
        StageEventRequest(
          eventId: purchaseId,
          deviceId: 'dev-gdg',
          eventType: 'purchase',
          businessDate: syncBusinessDate,
          createdAt: '2026-12-23T02:00:00.000Z',
          warehouseId: 'wh-01',
          payloadSha256: syncPayloadHash(purchaseId),
          staffId: 'budi',
          totalBayar: 30000,
          lines: const [
            StageLineInput(
              lineNo: 1,
              conversionFactor: 1,
              qty: 10,
              unitPrice: 3000,
              productId: 'p-indomie',
              unitId: 'u-indomie-pcs',
            ),
          ],
        ),
      );
      final saleId = ids.nextId();
      _stage(db, syncSaleRequest(eventId: saleId, qty: 5, unitPrice: 3500));

      final result = runBatchClosing(
        db,
        BatchClosingRequest(
          closingId: closingId,
          businessDate: syncBusinessDate,
          approvedBy: 'adm',
        ),
        clock: fixtureClock(at: DateTime.utc(2026, 12, 23, 6)),
        ids: ids,
      );

      expect(result.appliedEvents, 2);
      expect(result.rejectedEvents, 0);
      expect(result.quarantinedEvents, 0);
      expect(result.catalogVersion, 2);
      expect(result.lastReplaySeq, 2);
      expect(syncCount(db, 'batch_closings'), 1);
      final closing = db.select(
        'SELECT status, approved_by, event_count FROM batch_closings '
        'WHERE id = ?',
        [closingId],
      ).first;
      expect(closing['status'], 'applied');
      expect(closing['approved_by'], 'adm');
      expect(closing['event_count'], 2);

      final seqs = db.select(
        'SELECT replay_seq FROM applied_events WHERE closing_id = ? '
        'ORDER BY replay_seq',
        [closingId],
      );
      expect(seqs.map((row) => row['replay_seq']).toList(), [1, 2]);
      final statuses = db.select(
        'SELECT status, replay_seq FROM staging_events ORDER BY event_id',
      );
      expect(statuses.every((row) => row['status'] == 'applied'), isTrue);

      final product = productRow(db, 'p-indomie');
      expect(product['stock_qty'], 25);
      expect(product['stock_value'], 75000);
      expect(readSetting(db, 'catalog_version'), '2');
      _expectIntegrity(db);
    });

    test('replay pembelian menulis dokumen purchases dan pemasok', () {
      final db = openDomainDb();
      addTearDown(db.close);
      seedSyncVector(db);
      final ids = syncIds(451);
      final closingId = ids.nextId();
      const t = '2026-12-23T01:00:00.000Z';
      db.execute(
        'INSERT INTO batch_closings (id, business_date, status, opened_by, '
        'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)',
        [closingId, syncBusinessDate, 'open', 'adm', t, t],
      );

      final purchaseId = ids.nextId();
      _stage(
        db,
        syncIndomiePurchaseRequest(
          eventId: purchaseId,
          supplierName: 'PT Sumber Rejeki',
        ),
      );
      final legacyId = ids.nextId();
      _stage(
        db,
        StageEventRequest(
          eventId: legacyId,
          deviceId: 'dev-gdg',
          eventType: 'purchase',
          businessDate: syncBusinessDate,
          createdAt: '2026-12-23T02:30:00.000Z',
          warehouseId: 'wh-01',
          payloadSha256: syncPayloadHash(legacyId),
          staffId: 'budi',
          totalBayar: 30000,
          lines: const [
            StageLineInput(
              lineNo: 1,
              conversionFactor: 1,
              qty: 10,
              unitPrice: 3000,
              productId: 'p-indomie',
              unitId: 'u-indomie-pcs',
            ),
          ],
        ),
      );

      runBatchClosing(
        db,
        BatchClosingRequest(
          closingId: closingId,
          businessDate: syncBusinessDate,
          approvedBy: 'adm',
        ),
        clock: fixtureClock(at: DateTime.utc(2026, 12, 23, 6)),
        ids: ids,
      );

      final purchase = db.select(
        'SELECT supplier_id, warehouse_id, staff_id, business_date, '
        'total_amount, source FROM purchases WHERE id = ?',
        [purchaseId],
      ).single;
      expect(purchase['warehouse_id'], 'wh-01');
      expect(purchase['staff_id'], 'budi');
      expect(purchase['business_date'], syncBusinessDate);
      expect(purchase['total_amount'], 124000);
      expect(purchase['source'], 'cw');
      final supplier = db.select(
        'SELECT s.name, s.is_active FROM suppliers s '
        'JOIN purchases p ON p.supplier_id = s.id WHERE p.id = ?',
        [purchaseId],
      ).single;
      expect(supplier['name'], 'PT Sumber Rejeki');
      expect(supplier['is_active'], 1);

      final items = db.select(
        'SELECT line_no, product_id, qty, conversion_factor, qty_base, '
        'unit_cost, line_total FROM purchase_items WHERE purchase_id = ?',
        [purchaseId],
      );
      expect(items.single['line_no'], 1);
      expect(items.single['product_id'], 'p-indomie');
      expect(items.single['qty'], 1);
      expect(items.single['conversion_factor'], 40);
      expect(items.single['qty_base'], 40);
      expect(items.single['unit_cost'], 124000);
      expect(items.single['line_total'], 124000);

      final legacy = db.select(
        'SELECT s.name FROM purchases p JOIN suppliers s '
        'ON s.id = p.supplier_id WHERE p.id = ?',
        [legacyId],
      ).single;
      expect(legacy['name'], 'Tanpa pemasok');
      _expectIntegrity(db);
    });

    test('barcode duplikat menggagalkan dan merollback seluruh batch', () {
      final db = openDomainDb();
      addTearDown(db.close);
      seedSyncVector(db);
      db.execute(
        'INSERT INTO product_units (id, product_id, name, barcode, '
        'conversion_factor, is_base_unit, created_at, updated_at) '
        "VALUES ('u-lain', 'p-indomie', 'lain', 'BC-DUP', 1, 0, "
        "'2026-12-22T00:00:00.000Z', '2026-12-22T00:00:00.000Z')",
      );
      final ids = syncIds(501);
      final purchaseId = ids.nextId();
      _stage(db, syncKopiPurchaseRequest(eventId: purchaseId));
      fixKopiConversionFactor(db);
      db.execute(
        'UPDATE staging_product_units SET barcode = ? WHERE id = ?',
        ['BC-DUP', syncKopiRencengUnitId],
      );
      final baseline = snapshotSync(db);

      final closingId = ids.nextId();
      expect(
        () => runBatchClosing(
          db,
          BatchClosingRequest(
            closingId: closingId,
            businessDate: syncBusinessDate,
            approvedBy: 'adm',
            productDecisions: {
              syncKopiTempProductId: StagingProductDecision.confirm(),
            },
          ),
          clock: fixtureClock(at: DateTime.utc(2026, 12, 23, 6)),
          ids: ids,
        ),
        throwsA(isA<Exception>()),
      );
      expect(snapshotSync(db), baseline);
      _expectIntegrity(db);
    });

    test('cache tidak sama dengan SUM mutasi menggagalkan batch', () {
      final db = openDomainDb();
      addTearDown(db.close);
      seedSyncVector(db);
      db.execute(
        'UPDATE products SET stock_qty = 21 WHERE id = ?',
        ['p-indomie'],
      );
      final ids = syncIds(601);
      _stage(
        db,
        syncSaleRequest(eventId: ids.nextId(), qty: 5, unitPrice: 3500),
      );
      final baseline = snapshotSync(db);

      Object? failure;
      try {
        runBatchClosing(
          db,
          BatchClosingRequest(
            closingId: ids.nextId(),
            businessDate: syncBusinessDate,
            approvedBy: 'adm',
          ),
          clock: fixtureClock(at: DateTime.utc(2026, 12, 23, 6)),
          ids: ids,
        );
      } catch (error) {
        failure = error;
      }
      expect(failure, isA<SyncReauditException>());
      expect((failure! as SyncReauditException).check, 'sum_qty');
      expect(snapshotSync(db), baseline);
      _expectIntegrity(db);
    });

    test('audit ulang menolak total bayar tidak sama dengan baris', () {
      final db = openDomainDb();
      addTearDown(db.close);
      seedSyncVector(db);
      final event = StagedEvent(
        eventId: 'ev-shape',
        deviceId: 'dev-ksr',
        eventType: 'sale',
        businessDate: syncBusinessDate,
        createdAt: '2026-12-23T04:00:00.000Z',
        warehouseId: 'wh-01',
        invoiceNumber: 'KSR1-261223-0002',
        staffId: 'siti',
        paymentMethod: 'cash',
        totalAmount: 87500,
        paidAmount: 100000,
        changeAmount: 1000,
        lines: const [
          StagedLine(
            lineNo: 1,
            conversionFactor: 1,
            qty: 25,
            unitPrice: 3500,
            lineTotal: 87500,
            productId: 'p-indomie',
            unitId: 'u-indomie-pcs',
          ),
        ],
      );
      Object? failure;
      try {
        runBatchReaudit(
          db,
          closingId: 'closing-x',
          appliedEvents: [event],
        );
      } catch (error) {
        failure = error;
      }
      expect(failure, isA<SyncReauditException>());
      expect((failure! as SyncReauditException).check, 'paid_total_change');

      final mismatch = StagedEvent(
        eventId: 'ev-shape-2',
        deviceId: 'dev-ksr',
        eventType: 'sale',
        businessDate: syncBusinessDate,
        createdAt: '2026-12-23T04:00:00.000Z',
        warehouseId: 'wh-01',
        invoiceNumber: 'KSR1-261223-0003',
        staffId: 'siti',
        paymentMethod: 'cash',
        totalAmount: 80000,
        paidAmount: 80000,
        changeAmount: 0,
        lines: const [
          StagedLine(
            lineNo: 1,
            conversionFactor: 1,
            qty: 25,
            unitPrice: 3500,
            lineTotal: 87500,
            productId: 'p-indomie',
            unitId: 'u-indomie-pcs',
          ),
        ],
      );
      Object? second;
      try {
        runBatchReaudit(
          db,
          closingId: 'closing-x',
          appliedEvents: [mismatch],
        );
      } catch (error) {
        second = error;
      }
      expect(second, isA<SyncReauditException>());
      expect((second! as SyncReauditException).check, 'sale_total_lines');
    });

    test('penolakan admin menyimpan alasan + audit tanpa buku besar', () {
      final db = openDomainDb();
      addTearDown(db.close);
      seedSyncVector(db);
      final ids = syncIds(701);
      final purchaseId = ids.nextId();
      _stage(db, syncKopiPurchaseRequest(eventId: purchaseId));
      fixKopiConversionFactor(db);
      final saleId = ids.nextId();
      _stage(db, syncSaleRequest(eventId: saleId, qty: 5, unitPrice: 3500));

      runBatchClosing(
        db,
        BatchClosingRequest(
          closingId: ids.nextId(),
          businessDate: syncBusinessDate,
          approvedBy: 'adm',
          productDecisions: {
            syncKopiTempProductId: StagingProductDecision.reject(
              rejectReason: 'Barang belum jelas',
            ),
          },
          rejectedEvents: {saleId: 'Salah input kasir'},
        ),
        clock: fixtureClock(at: DateTime.utc(2026, 12, 23, 6)),
        ids: ids,
      );

      final kopi = db.select(
        'SELECT status, reject_reason FROM staging_products WHERE id = ?',
        [syncKopiTempProductId],
      ).first;
      expect(kopi['status'], 'rejected');
      expect(kopi['reject_reason'], 'Barang belum jelas');

      final events = db.select(
        'SELECT event_id, status, reject_reason FROM staging_events '
        'WHERE event_id IN (?, ?)',
        [purchaseId, saleId],
      );
      for (final row in events) {
        expect(row['status'], 'rejected');
        expect((row['reject_reason'] as String).isNotEmpty, isTrue);
      }
      final saleRow = events.firstWhere(
        (row) => row['event_id'] == saleId,
      );
      expect(saleRow['reject_reason'], 'Salah input kasir');
      expect(syncCount(db, 'applied_events'), 0);
      expect(syncCount(db, 'transactions'), 0);
      expect(
        db.select(
          'SELECT COUNT(*) AS c FROM stock_movements '
          'WHERE movement_type IN (?, ?)',
          ['purchase', 'sale'],
        ).first['c'],
        0,
      );
      expect(
        db.select(
          'SELECT COUNT(*) AS c FROM audit_log WHERE event_type LIKE ?',
          ['staging_%'],
        ).first['c'],
        greaterThanOrEqualTo(3),
      );
      _expectIntegrity(db);
    });

    test('jenis event fase 2 masuk karantina, bukan buku besar', () {
      final db = openDomainDb();
      addTearDown(db.close);
      seedSyncVector(db);
      final ids = syncIds(801);
      final adjustmentId = ids.nextId();
      _stage(
        db,
        StageEventRequest(
          eventId: adjustmentId,
          deviceId: 'dev-gdg',
          eventType: 'adjustment',
          businessDate: syncBusinessDate,
          createdAt: '2026-12-23T05:00:00.000Z',
          warehouseId: 'wh-01',
          payloadSha256: syncPayloadHash(adjustmentId),
          staffId: 'budi',
          reason: 'Stock opname',
          lines: const [
            StageLineInput(
              lineNo: 1,
              conversionFactor: 1,
              qty: 2,
              unitPrice: 0,
              productId: 'p-indomie',
              unitId: 'u-indomie-pcs',
            ),
          ],
        ),
      );
      final result = runBatchClosing(
        db,
        BatchClosingRequest(
          closingId: ids.nextId(),
          businessDate: syncBusinessDate,
          approvedBy: 'adm',
        ),
        clock: fixtureClock(at: DateTime.utc(2026, 12, 23, 6)),
        ids: ids,
      );
      expect(result.appliedEvents, 0);
      expect(result.quarantinedEvents, 1);
      final row = db.select(
        'SELECT status, reject_reason FROM staging_events WHERE event_id = ?',
        [adjustmentId],
      ).first;
      expect(row['status'], 'quarantined');
      expect(row['reject_reason'], 'phase_not_enabled');
      expect(syncCount(db, 'applied_events'), 0);
      expect(productRow(db, 'p-indomie')['stock_qty'], 20);
      _expectIntegrity(db);
    });

    test('void_sale replay membalik transaksi dan mutasi', () {
      final db = openDomainDb();
      addTearDown(db.close);
      seedSyncVector(db);
      final ids = syncIds(951);
      final saleId = ids.nextId();
      final voidId = ids.nextId();
      _stage(
        db,
        syncSaleRequest(eventId: saleId, qty: 5, unitPrice: 3500),
      );
      _stage(
        db,
        StageEventRequest(
          eventId: voidId,
          deviceId: 'dev-ksr',
          eventType: 'void_sale',
          businessDate: syncBusinessDate,
          createdAt: '2026-12-23T04:10:00.000Z',
          warehouseId: 'wh-01',
          payloadSha256: syncPayloadHash(voidId),
          staffId: 'siti',
          voidRefId: saleId,
          reason: 'Salah input',
          lines: const [],
        ),
      );

      final result = runBatchClosing(
        db,
        BatchClosingRequest(
          closingId: ids.nextId(),
          businessDate: syncBusinessDate,
          approvedBy: 'adm',
        ),
        clock: fixtureClock(at: DateTime.utc(2026, 12, 23, 6)),
        ids: ids,
      );
      expect(result.appliedEvents, 2);
      final transaction = db.select(
        'SELECT status, approved_by, void_reason FROM transactions '
        'WHERE id = ?',
        [saleId],
      ).first;
      expect(transaction['status'], 'voided');
      expect(transaction['approved_by'], 'adm');
      expect(transaction['void_reason'], 'Salah input');
      final product = productRow(db, 'p-indomie');
      expect(product['stock_qty'], 20);
      expect(product['stock_value'], 60000);
      final seqs = db.select(
        'SELECT event_id, replay_seq FROM applied_events '
        'ORDER BY replay_seq',
      );
      expect(seqs.map((row) => row['event_id']).toList(), [saleId, voidId]);
      _expectIntegrity(db);
    });

    test('gabung barang resmi memakai alias dan replay ke ID resmi', () {
      final db = openDomainDb();
      addTearDown(db.close);
      seedSyncVector(db);
      final ids = syncIds(971);
      const tempProduct = '00000000-0000-7000-8000-0000000000b1';
      const tempBase = '00000000-0000-7000-8000-0000000000b2';
      const tempRenceng = '00000000-0000-7000-8000-0000000000b3';
      final purchaseId = ids.nextId();
      _stage(
        db,
        StageEventRequest(
          eventId: purchaseId,
          deviceId: 'dev-gdg',
          eventType: 'purchase',
          businessDate: syncBusinessDate,
          createdAt: '2026-12-23T02:00:00.000Z',
          warehouseId: 'wh-01',
          payloadSha256: syncPayloadHash(purchaseId),
          staffId: 'budi',
          totalBayar: 124000,
          lines: const [
            StageLineInput(
              lineNo: 1,
              conversionFactor: 40,
              qty: 1,
              unitPrice: 124000,
              tempProductId: tempProduct,
              tempUnitId: tempRenceng,
              unitName: 'renceng',
            ),
          ],
          product: const StageProductInput(
            tempProductId: tempProduct,
            name: 'Indomie Dus',
            units: [
              StageProductUnitInput(
                tempUnitId: tempBase,
                name: 'pcs',
                conversionFactor: 1,
                isBaseUnit: true,
              ),
              StageProductUnitInput(
                tempUnitId: tempRenceng,
                name: 'renceng',
                conversionFactor: 40,
                isBaseUnit: false,
              ),
            ],
          ),
        ),
      );

      runBatchClosing(
        db,
        BatchClosingRequest(
          closingId: ids.nextId(),
          businessDate: syncBusinessDate,
          approvedBy: 'adm',
          productDecisions: {
            tempProduct: StagingProductDecision.merge(
              officialProductId: 'p-indomie',
              unitAliases: const {
                tempBase: 'u-indomie-pcs',
                tempRenceng: 'u-indomie-dus',
              },
            ),
          },
        ),
        clock: fixtureClock(at: DateTime.utc(2026, 12, 23, 6)),
        ids: ids,
      );

      final product = productRow(db, 'p-indomie');
      expect(product['stock_qty'], 60);
      expect(product['stock_value'], 184000);
      expect(
        db.select(
          'SELECT COUNT(*) AS c FROM temp_entity_aliases',
        ).first['c'],
        3,
      );
      final stagingProduct = db.select(
        'SELECT status, official_product_id FROM staging_products '
        'WHERE id = ?',
        [tempProduct],
      ).first;
      expect(stagingProduct['status'], 'merged');
      expect(stagingProduct['official_product_id'], 'p-indomie');
      _expectIntegrity(db);
    });

    test('event clock_skew dikarantina dengan audit', () {
      final db = openDomainDb();
      addTearDown(db.close);
      seedSyncVector(db);
      final ids = syncIds(901);
      final saleId = ids.nextId();
      final result = _stage(
        db,
        syncSaleRequest(
          eventId: saleId,
          qty: 1,
          unitPrice: 3500,
          receivedAt: '2026-12-23T05:00:00.000Z',
        ),
      );
      expect(result.status, 'quarantined');
      expect(result.quarantineReason, 'clock_skew');
      expect(
        db.select(
          'SELECT COUNT(*) AS c FROM audit_log WHERE event_type = ? '
          'AND entity_id = ?',
          ['staging_event_quarantined', saleId],
        ).first['c'],
        1,
      );
      expect(productRow(db, 'p-indomie')['stock_qty'], 20);
    });
  });
}

/// Memarkir event memakai jam `created_at` supaya tidak tersaring clock_skew.
StageEventResult _stage(Database db, StageEventRequest request) => stageEvent(
  db,
  request,
  clock: fixtureClock(at: DateTime.parse(request.createdAt)),
);

Map<String, Object?> _runVector({required bool ksrFirst}) {
  final db = openDomainDb();
  addTearDown(db.close);
  seedSyncVector(db);
  final ids = syncIds(ksrFirst ? 201 : 202);
  final saleId = ids.nextId();
  final purchaseId = ids.nextId();
  final kopiId = ids.nextId();
  final clock = fixtureClock(at: DateTime.utc(2026, 12, 23, 6));

  if (ksrFirst) {
    _stage(db, syncSaleRequest(eventId: saleId, qty: 25, unitPrice: 3500));
    _stage(db, syncSaleRequest(eventId: saleId, qty: 25, unitPrice: 3500));
    _stage(db, syncIndomiePurchaseRequest(eventId: purchaseId));
    _stage(db, syncKopiPurchaseRequest(eventId: kopiId));
  } else {
    _stage(db, syncIndomiePurchaseRequest(eventId: purchaseId));
    _stage(db, syncKopiPurchaseRequest(eventId: kopiId));
    _stage(db, syncKopiPurchaseRequest(eventId: kopiId));
    _stage(db, syncSaleRequest(eventId: saleId, qty: 25, unitPrice: 3500));
  }
  fixKopiConversionFactor(db);

  expect(
    db.select(
      'SELECT COUNT(*) AS c FROM staging_events WHERE event_id = ?',
      [saleId],
    ).first['c'],
    1,
  );

  final closingId = ids.nextId();
  runBatchClosing(
    db,
    BatchClosingRequest(
      closingId: closingId,
      businessDate: syncBusinessDate,
      approvedBy: 'adm',
      productDecisions: {
        syncKopiTempProductId: StagingProductDecision.confirm(),
      },
    ),
    clock: clock,
    ids: ids,
  );

  final indomie = productRow(db, 'p-indomie');
  final kopi = productRow(db, syncKopiTempProductId);
  final saleChange = db.select(
    'SELECT value_delta FROM stock_movements WHERE movement_type = ?',
    ['sale'],
  ).first['value_delta'] as int;
  final saleCost = -saleChange;
  final totalInventory = db.select(
    'SELECT SUM(stock_value) AS total FROM products',
  ).first['total'] as int;
  final applied = db.select(
    'SELECT replay_seq FROM applied_events WHERE closing_id = ? '
    'ORDER BY replay_seq',
    [closingId],
  );
  final saleApplied = db.select(
    'SELECT COUNT(*) AS c FROM applied_events WHERE event_id = ?',
    [saleId],
  ).first['c'];

  final sums = db.select(
    'SELECT COALESCE(SUM(qty_delta), 0) AS q, '
    'COALESCE(SUM(value_delta), 0) AS v FROM stock_movements '
    'WHERE product_id = ?',
    ['p-indomie'],
  ).first;
  expect(sums['q'], indomie['stock_qty']);
  expect(sums['v'], indomie['stock_value']);
  _expectIntegrity(db);

  return {
    'indomie_qty': indomie['stock_qty'],
    'indomie_value': indomie['stock_value'],
    'indomie_last_cost': indomie['last_cost'],
    'kopi_qty': kopi['stock_qty'],
    'kopi_value': kopi['stock_value'],
    'kopi_last_cost': kopi['last_cost'],
    'total_inventory': totalInventory,
    'sale_cost': saleCost,
    'gross_profit': 87500 - saleCost,
    'sale_event_count': saleApplied,
    'applied_event_count': applied.length,
    'catalog_version': int.parse(readSetting(db, 'catalog_version')!),
    'replay_seq': applied.map((row) => row['replay_seq']).join(','),
  };
}

void _expectIntegrity(Database db) {
  expect(
    db.select('PRAGMA integrity_check').first.values.first,
    'ok',
  );
  expect(db.select('PRAGMA foreign_key_check'), isEmpty);
}
