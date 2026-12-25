import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/device_signing.dart';
import 'package:kasir_app/core/crypto/hex_codec.dart';
import 'package:kasir_app/core/db/temp/temp_database.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/services/cw_pos_service.dart';
import 'package:kasir_app/domain/sync/batch_closing.dart';
import 'package:kasir_app/domain/sync/catalog_sync.dart';
import 'package:kasir_app/domain/sync/sync_errors.dart';
import 'package:kasir_app/domain/sync/sync_export.dart';
import 'package:kasir_app/domain/sync/sync_import.dart';
import 'package:sqlite3/sqlite3.dart';

import '../_support.dart';
import '../cw_support.dart';
import 'sync_support.dart';

const String _pairedAt = '2026-12-22T00:00:00.000Z';

void main() {
  late Directory dir;
  late String cashierPath;
  late String warehousePath;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('posarus_sync_cycle_test_');
    cashierPath = '${dir.path}${Platform.pathSeparator}cashier.db';
    warehousePath = '${dir.path}${Platform.pathSeparator}warehouse.db';
  });

  tearDown(() {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });

  test('AT-07 siklus penuh: jual gudang -> paket -> closing -> katalog', () async {
    final main = openDomainDb();
    addTearDown(main.close);
    seedSyncVector(main);
    final ksrKey = await _installKey(main, 'dev-ksr', 1);
    addTearDown(ksrKey.destroy);
    final gdgKey = await _installKey(main, 'dev-gdg', 2);
    addTearDown(gdgKey.destroy);

    final eventClock = Clock.fixed(DateTime.utc(2026, 12, 23, 4));
    final importClock = Clock.fixed(DateTime.utc(2026, 12, 23, 4, 5));

    final warehouse = openCwDb(warehousePath);
    addTearDown(warehouse.close);
    seedCwSettings(
      warehouse,
      role: 'warehouse',
      deviceCode: 'GDG1',
    );
    _insertStaff(warehouse, id: 'budi', name: 'Budi', role: 'warehouse');
    seedCwCatalog(
      warehouse,
      productId: 'p-indomie',
      unitId: 'u-indomie-pcs',
      name: 'Indomie Goreng',
      sellPrice: 3500,
    );
    warehouse.execute(
      'INSERT INTO catalog_items (id, product_id, name, conversion_factor, '
      'is_base_unit, sell_price, created_at, updated_at) '
      "VALUES ('u-indomie-dus', 'p-indomie', 'dus', 40, 0, 136000, ?, ?)",
      [cwFixtureTime, cwFixtureTime],
    );
    final purchase = await postCwPurchase(
      warehouse,
      CwPurchaseRequest(
        supplierName: 'Pemasok Uji',
        deviceId: 'dev-gdg',
        staffId: 'budi',
        warehouseId: 'wh-01',
        totalBayar: 124000,
        businessDate: syncBusinessDate,
        createdAt: '2026-12-23T04:00:00.000Z',
        lines: const [
          CwPurchaseLineInput(
            qty: 1,
            conversionFactor: 40,
            unitPrice: 124000,
            productId: 'p-indomie',
            unitId: 'u-indomie-dus',
          ),
        ],
      ),
      clock: eventClock,
      ids: fixtureIds(clock: eventClock, seed: 11),
    );

    final cashier = openCwDb(cashierPath);
    addTearDown(cashier.close);
    seedCwSettings(cashier, role: 'cashier');
    _insertStaff(cashier, id: 'siti', name: 'Siti', role: 'cashier');
    seedCwCatalog(
      cashier,
      productId: 'p-indomie',
      unitId: 'u-indomie-pcs',
      name: 'Indomie Goreng',
      sellPrice: 3500,
    );
    final sale = await postCwSale(
      cashier,
      CwSaleRequest(
        deviceId: 'dev-ksr',
        staffId: 'siti',
        warehouseId: 'wh-01',
        paymentMethod: 'cash',
        paidAmount: 100000,
        businessDate: syncBusinessDate,
        createdAt: '2026-12-23T04:00:00.000Z',
        lines: const [
          CwSaleLineInput(
            productId: 'p-indomie',
            unitId: 'u-indomie-pcs',
            qty: 25,
          ),
        ],
      ),
      clock: eventClock,
      ids: fixtureIds(clock: eventClock, seed: 12),
    );
    expect(sale.totalAmount, 87500);
    expect(sale.changeAmount, 12500);

    final purchasePacket = await sealPendingDevicePacket(
      warehouse,
      deviceKey: gdgKey,
      pairingSecret: hexToBytes('b' * 64),
      appVersion: '0.13.0-alpha',
      businessDate: syncBusinessDate,
      clock: importClock,
    );
    expect(purchasePacket.eventCount, 1);
    expect(purchasePacket.deviceCode, 'GDG1');

    final salePacket = await sealPendingDevicePacket(
      cashier,
      deviceKey: ksrKey,
      pairingSecret: hexToBytes('a' * 64),
      appVersion: '0.13.0-alpha',
      businessDate: syncBusinessDate,
      clock: importClock,
    );
    expect(salePacket.eventCount, 1);

    final purchaseImported = await importSyncEnvelope(
      main,
      purchasePacket.bytes,
      clock: importClock,
    );
    final saleImported = await importSyncEnvelope(
      main,
      salePacket.bytes,
      clock: importClock,
    );
    expect(purchaseImported.staged, 1);
    expect(saleImported.staged, 1);
    expect(
      main
          .select(
            "SELECT supplier_name FROM staging_events "
            "WHERE event_type = 'purchase'",
          )
          .first['supplier_name'],
      'Pemasok Uji',
    );
    expect(
      main.select('SELECT COUNT(*) AS c FROM transactions').first['c'],
      0,
    );

    final closingId = syncIds(301).nextId();
    final closing = runBatchClosing(
      main,
      BatchClosingRequest(
        closingId: closingId,
        businessDate: syncBusinessDate,
        approvedBy: 'adm',
      ),
      clock: importClock,
      ids: syncIds(302),
    );
    expect(closing.appliedEvents, 2);
    expect(closing.catalogVersion, 2);
    expect(
      main
          .select(
            'SELECT s.name FROM purchases p JOIN suppliers s '
            'ON s.id = p.supplier_id',
          )
          .first['name'],
      'Pemasok Uji',
    );

    final indomie = main
        .select('SELECT stock_qty, stock_value FROM products WHERE id = ?', [
          'p-indomie',
        ])
        .first;
    expect(indomie['stock_qty'], 35);
    expect(indomie['stock_value'], 107333);

    final saleChange = main
        .select(
          'SELECT value_delta FROM stock_movements WHERE movement_type = ?',
          ['sale'],
        )
        .first['value_delta'] as int;
    expect(87500 + saleChange, 10833);

    final snapshot = buildCatalogSnapshot(
      main,
      sentEventIds: [purchase.eventId, sale.eventId],
      closingId: closingId,
      sentAt: '2026-12-23T04:20:00.000Z',
    );
    expect(snapshot.catalogVersion, 2);
    expect(snapshot.sentEvents, hasLength(2));
    final payload = snapshot.toPayload();

    final cashierApplied = applyCatalogPayload(cashier, payload);
    expect(cashierApplied.purgedEvents, 1);
    expect(cashierApplied.catalogVersion, 2);
    expect(readTemporarySetting(cashier, 'catalog_version'), '2');
    expect(_count(cashier, 'pending_events'), 0);
    expect(_count(cashier, 'pending_event_lines'), 0);
    expect(
      cashier
          .select('SELECT qty_snapshot FROM catalog_products WHERE id = ?', [
            'p-indomie',
          ])
          .first['qty_snapshot'],
      35,
    );

    final warehouseApplied = applyCatalogPayload(warehouse, payload);
    expect(warehouseApplied.purgedEvents, 1);
    expect(_count(warehouse, 'pending_events'), 0);

    final again = await importSyncEnvelope(
      main,
      salePacket.bytes,
      clock: importClock,
    );
    expect(again.staged, 0);
    expect(again.duplicated, 1);
  });

  test('pembuat paket menolak berkas tanpa identitas dan antrean kosong', () async {
    final key = await DeviceSigningKey.generate();
    addTearDown(key.destroy);
    final temp = openCwDb('${dir.path}${Platform.pathSeparator}cashier.db');
    addTearDown(temp.close);

    await expectLater(
      sealPendingDevicePacket(
        temp,
        deviceKey: key,
        pairingSecret: List<int>.filled(32, 1),
        appVersion: '0.13.0-alpha',
        businessDate: syncBusinessDate,
      ),
      throwsA(isA<SyncValidationException>()),
    );

    seedCwSettings(temp, role: 'cashier');
    await expectLater(
      sealPendingDevicePacket(
        temp,
        deviceKey: key,
        pairingSecret: List<int>.filled(32, 1),
        appVersion: '0.13.0-alpha',
        businessDate: syncBusinessDate,
      ),
      throwsA(isA<SyncValidationException>()),
    );
  });
}

Future<DeviceSigningKey> _installKey(Database db, String deviceId, int seed) async {
  final key = await DeviceSigningKey.fromSeed(
    List<int>.generate(32, (index) => (index + seed) & 0xFF),
  );
  db.execute(
    'UPDATE paired_devices SET sign_public_key = ?, paired_at = ? WHERE id = ?',
    [key.publicKeyHex, _pairedAt, deviceId],
  );
  return key;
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
    [
      id,
      name,
      role,
      base64Encode(Uint8List(32)),
      base64Encode(Uint8List(16)),
      cwFixtureTime,
      cwFixtureTime,
    ],
  );
}

int _count(Database db, String table) =>
    db.select('SELECT COUNT(*) AS c FROM $table').first['c'] as int;
