/// Helper bersama untuk tes berkas temp `C&W` (`test/domain/`).
library;

import 'package:kasir_app/core/db/temp/temp_database.dart';
import 'package:sqlite3/sqlite3.dart';

import '../db/_support.dart';

/// Waktu tetap untuk fixture berkas temp.
const String cwFixtureTime = '2026-12-23T04:00:00.000Z';

/// Membuka berkas temp baru [path] dengan DEK acak.
Database openCwDb(String path) =>
    openTemporaryDb(path, dekHex: randomDekHex());

/// Mengisi pengaturan lokal minimum: peran berkas, kode perangkat, zona waktu.
void seedCwSettings(
  Database db, {
  required String role,
  String deviceCode = 'KSR1',
  String timezone = 'Asia/Jakarta',
}) {
  writeTemporarySetting(
    db,
    key: 'allowed_role',
    value: role,
    updatedAt: cwFixtureTime,
  );
  writeTemporarySetting(
    db,
    key: 'device_code',
    value: deviceCode,
    updatedAt: cwFixtureTime,
  );
  writeTemporarySetting(
    db,
    key: 'store_timezone',
    value: timezone,
    updatedAt: cwFixtureTime,
  );
}

/// Menyisipkan satu barang katalog resmi dengan satu satuan dasar.
void seedCwCatalog(
  Database db, {
  required String productId,
  required String unitId,
  required String name,
  int sellPrice = 0,
  int conversionFactor = 1,
  bool isBaseUnit = true,
  String status = 'synced',
  String? barcode,
  String? category,
  String unitName = 'pcs',
}) {
  db.execute(
    'INSERT INTO catalog_products (id, name, category, status, is_active, '
    'qty_snapshot, created_at, updated_at) VALUES (?, ?, ?, ?, 1, 0, ?, ?)',
    [productId, name, category, status, cwFixtureTime, cwFixtureTime],
  );
  db.execute(
    'INSERT INTO catalog_items (id, product_id, name, barcode, '
    'conversion_factor, is_base_unit, sell_price, created_at, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [
      unitId,
      productId,
      unitName,
      barcode,
      conversionFactor,
      isBaseUnit ? 1 : 0,
      sellPrice,
      cwFixtureTime,
      cwFixtureTime,
    ],
  );
}
