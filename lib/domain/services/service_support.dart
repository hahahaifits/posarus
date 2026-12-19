/// Helper internal layanan domain (baca master, tulis mutasi/cache/audit).
library;

import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../../core/utils/id_gen.dart';
import 'domain_errors.dart';

/// Snapshot kolom persediaan `products` yang relevan untuk costing.
final class ProductState {
  const ProductState({
    required this.id,
    required this.name,
    required this.isActive,
    required this.costKnown,
    required this.stockQty,
    required this.stockValue,
    required this.lastCost,
  });

  final String id;
  final String name;
  final int isActive;
  final int costKnown;
  final int stockQty;
  final int stockValue;
  final int lastCost;
}

/// Membaca produk atau melempar [DomainNotFoundException].
ProductState readProduct(Database db, String productId) {
  final rows = db.select(
    'SELECT id, name, is_active, cost_known, stock_qty, stock_value, '
    'last_cost FROM products WHERE id = ?',
    [productId],
  );
  if (rows.isEmpty) {
    throw const DomainNotFoundException('Produk tidak ditemukan.');
  }
  final row = rows.first;
  return ProductState(
    id: row['id'] as String,
    name: row['name'] as String,
    isActive: row['is_active'] as int,
    costKnown: row['cost_known'] as int,
    stockQty: row['stock_qty'] as int,
    stockValue: row['stock_value'] as int,
    lastCost: row['last_cost'] as int,
  );
}

/// Menulis cache stok/nilai (dan parameter modal) hasil satu peristiwa.
void updateProductCache(
  Database db, {
  required String productId,
  required int stockQty,
  required int stockValue,
  required int costKnown,
  required int lastCost,
  required String updatedAt,
}) {
  if (stockValue < 0) {
    throw const DomainValidationException('stock_value tidak boleh negatif.');
  }
  if (lastCost < 0) {
    throw const DomainValidationException('last_cost tidak boleh negatif.');
  }
  if (stockQty <= 0 && stockValue != 0) {
    throw const DomainValidationException(
      'Invarian persediaan dilanggar: qty <= 0 wajib stock_value = 0.',
    );
  }
  db.execute(
    'UPDATE products SET stock_qty = ?, stock_value = ?, cost_known = ?, '
    'last_cost = ?, updated_at = ? WHERE id = ?',
    [stockQty, stockValue, costKnown, lastCost, updatedAt, productId],
  );
}

/// Membaca `conversion_factor` unit dan memastikan unit milik produk.
int readConversionFactor(
  Database db, {
  required String productUnitId,
  required String productId,
}) {
  final rows = db.select(
    'SELECT product_id, conversion_factor FROM product_units WHERE id = ?',
    [productUnitId],
  );
  if (rows.isEmpty) {
    throw const DomainNotFoundException('Satuan produk tidak ditemukan.');
  }
  final row = rows.first;
  if ((row['product_id'] as String) != productId) {
    throw const DomainValidationException(
      'Satuan produk tidak cocok dengan produk.',
    );
  }
  final factor = row['conversion_factor'] as int;
  if (factor <= 0) {
    throw const DomainValidationException('conversion_factor wajib > 0.');
  }
  return factor;
}

/// Menyisipkan satu baris `stock_movements` (append-only).
void insertMovement(
  Database db, {
  required UuidV7Generator ids,
  required String productId,
  required String warehouseId,
  required String movementType,
  required int qtyDelta,
  required int valueDelta,
  required String refType,
  required String? refId,
  required String createdBy,
  required String createdAt,
  String? note,
}) {
  final normalizedRef = refId?.trim();
  if (refType != 'opening' &&
      (normalizedRef == null || normalizedRef.isEmpty)) {
    throw const DomainValidationException(
      'ref_id wajib non-kosong untuk mutasi selain opening.',
    );
  }
  db.execute(
    'INSERT INTO stock_movements (id, product_id, warehouse_id, movement_type, '
    'qty_delta, value_delta, ref_type, ref_id, created_by, created_at, note) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [
      ids.nextId(),
      productId,
      warehouseId,
      movementType,
      qtyDelta,
      valueDelta,
      refType,
      normalizedRef,
      createdBy,
      createdAt,
      note,
    ],
  );
}

/// Menyisipkan satu baris `audit_log` (append-only).
void insertAuditLog(
  Database db, {
  required UuidV7Generator ids,
  required String eventType,
  required String? entityType,
  required String? entityId,
  required String? actorId,
  required String? approvedBy,
  required String? details,
  required String createdAt,
}) {
  db.execute(
    'INSERT INTO audit_log (id, event_type, entity_type, entity_id, actor_id, '
    'approved_by, details, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    [
      ids.nextId(),
      eventType,
      entityType,
      entityId,
      actorId,
      approvedBy,
      details,
      createdAt,
    ],
  );
}

/// Membaca nilai `settings` berdasarkan `"key"`.
String? readSetting(Database db, String key) {
  final rows = db.select('SELECT value FROM settings WHERE "key" = ?', [key]);
  if (rows.isEmpty) return null;
  return rows.first['value'] as String;
}

/// Upsert `settings` berdasarkan `"key"`.
void upsertSetting(
  Database db, {
  required UuidV7Generator ids,
  required String key,
  required String value,
  required String updatedAt,
}) {
  db.execute(
    'INSERT INTO settings (id, "key", value, updated_at) VALUES (?, ?, ?, ?) '
    'ON CONFLICT("key") DO UPDATE SET value = excluded.value, '
    'updated_at = excluded.updated_at',
    [ids.nextId(), key, value, updatedAt],
  );
}

/// String non-kosong setelah trim atau [DomainValidationException].
String requireNonEmpty(String? value, String field) {
  final normalized = value?.trim() ?? '';
  if (normalized.isEmpty) {
    throw DomainValidationException('$field wajib diisi.');
  }
  return normalized;
}

/// JSON kanonik (kunci map diurutkan) untuk perbandingan payload idempoten.
String canonicalJson(Object? value) => jsonEncode(_sortedJson(value));

Object? _sortedJson(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((key) => key.toString()).toList()..sort();
    return {for (final key in keys) key: _sortedJson(value[key])};
  }
  if (value is List) {
    return [for (final item in value) _sortedJson(item)];
  }
  return value;
}
