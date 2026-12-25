/// Helper bersama tes `test/domain/sync/` (ADR `0006`, AT-08/AT-09).
library;

import 'dart:math';

import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/core/utils/id_gen.dart';
import 'package:kasir_app/domain/services/post_adjustment.dart';
import 'package:kasir_app/domain/sync/staging_store.dart';
import 'package:sqlite3/sqlite3.dart';

import '../_support.dart';

/// Tanggal kerja vektor terkunci pemilik (AT-08).
const String syncBusinessDate = '2026-12-23';

/// Waktu awal stok Indomie sebelum vektor.
final DateTime syncSeedDate = DateTime.utc(2026, 12, 22);

/// Generator UUIDv7 stabil untuk id perangkat/event.
UuidV7Generator syncIds(int seed) => UuidV7Generator(
  random: Random(seed),
  clock: Clock.fixed(DateTime.utc(2026, 12, 23, 1)),
);

/// Payload hash 64 hex huruf kecil (bentuk wajib `staging_events`).
String syncPayloadHash(String label) {
  final base = label.codeUnits.fold<int>(0, (sum, code) => sum + code);
  final hex = base.toRadixString(16).padLeft(2, '0');
  return (hex * 32).substring(0, 64);
}

/// Mengisi master vektor AT-08: Indomie 20 pcs / 60000, perangkat GDG+KSR.
void seedSyncVector(Database db) {
  const t = '2026-12-22T00:00:00.000Z';
  db.execute(
    'INSERT INTO products (id, name, is_active, cost_known, stock_qty, '
    'stock_value, last_cost, created_at, updated_at) '
    "VALUES ('p-indomie', 'Indomie Goreng', 1, 0, 0, 0, 0, ?, ?)",
    [t, t],
  );
  db.execute(
    'INSERT INTO product_units (id, product_id, name, conversion_factor, '
    'is_base_unit, sell_price, created_at, updated_at) '
    "VALUES ('u-indomie-pcs', 'p-indomie', 'pcs', 1, 1, 3500, ?, ?)",
    [t, t],
  );
  db.execute(
    'INSERT INTO product_units (id, product_id, name, conversion_factor, '
    'is_base_unit, sell_price, created_at, updated_at) '
    "VALUES ('u-indomie-dus', 'p-indomie', 'dus', 40, 0, 136000, ?, ?)",
    [t, t],
  );
  db.execute(
    'INSERT INTO warehouses (id, name, is_default, is_active, created_at, '
    'updated_at) VALUES (?, ?, 1, 1, ?, ?)',
    ['wh-01', 'Gudang Utama', t, t],
  );
  db.execute(
    'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
    'failed_attempts, locked_until, is_active, created_at, updated_at) '
    "VALUES ('adm', 'ADM', 'owner', 'h', 's', 0, NULL, 1, ?, ?)",
    [t, t],
  );
  db.execute(
    'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
    'failed_attempts, locked_until, is_active, created_at, updated_at) '
    "VALUES ('siti', 'Siti', 'cashier', 'h', 's', 0, NULL, 1, ?, ?)",
    [t, t],
  );
  db.execute(
    'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
    'failed_attempts, locked_until, is_active, created_at, updated_at) '
    "VALUES ('budi', 'Budi', 'warehouse', 'h', 's', 0, NULL, 1, ?, ?)",
    [t, t],
  );
  db.execute(
    'INSERT INTO paired_devices (id, device_code, label, allowed_role, '
    'warehouse_id, sign_algo, sign_public_key, pairing_secret, paired_at, '
    'revoked_at, last_event_at, created_at, updated_at) '
    "VALUES ('dev-ksr', 'KSR1', 'Kasir', 'cashier', 'wh-01', 'ed25519', "
    'NULL, ?, NULL, NULL, NULL, ?, ?)',
    ['a' * 64, t, t],
  );
  db.execute(
    'INSERT INTO paired_devices (id, device_code, label, allowed_role, '
    'warehouse_id, sign_algo, sign_public_key, pairing_secret, paired_at, '
    'revoked_at, last_event_at, created_at, updated_at) '
    "VALUES ('dev-gdg', 'GDG1', 'Gudang', 'warehouse', 'wh-01', 'ed25519', "
    'NULL, ?, NULL, NULL, NULL, ?, ?)',
    ['b' * 64, t, t],
  );
  db.execute(
    'INSERT INTO settings (id, "key", value, updated_at) '
    "VALUES ('set-device', 'device_code', 'AB12', ?)",
    [t],
  );
  db.execute(
    'INSERT INTO settings (id, "key", value, updated_at) '
    "VALUES ('set-tz', 'store_timezone', 'Asia/Jakarta', ?)",
    [t],
  );
  db.execute(
    'INSERT INTO settings (id, "key", value, updated_at) '
    "VALUES ('set-seq', 'last_invoice_seq', '0', ?)",
    [t],
  );

  final ids = syncIds(101);
  postOpeningStock(
    db,
    PostOpeningRequest(
      openingRefId: ids.nextId(),
      warehouseId: 'wh-01',
      productId: 'p-indomie',
      qty: 20,
      totalValue: 60000,
      createdBy: 'adm',
    ),
    clock: Clock.fixed(syncSeedDate),
    ids: ids,
  );
}

