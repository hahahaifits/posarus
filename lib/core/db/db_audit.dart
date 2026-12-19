/// Audit cache stok/nilai di `products` terhadap buku besar
/// `stock_movements`.
///
/// Sumber kebenaran: `SUM(qty_delta)` dan `SUM(value_delta)` per produk.
/// Kolom `products.stock_qty` dan `products.stock_value` hanya cache turunan.
library;

import 'package:sqlite3/sqlite3.dart';

/// Satu produk yang cache-nya tidak cocok dengan buku besar.
final class StockCacheMismatch {
  const StockCacheMismatch({
    required this.productId,
    required this.productName,
    required this.cachedQty,
    required this.ledgerQty,
    required this.cachedValue,
    required this.ledgerValue,
  });

  final String productId;
  final String productName;
  final int cachedQty;
  final int ledgerQty;
  final int cachedValue;
  final int ledgerValue;

  bool get hasQtyMismatch => cachedQty != ledgerQty;

  bool get hasValueMismatch => cachedValue != ledgerValue;

  @override
  String toString() =>
      'StockCacheMismatch(product: $productId "$productName", '
      'qty: cache=$cachedQty ledger=$ledgerQty, '
      'value: cache=$cachedValue ledger=$ledgerValue)';
}

/// Mengembalikan daftar ketidaksesuaian cache stok/nilai.
///
/// Daftar kosong berarti seluruh `products.stock_qty` dan
/// `products.stock_value` sama dengan jumlah mutasi di `stock_movements`.
List<StockCacheMismatch> auditStockCache(Database db) {
  final rows = db.select('''
SELECT
    p.id            AS product_id,
    p.name          AS product_name,
    p.stock_qty     AS cached_qty,
    p.stock_value   AS cached_value,
    COALESCE(SUM(sm.qty_delta), 0)   AS ledger_qty,
    COALESCE(SUM(sm.value_delta), 0) AS ledger_value
FROM products AS p
LEFT JOIN stock_movements AS sm ON sm.product_id = p.id
GROUP BY p.id, p.name, p.stock_qty, p.stock_value
HAVING p.stock_qty <> ledger_qty OR p.stock_value <> ledger_value
ORDER BY p.id
''');

  return [
    for (final row in rows)
      StockCacheMismatch(
        productId: row['product_id'] as String,
        productName: row['product_name'] as String,
        cachedQty: row['cached_qty'] as int,
        ledgerQty: row['ledger_qty'] as int,
        cachedValue: row['cached_value'] as int,
        ledgerValue: row['ledger_value'] as int,
      ),
  ];
}

/// True bila seluruh cache stok/nilai cocok dengan buku besar.
bool isStockCacheConsistent(Database db) => auditStockCache(db).isEmpty;
