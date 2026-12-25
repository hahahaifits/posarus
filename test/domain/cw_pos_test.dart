import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/db/temp/temp_database.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/services/cw_pos_facade.dart';
import 'package:kasir_app/domain/services/cw_pos_service.dart';
import 'package:kasir_app/domain/services/cw_temp_db_service.dart';
import 'package:kasir_app/domain/services/domain_errors.dart';
import 'package:sqlite3/sqlite3.dart';

import '../db/_support.dart';
import 'cw_support.dart';
import '_support.dart';

void main() {
  late Directory dir;
  late String cashierPath;
  late String warehousePath;

  final clock = Clock.fixed(DateTime.utc(2026, 12, 23, 4));

  setUp(() {
    dir = Directory.systemTemp.createTempSync('posarus_cw_pos_test_');
    cashierPath = '${dir.path}${Platform.pathSeparator}cashier.db';
    warehousePath = '${dir.path}${Platform.pathSeparator}warehouse.db';
  });

  tearDown(() {
    deleteDbFiles(cashierPath);
    deleteDbFiles(warehousePath);
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });

  test('postCwSale menulis pending_events tanpa buku besar', () async {
    final db = openCwDb(cashierPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');
    _insertStaff(db, id: 'st-ksr', name: 'Kasir', role: 'cashier');
    seedCwCatalog(
      db,
      productId: 'p-indomie',
      unitId: 'u-indomie-pcs',
      name: 'Indomie',
      sellPrice: 3500,
    );

    final result = await postCwSale(
      db,
      const CwSaleRequest(
        deviceId: 'dev-ksr',
        staffId: 'st-ksr',
        warehouseId: 'wh-01',
        paymentMethod: 'cash',
        paidAmount: 100000,
        lines: [
          CwSaleLineInput(
            productId: 'p-indomie',
            unitId: 'u-indomie-pcs',
            qty: 25,
          ),
        ],
      ),
      clock: clock,
      ids: fixtureIds(clock: clock),
    );

    expect(result.invoiceNumber, 'KSR1-261223-0001');
    expect(result.totalAmount, 87500);
    expect(result.changeAmount, 12500);

    final event = db.select(
      'SELECT event_type, business_date, staff_id, total_amount, paid_amount, '
      'change_amount, payload_sha256 FROM pending_events',
    ).single;
    expect(event['event_type'], 'sale');
    expect(event['business_date'], '2026-12-23');
    expect(event['staff_id'], 'st-ksr');
    expect(event['total_amount'], 87500);
    expect(event['paid_amount'], 100000);
    expect(event['change_amount'], 12500);
    expect((event['payload_sha256'] as String).length, 64);

    final line = db.select(
      'SELECT product_id, unit_id, qty, unit_price, line_total '
      'FROM pending_event_lines',
    ).single;
    expect(line['product_id'], 'p-indomie');
    expect(line['unit_id'], 'u-indomie-pcs');
    expect(line['qty'], 25);
    expect(line['unit_price'], 3500);
    expect(line['line_total'], 87500);

    final second = await postCwSale(
      db,
      const CwSaleRequest(
        deviceId: 'dev-ksr',
        staffId: 'st-ksr',
        warehouseId: 'wh-01',
        paymentMethod: 'cash',
        paidAmount: 17500,
        lines: [
          CwSaleLineInput(
            productId: 'p-indomie',
            unitId: 'u-indomie-pcs',
            qty: 5,
          ),
        ],
      ),
      clock: clock,
      ids: fixtureIds(clock: clock, seed: 8),
    );
    expect(second.invoiceNumber, 'KSR1-261223-0002');
    expect(second.changeAmount, 0);
  });

  test('zona waktu kosong memakai +07:00 agar penjualan tetap jalan', () async {
    final db = openCwDb(cashierPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');
    db.execute('DELETE FROM local_settings WHERE "key" = ?', [
      'store_timezone',
    ]);
    _insertStaff(db, id: 'st-ksr', name: 'Kasir', role: 'cashier');
    seedCwCatalog(
      db,
      productId: 'p-indomie',
      unitId: 'u-indomie-pcs',
      name: 'Indomie',
      sellPrice: 3500,
    );
    writeTemporarySetting(
      db,
      key: 'device_id',
      value: 'dev-ksr',
      updatedAt: cwFixtureTime,
    );
    writeTemporarySetting(
      db,
      key: 'warehouse_id',
      value: 'wh-01',
      updatedAt: cwFixtureTime,
    );

    final result = await postCwSale(
      db,
      const CwSaleRequest(
        deviceId: 'dev-ksr',
        staffId: 'st-ksr',
        warehouseId: 'wh-01',
        paymentMethod: 'cash',
        paidAmount: 5000,
        lines: [
          CwSaleLineInput(
            productId: 'p-indomie',
            unitId: 'u-indomie-pcs',
            qty: 1,
          ),
        ],
      ),
      clock: clock,
      ids: fixtureIds(clock: clock, seed: 12),
    );

    expect(result.invoiceNumber, 'KSR1-261223-0001');
    expect(result.changeAmount, 1500);
    expect(resolveCwStoreTimezone(db), '+07:00');

    final facade = CwPosFacade(
      temp: CwTempDb(role: 'cashier', path: cashierPath, database: db),
      clock: clock,
      ids: fixtureIds(clock: clock, seed: 13),
    );
    expect(facade.businessDateNow(), '2026-12-23');
  });

  test('postCwSale menolak bayar kurang dan barang belum resmi', () async {
    final db = openCwDb(cashierPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');
    _insertStaff(db, id: 'st-ksr', name: 'Kasir', role: 'cashier');
    seedCwCatalog(
      db,
      productId: 'p-indomie',
      unitId: 'u-indomie-pcs',
      name: 'Indomie',
      sellPrice: 3500,
    );
    seedCwCatalog(
      db,
      productId: 'p-kopi',
      unitId: 'u-kopi-pcs',
      name: 'Kopi',
      sellPrice: 7000,
      status: 'local_temp',
    );

    await expectLater(
      postCwSale(
        db,
        const CwSaleRequest(
          deviceId: 'dev-ksr',
          staffId: 'st-ksr',
          warehouseId: 'wh-01',
          paymentMethod: 'cash',
          paidAmount: 1000,
          lines: [
            CwSaleLineInput(
              productId: 'p-indomie',
              unitId: 'u-indomie-pcs',
              qty: 1,
            ),
          ],
        ),
        clock: clock,
      ),
      throwsA(isA<DomainValidationException>()),
    );

    await expectLater(
      postCwSale(
        db,
        const CwSaleRequest(
          deviceId: 'dev-ksr',
          staffId: 'st-ksr',
          warehouseId: 'wh-01',
          paymentMethod: 'cash',
          paidAmount: 7000,
          lines: [
            CwSaleLineInput(
              productId: 'p-kopi',
              unitId: 'u-kopi-pcs',
              qty: 1,
            ),
          ],
        ),
        clock: clock,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    expect(
      db.select('SELECT COUNT(*) AS c FROM pending_events').first['c'],
      0,
    );
  });

  test('postCwSale menolak berkas Gudang', () async {
    final db = openCwDb(warehousePath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'warehouse', deviceCode: 'GDG1');
    _insertStaff(db, id: 'st-gdg', name: 'Gudang', role: 'warehouse');

    await expectLater(
      postCwSale(
        db,
        const CwSaleRequest(
          deviceId: 'dev-gdg',
          staffId: 'st-gdg',
          warehouseId: 'wh-01',
          paymentMethod: 'cash',
          paidAmount: 0,
          lines: [
            CwSaleLineInput(
              productId: 'p-x',
              unitId: 'u-x',
              qty: 1,
            ),
          ],
        ),
        clock: clock,
      ),
      throwsA(isA<DomainAuthorizationException>()),
    );
  });

  test('postCwPurchase mengusulkan barang baru local_temp', () async {
    final db = openCwDb(warehousePath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'warehouse', deviceCode: 'GDG1');
    _insertStaff(db, id: 'st-gdg', name: 'Gudang', role: 'warehouse');

    final result = await postCwPurchase(
      db,
      const CwPurchaseRequest(
        supplierName: 'Pemasok Uji',
        deviceId: 'dev-gdg',
        staffId: 'st-gdg',
        warehouseId: 'wh-01',
        totalBayar: 200000,
        newProduct: CwNewProductInput(
          tempProductId: 'tmp-kopi',
          name: 'Kopi Kapal Api',
          units: [
            CwNewUnitInput(
              tempUnitId: 'tmp-kopi-pcs',
              name: 'pcs',
              conversionFactor: 1,
              isBaseUnit: true,
            ),
          ],
        ),
        lines: [
          CwPurchaseLineInput(
            tempProductId: 'tmp-kopi',
            tempUnitId: 'tmp-kopi-pcs',
            unitName: 'pcs',
            conversionFactor: 1,
            qty: 30,
            unitPrice: 6667,
          ),
        ],
      ),
      clock: clock,
      ids: fixtureIds(clock: clock),
    );

    final product = db.select(
      'SELECT name, status FROM catalog_products',
    ).single;
    expect(product['name'], 'Kopi Kapal Api');
    expect(product['status'], 'local_temp');

    final event = db.select(
      'SELECT event_type, total_bayar, staff_id FROM pending_events',
    ).single;
    expect(event['event_type'], 'purchase');
    expect(event['total_bayar'], 200000);
    expect(event['staff_id'], 'st-gdg');

    final line = db.select(
      'SELECT product_id, temp_product_id, temp_unit_id, qty, unit_price '
      'FROM pending_event_lines',
    ).single;
    expect(line['product_id'], isNull);
    expect(line['temp_product_id'], 'tmp-kopi');
    expect(line['temp_unit_id'], 'tmp-kopi-pcs');
    expect(line['qty'], 30);
    expect(line['unit_price'], 6667);
    expect(result.eventId, isNotEmpty);
  });

  test('postCwPurchase menolak faktor baris beda dengan usulan', () async {
    final db = openCwDb(warehousePath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'warehouse', deviceCode: 'GDG1');
    _insertStaff(db, id: 'st-gdg', name: 'Gudang', role: 'warehouse');

    await expectLater(
      postCwPurchase(
        db,
        const CwPurchaseRequest(
          supplierName: 'Pemasok Uji',
          deviceId: 'dev-gdg',
          staffId: 'st-gdg',
          warehouseId: 'wh-01',
          totalBayar: 240000,
          newProduct: CwNewProductInput(
            tempProductId: 'tmp-kopi',
            name: 'Kopi Kapal Api',
            units: [
              CwNewUnitInput(
                tempUnitId: 'tmp-kopi-renceng',
                name: 'renceng',
                conversionFactor: 1,
                isBaseUnit: true,
              ),
            ],
          ),
          lines: [
            CwPurchaseLineInput(
              tempProductId: 'tmp-kopi',
              tempUnitId: 'tmp-kopi-renceng',
              unitName: 'renceng',
              conversionFactor: 12,
              qty: 3,
              unitPrice: 66667,
            ),
          ],
        ),
        clock: clock,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    expect(
      db.select('SELECT COUNT(*) AS c FROM catalog_products').first['c'],
      0,
    );
  });

  test('postCwPurchase menolak berkas kasir', () async {
    final db = openCwDb(cashierPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');
    _insertStaff(db, id: 'st-ksr', name: 'Kasir', role: 'cashier');

    await expectLater(
      postCwPurchase(
        db,
        const CwPurchaseRequest(
          supplierName: 'Pemasok Uji',
          deviceId: 'dev-ksr',
          staffId: 'st-ksr',
          warehouseId: 'wh-01',
          totalBayar: 0,
          lines: [
            CwPurchaseLineInput(
              productId: 'p-x',
              unitId: 'u-x',
              conversionFactor: 1,
              qty: 1,
              unitPrice: 0,
            ),
          ],
        ),
        clock: clock,
      ),
      throwsA(isA<DomainAuthorizationException>()),
    );
  });

  test('postCwVoidSale mencatat void tanpa baris item', () async {
    final db = openCwDb(cashierPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');
    _insertStaff(db, id: 'st-ksr', name: 'Kasir', role: 'cashier');
    seedCwCatalog(
      db,
      productId: 'p-indomie',
      unitId: 'u-indomie-pcs',
      name: 'Indomie',
      sellPrice: 3500,
    );
    final sale = await postCwSale(
      db,
      const CwSaleRequest(
        deviceId: 'dev-ksr',
        staffId: 'st-ksr',
        warehouseId: 'wh-01',
        paymentMethod: 'cash',
        paidAmount: 3500,
        lines: [
          CwSaleLineInput(
            productId: 'p-indomie',
            unitId: 'u-indomie-pcs',
            qty: 1,
          ),
        ],
      ),
      clock: clock,
      ids: fixtureIds(clock: clock),
    );

    final voidEvent = await postCwVoidSale(
      db,
      CwVoidRequest(
        deviceId: 'dev-ksr',
        staffId: 'st-ksr',
        warehouseId: 'wh-01',
        voidRefId: sale.eventId,
        reason: 'Salah input',
      ),
      clock: clock,
      ids: fixtureIds(clock: clock, seed: 9),
    );
    expect(voidEvent.eventId, isNotEmpty);

    final event = db.select(
      "SELECT event_type, void_ref_id, reason FROM pending_events "
      "WHERE event_type = 'void_sale'",
    ).single;
    expect(event['event_type'], 'void_sale');
    expect(event['void_ref_id'], sale.eventId);
    expect(event['reason'], 'Salah input');
    expect(
      db.select(
        'SELECT COUNT(*) AS c FROM pending_event_lines WHERE event_id = ?',
        [voidEvent.eventId],
      ).first['c'],
      0,
    );

    await expectLater(
      postCwVoidSale(
        db,
        CwVoidRequest(
          deviceId: 'dev-ksr',
          staffId: 'st-ksr',
          warehouseId: 'wh-01',
          voidRefId: sale.eventId,
          reason: 'Hari lain',
          createdAt: '2026-12-24T04:00:00.000Z',
        ),
        clock: clock,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    await expectLater(
      postCwVoidSale(
        db,
        CwVoidRequest(
          deviceId: 'dev-ksr',
          staffId: 'st-ksr',
          warehouseId: 'wh-01',
          voidRefId: sale.eventId,
          reason: 'Dobel',
        ),
        clock: clock,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    await expectLater(
      postCwVoidSale(
        db,
        const CwVoidRequest(
          deviceId: 'dev-ksr',
          staffId: 'st-ksr',
          warehouseId: 'wh-01',
          voidRefId: 'ev-tidak-ada',
          reason: 'Asal',
        ),
        clock: clock,
      ),
      throwsA(isA<DomainValidationException>()),
    );
  });
}

void _insertStaff(
  Database db, {
  required String id,
  required String name,
  required String role,
}) {
  db.execute(
    'INSERT INTO local_staff (id, name, role, pin_hash, pin_salt, '
    'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
    [id, name, role, base64Encode(List<int>.filled(32, 0)), base64Encode(List<int>.filled(16, 0)), cwFixtureTime, cwFixtureTime],
  );
}
