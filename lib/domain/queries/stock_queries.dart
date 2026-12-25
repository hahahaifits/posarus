/// Query baca stok untuk `lib/features/` (read-only, tanpa menulis).
library;

import 'package:sqlite3/sqlite3.dart';

import 'query_support.dart';

/// Ringkasan stok global satu produk (cache `products`).
final class ProductStockRow {
  const ProductStockRow({
    required this.productId,
    required this.name,
    required this.isActive,
    required this.costKnown,
    required this.stockQty,
    required this.stockValue,
    required this.lastCost,
  });

  final String productId;
  final String name;
  final bool isActive;
  final bool costKnown;
  final int stockQty;
  final int stockValue;
  final int lastCost;
}

/// Daftar stok produk, urut nama.
List<ProductStockRow> listProductStock(Database db, {bool activeOnly = true}) {
  final rows = selectQuery(db, '$_stockSelect${_stockWhere(activeOnly)}');
  return [for (final row in rows) _mapStockRow(row)];
}

/// Nama pemasok aktif untuk saran formulir restok, urut nama.
List<String> listActiveSupplierNames(Database db) {
  final rows = selectQuery(
    db,
    'SELECT name FROM suppliers WHERE is_active = 1 ORDER BY name',
  );
  return [for (final row in rows) row['name'] as String];
}

/// Produk dengan stok global habis atau minus (`stock_qty <= 0`).
List<ProductStockRow> listOutOfStockProducts(Database db) {
  final rows = selectQuery(
    db,
    '$_stockSelect'
    'WHERE stock_qty <= 0 ORDER BY stock_qty, name, id',
  );
  return [for (final row in rows) _mapStockRow(row)];
}

/// Produk yang modalnya belum diketahui (`cost_known = 0`).
List<ProductStockRow> listUnknownCostProducts(Database db) {
  final rows = selectQuery(
    db,
    '$_stockSelect'
    'WHERE cost_known = 0 ORDER BY name, id',
  );
  return [for (final row in rows) _mapStockRow(row)];
}

const String _stockSelect =
    'SELECT id, name, is_active, cost_known, stock_qty, stock_value, '
    'last_cost FROM products ';

String _stockWhere(bool activeOnly) =>
    activeOnly ? 'WHERE is_active = 1 ORDER BY name, id' : 'ORDER BY name, id';

ProductStockRow _mapStockRow(Row row) => ProductStockRow(
  productId: row['id'] as String,
  name: row['name'] as String,
  isActive: (row['is_active'] as int) == 1,
  costKnown: (row['cost_known'] as int) == 1,
  stockQty: row['stock_qty'] as int,
  stockValue: row['stock_value'] as int,
  lastCost: row['last_cost'] as int,
);

/// Total nilai modal persediaan seluruh produk.
int totalStockValue(Database db) {
  final rows = selectQuery(
    db,
    'SELECT COALESCE(SUM(stock_value), 0) AS total_value FROM products',
  );
  return rows.first['total_value'] as int;
}

/// Qty stok satu produk pada satu gudang, dihitung dari buku besar.
int warehouseStockQty(
  Database db, {
  required String productId,
  required String warehouseId,
}) {
  final rows = selectQuery(
    db,
    'SELECT COALESCE(SUM(qty_delta), 0) AS qty FROM stock_movements '
    'WHERE product_id = ? AND warehouse_id = ?',
    [productId, warehouseId],
  );
  return rows.first['qty'] as int;
}

/// Satu baris stok per gudang.
final class WarehouseStockRow {
  const WarehouseStockRow({
    required this.productId,
    required this.warehouseId,
    required this.qty,
  });

  final String productId;
  final String warehouseId;
  final int qty;
}

/// Daftar qty per (produk, gudang) opsional difilter.
List<WarehouseStockRow> listWarehouseStock(
  Database db, {
  String? productId,
  String? warehouseId,
}) {
  final conditions = <String>[];
  final arguments = <Object?>[];
  if (productId != null) {
    conditions.add('product_id = ?');
    arguments.add(productId);
  }
  if (warehouseId != null) {
    conditions.add('warehouse_id = ?');
    arguments.add(warehouseId);
  }
  final where = conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')} ';
  final rows = selectQuery(
    db,
    'SELECT product_id, warehouse_id, SUM(qty_delta) AS qty '
    'FROM stock_movements ${where}GROUP BY product_id, warehouse_id '
    'ORDER BY product_id, warehouse_id',
    arguments,
  );
  return [
    for (final row in rows)
      WarehouseStockRow(
        productId: row['product_id'] as String,
        warehouseId: row['warehouse_id'] as String,
        qty: row['qty'] as int,
      ),
  ];
}

