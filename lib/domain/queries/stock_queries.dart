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
  final rows = selectQuery(
    db,
    'SELECT id, name, is_active, cost_known, stock_qty, stock_value, last_cost '
    'FROM products ${activeOnly ? 'WHERE is_active = 1 ' : ''}ORDER BY name, id',
  );
  return [
    for (final row in rows)
      ProductStockRow(
        productId: row['id'] as String,
        name: row['name'] as String,
        isActive: (row['is_active'] as int) == 1,
        costKnown: (row['cost_known'] as int) == 1,
        stockQty: row['stock_qty'] as int,
        stockValue: row['stock_value'] as int,
        lastCost: row['last_cost'] as int,
      ),
  ];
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