/// Satu baris jual Indomie 25 pcs (AT-08).
StageEventRequest syncSaleRequest({
  required String eventId,
  required int qty,
  required int unitPrice,
  String invoiceNumber = 'KSR1-261223-0001',
  String createdAt = '2026-12-23T04:00:00.000Z',
  String? receivedAt,
}) {
  final total = qty * unitPrice;
  return StageEventRequest(
    eventId: eventId,
    deviceId: 'dev-ksr',
    eventType: 'sale',
    businessDate: syncBusinessDate,
    createdAt: createdAt,
    receivedAt: receivedAt,
    warehouseId: 'wh-01',
    payloadSha256: syncPayloadHash(eventId),
    staffId: 'siti',
    invoiceNumber: invoiceNumber,
    paymentMethod: 'cash',
    totalAmount: total,
    paidAmount: total + 12500,
    changeAmount: 12500,
    lines: [
      StageLineInput(
        lineNo: 1,
        conversionFactor: 1,
        qty: qty,
        unitPrice: unitPrice,
        productId: 'p-indomie',
        unitId: 'u-indomie-pcs',
      ),
    ],
  );
}

/// Pembelian 1 dus Indomie nota 124000 (AT-08).
StageEventRequest syncIndomiePurchaseRequest({
  required String eventId,
  String createdAt = '2026-12-23T02:00:00.000Z',
  String? supplierName,
}) {
  return StageEventRequest(
    eventId: eventId,
    deviceId: 'dev-gdg',
    eventType: 'purchase',
    businessDate: syncBusinessDate,
    createdAt: createdAt,
    warehouseId: 'wh-01',
    payloadSha256: syncPayloadHash(eventId),
    staffId: 'budi',
    totalBayar: 124000,
    supplierName: supplierName,
    lines: [
      StageLineInput(
        lineNo: 1,
        conversionFactor: 40,
        qty: 1,
        unitPrice: 124000,
        productId: 'p-indomie',
        unitId: 'u-indomie-dus',
      ),
    ],
  );
}

/// Pembelian barang baru Kopi Kapal Api 3 renceng, nota 200000 (AT-08).
final String syncKopiTempProductId = '00000000-0000-7000-8000-0000000000a1';
final String syncKopiBaseUnitId = '00000000-0000-7000-8000-0000000000a2';
final String syncKopiRencengUnitId = '00000000-0000-7000-8000-0000000000a3';

StageEventRequest syncKopiPurchaseRequest({
  required String eventId,
  String createdAt = '2026-12-23T03:15:00.000Z',
}) {
  return StageEventRequest(
    eventId: eventId,
    deviceId: 'dev-gdg',
    eventType: 'purchase',
    businessDate: syncBusinessDate,
    createdAt: createdAt,
    warehouseId: 'wh-01',
    payloadSha256: syncPayloadHash(eventId),
    staffId: 'budi',
    totalBayar: 200000,
    lines: [
      StageLineInput(
        lineNo: 1,
        conversionFactor: 12,
        qty: 3,
        unitPrice: 66666,
        tempProductId: syncKopiTempProductId,
        tempUnitId: syncKopiRencengUnitId,
        unitName: 'renceng',
      ),
    ],
    product: StageProductInput(
      tempProductId: syncKopiTempProductId,
      name: 'Kopi Kapal Api',
      units: [
        StageProductUnitInput(
          tempUnitId: syncKopiBaseUnitId,
          name: 'bks',
          conversionFactor: 1,
          isBaseUnit: true,
          sellPrice: 7000,
        ),
        StageProductUnitInput(
          tempUnitId: syncKopiRencengUnitId,
          name: 'renceng',
          conversionFactor: 12,
          isBaseUnit: false,
          sellPrice: 80000,
        ),
      ],
    ),
  );
}

/// Koreksi salah ketik faktor renceng 12 -> 10 sebelum closing (AT-08).
void fixKopiConversionFactor(Database db) {
  db.execute(
    'UPDATE staging_product_units SET conversion_factor = 10 '
    'WHERE id = ?',
    [syncKopiRencengUnitId],
  );
}

/// Snapshot seluruh tabel v001-v005 untuk asersi rollback atomik.
Map<String, List<Map<String, Object?>>> snapshotSync(Database db) {
  const tables = [
    ...domainTables,
    'paired_devices',
    'batch_closings',
    'staging_events',
    'staging_event_lines',
    'staging_products',
    'staging_product_units',
    'temp_entity_aliases',
    'applied_events',
  ];
  return {
    for (final table in tables)
      table: [
        for (final row in db.select('SELECT * FROM $table ORDER BY rowid'))
          {for (final key in row.keys) key: row[key]},
      ],
  };
}

/// Jumlah baris satu tabel.
int syncCount(Database db, String table) =>
    db.select('SELECT COUNT(*) AS c FROM $table').first['c'] as int;