/// Satu gudang aktif/nonaktif.
final class WarehouseRow {
  const WarehouseRow({
    required this.id,
    required this.name,
    required this.isDefault,
    required this.isActive,
  });

  final String id;
  final String name;
  final bool isDefault;
  final bool isActive;
}

/// Daftar gudang, gudang default lebih dulu.
List<WarehouseRow> listWarehouses(Database db, {bool activeOnly = true}) {
  final rows = selectQuery(
    db,
    'SELECT id, name, is_default, is_active FROM warehouses '
    '${activeOnly ? 'WHERE is_active = 1 ' : ''}'
    'ORDER BY is_default DESC, name COLLATE NOCASE, id',
  );
  return [
    for (final row in rows)
      WarehouseRow(
        id: row['id'] as String,
        name: row['name'] as String,
        isDefault: (row['is_default'] as int) == 1,
        isActive: (row['is_active'] as int) == 1,
      ),
  ];
}

/// Satu baris riwayat mutasi stok (buku besar, read-only).
final class StockMovementRow {
  const StockMovementRow({
    required this.movementId,
    required this.productId,
    required this.productName,
    required this.warehouseId,
    required this.warehouseName,
    required this.movementType,
    required this.qtyDelta,
    required this.valueDelta,
    required this.refType,
    required this.refId,
    required this.createdAt,
    required this.note,
  });

  final String movementId;
  final String productId;
  final String productName;
  final String warehouseId;
  final String warehouseName;
  final String movementType;
  final int qtyDelta;
  final int valueDelta;
  final String refType;
  final String? refId;
  final String createdAt;
  final String? note;
}

/// Riwayat mutasi stok dengan filter produk dan rentang UTC `[fromUtc, toUtc)`.
List<StockMovementRow> listStockMovements(
  Database db, {
  String? productId,
  String? fromUtc,
  String? toUtc,
  int limit = 200,
}) {
  if (limit <= 0) {
    throw ArgumentError('limit wajib > 0');
  }
  final conditions = <String>[];
  final arguments = <Object?>[];
  if (productId != null) {
    conditions.add('sm.product_id = ?');
    arguments.add(productId);
  }
  if (fromUtc != null) {
    conditions.add('sm.created_at >= ?');
    arguments.add(fromUtc);
  }
  if (toUtc != null) {
    conditions.add('sm.created_at < ?');
    arguments.add(toUtc);
  }
  final where = conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')} ';
  arguments.add(limit);
  final rows = selectQuery(
    db,
    'SELECT sm.id, sm.product_id, p.name AS product_name, sm.warehouse_id, '
    'w.name AS warehouse_name, sm.movement_type, sm.qty_delta, sm.value_delta, '
    'sm.ref_type, sm.ref_id, sm.created_at, sm.note '
    'FROM stock_movements sm '
    'JOIN products p ON p.id = sm.product_id '
    'JOIN warehouses w ON w.id = sm.warehouse_id '
    '$where'
    'ORDER BY sm.created_at DESC, sm.id DESC LIMIT ?',
    arguments,
  );
  return [
    for (final row in rows)
      StockMovementRow(
        movementId: row['id'] as String,
        productId: row['product_id'] as String,
        productName: row['product_name'] as String,
        warehouseId: row['warehouse_id'] as String,
        warehouseName: row['warehouse_name'] as String,
        movementType: row['movement_type'] as String,
        qtyDelta: row['qty_delta'] as int,
        valueDelta: row['value_delta'] as int,
        refType: row['ref_type'] as String,
        refId: row['ref_id'] as String?,
        createdAt: row['created_at'] as String,
        note: row['note'] as String?,
      ),
  ];
}

/// True bila ID transfer sudah tercatat (dipakai untuk status "sudah tercatat").
bool transferExists(Database db, String transferId) {
  final rows = selectQuery(
    db,
    'SELECT 1 FROM stock_transfers WHERE id = ? LIMIT 1',
    [transferId],
  );
  return rows.isNotEmpty;
}
