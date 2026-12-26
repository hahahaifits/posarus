/// Query baca master produk, satuan, barcode, dan gudang default.
///
/// Read-only. `lib/features/` boleh memakai lapisan ini lewat facade
/// `domain/services/product_service.dart`.
library;

import 'package:sqlite3/sqlite3.dart';

import 'query_support.dart';

/// Satu satuan produk beserta harga jual default-nya.
final class ProductUnitRow {
  const ProductUnitRow({
    required this.id,
    required this.productId,
    required this.name,
    required this.barcode,
    required this.conversionFactor,
    required this.isBaseUnit,
    required this.sellPrice,
    this.buyPrice = 0,
  });

  final String id;
  final String productId;
  final String name;
  final String? barcode;
  final int conversionFactor;
  final bool isBaseUnit;

  /// Harga jual master; `0` berarti belum diisi.
  final int sellPrice;

  /// Harga beli master; `0` berarti belum diisi.
  final int buyPrice;
}

/// Produk + satuan + penanda boleh hapus permanen.
final class ProductCatalogRow {
  const ProductCatalogRow({
    required this.id,
    required this.name,
    required this.category,
    required this.isActive,
    required this.stockQty,
    required this.stockValue,
    required this.lastCost,
    required this.units,
    required this.canDeletePermanently,
    this.hasStockEntry = false,
  });

  final String id;
  final String name;
  final String? category;
  final bool isActive;
  final int stockQty;
  final int stockValue;
  final int lastCost;
  final List<ProductUnitRow> units;
  final bool canDeletePermanently;

  /// True bila produk pernah menerima stok masuk (restok/koreksi/awal).
  ///
  /// Dipakai kasir untuk menolak produk yang belum pernah masuk Stok & Gudang.
  final bool hasStockEntry;

  /// True bila minimal satu satuan punya harga jual master.
  bool get hasSellPrice => units.any((unit) => unit.sellPrice > 0);

  ProductUnitRow? get baseUnit {
    for (final unit in units) {
      if (unit.isBaseUnit) return unit;
    }
    return units.isEmpty ? null : units.first;
  }

  int get basePrice => baseUnit?.sellPrice ?? 0;
}

const String _productSelect = '''
SELECT p.id, p.name, p.category, p.is_active, p.stock_qty, p.stock_value,
       p.last_cost,
       EXISTS(SELECT 1 FROM stock_movements sm WHERE sm.product_id = p.id)
           AS has_movements,
       EXISTS(SELECT 1 FROM transaction_items ti WHERE ti.product_id = p.id)
           AS has_items,
       EXISTS(SELECT 1 FROM stock_transfer_items sti
              WHERE sti.product_id = p.id) AS has_transfers,
       EXISTS(SELECT 1 FROM stock_movements sm
              WHERE sm.product_id = p.id AND sm.qty_delta > 0)
           AS has_stock_entry
FROM products p
''';

/// Daftar produk (aktif dan nonaktif) dengan filter pencarian.
List<ProductCatalogRow> listProductCatalog(
  Database db, {
  String search = '',
  bool includeInactive = true,
}) {
  final conditions = <String>[];
  final arguments = <Object?>[];
  if (!includeInactive) {
    conditions.add('p.is_active = 1');
  }
  final query = search.trim();
  if (query.isNotEmpty) {
    final like = '%$query%';
    conditions.add(
      '(p.name LIKE ? COLLATE NOCASE '
      "OR COALESCE(p.category, '') LIKE ? COLLATE NOCASE "
      'OR p.sku LIKE ? COLLATE NOCASE '
      'OR EXISTS (SELECT 1 FROM product_units pu '
      'WHERE pu.product_id = p.id '
      'AND (pu.barcode = ? OR pu.name LIKE ? COLLATE NOCASE)))',
    );
    arguments.addAll([like, like, like, query, like]);
  }
  final where = conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')} ';
  final rows = selectQuery(
    db,
    '$_productSelect$where'
    'ORDER BY p.name COLLATE NOCASE, p.id',
    arguments,
  );
  return _mapProducts(db, rows);
}

/// Kategori produk tersimpan, urut nama, tanpa nilai kosong.
List<String> listProductCategories(Database db) {
  final rows = selectQuery(
    db,
    "SELECT DISTINCT category FROM products "
    "WHERE category IS NOT NULL AND TRIM(category) <> '' "
    'ORDER BY category COLLATE NOCASE',
  );
  return [for (final row in rows) (row['category'] as String).trim()];
}

/// Satu produk lengkap atau `null`.
ProductCatalogRow? readProductCatalog(Database db, String productId) {
  final rows = selectQuery(db, '${_productSelect}WHERE p.id = ?', [productId]);
  final products = _mapProducts(db, rows);
  return products.isEmpty ? null : products.first;
}

/// Produk yang memiliki barcode tepat [barcode], atau `null`.
ProductCatalogRow? findProductByBarcode(Database db, String barcode) {
  final normalized = barcode.trim();
  if (normalized.isEmpty) return null;
  final rows = selectQuery(
    db,
    'SELECT pu.product_id FROM product_units pu '
    'JOIN products p ON p.id = pu.product_id '
    'WHERE pu.barcode = ? AND p.is_active = 1 LIMIT 1',
    [normalized],
  );
  if (rows.isEmpty) return null;
  return readProductCatalog(db, rows.first['product_id'] as String);
}

/// Pencarian produk aktif untuk layar kasir.
List<ProductCatalogRow> searchPosCatalog(
  Database db, {
  String query = '',
  int limit = 20,
}) {
  if (limit <= 0) {
    throw ArgumentError('limit wajib > 0');
  }
  final conditions = <String>['p.is_active = 1'];
  final arguments = <Object?>[];
  final text = query.trim();
  if (text.isNotEmpty) {
    final like = '%$text%';
    conditions.add(
      '(p.name LIKE ? COLLATE NOCASE '
      "OR COALESCE(p.category, '') LIKE ? COLLATE NOCASE "
      'OR EXISTS (SELECT 1 FROM product_units pu '
      'WHERE pu.product_id = p.id '
      'AND (pu.barcode = ? OR pu.name LIKE ? COLLATE NOCASE)))',
    );
    arguments.addAll([like, like, text, like]);
  }
  arguments.add(limit);
  final rows = selectQuery(
    db,
    '${_productSelect}WHERE ${conditions.join(' AND ')} '
    'ORDER BY p.name COLLATE NOCASE, p.id LIMIT ?',
    arguments,
  );
  return _mapProducts(db, rows);
}

/// ID gudang default aktif; fallback gudang aktif pertama.
String? defaultWarehouseId(Database db) {
  final preferred = selectQuery(
    db,
    'SELECT id FROM warehouses WHERE is_default = 1 AND is_active = 1 '
    'ORDER BY created_at, id LIMIT 1',
  );
  if (preferred.isNotEmpty) return preferred.first['id'] as String;
  final fallback = selectQuery(
    db,
    'SELECT id FROM warehouses WHERE is_active = 1 '
    'ORDER BY created_at, id LIMIT 1',
  );
  return fallback.isEmpty ? null : fallback.first['id'] as String;
}

/// True bila produk sudah dirujuk buku besar/dokumen.
bool productHasReferences(Database db, String productId) {
  final rows = selectQuery(
    db,
    'SELECT '
    'EXISTS(SELECT 1 FROM stock_movements WHERE product_id = ?) AS has_movements, '
    'EXISTS(SELECT 1 FROM transaction_items WHERE product_id = ?) AS has_items, '
    'EXISTS(SELECT 1 FROM stock_transfer_items WHERE product_id = ?) '
    'AS has_transfers',
    [productId, productId, productId],
  );
  final row = rows.first;
  return (row['has_movements'] as int) == 1 ||
      (row['has_items'] as int) == 1 ||
      (row['has_transfers'] as int) == 1;
}

/// True bila satuan sudah dirujuk item transaksi/transfer.
bool unitHasReferences(Database db, String unitId) {
  final rows = selectQuery(
    db,
    'SELECT '
    'EXISTS(SELECT 1 FROM transaction_items WHERE product_unit_id = ?) '
    'AS has_items, '
    'EXISTS(SELECT 1 FROM stock_transfer_items WHERE product_unit_id = ?) '
    'AS has_transfers',
    [unitId, unitId],
  );
  final row = rows.first;
  return (row['has_items'] as int) == 1 || (row['has_transfers'] as int) == 1;
}

/// Nama staf berdasarkan id, atau `null`.
String? staffName(Database db, String staffId) {
  final rows = selectQuery(
    db,
    'SELECT name FROM staff_users WHERE id = ? LIMIT 1',
    [staffId],
  );
  return rows.isEmpty ? null : rows.first['name'] as String;
}

List<ProductCatalogRow> _mapProducts(Database db, List<Row> rows) {
  if (rows.isEmpty) return const [];
  final ids = [for (final row in rows) row['id'] as String];
  final unitsByProduct = _loadUnits(db, ids);
  return [
    for (final row in rows)
      ProductCatalogRow(
        id: row['id'] as String,
        name: row['name'] as String,
        category: row['category'] as String?,
        isActive: (row['is_active'] as int) == 1,
        stockQty: row['stock_qty'] as int,
        stockValue: row['stock_value'] as int,
        lastCost: row['last_cost'] as int,
        units: unitsByProduct[row['id'] as String] ?? const [],
        canDeletePermanently:
            (row['has_movements'] as int) == 0 &&
            (row['has_items'] as int) == 0 &&
            (row['has_transfers'] as int) == 0,
        hasStockEntry: (row['has_stock_entry'] as int) == 1,
      ),
  ];
}

Map<String, List<ProductUnitRow>> _loadUnits(
  Database db,
  List<String> productIds,
) {
  if (productIds.isEmpty) return const {};
  final placeholders = List.filled(productIds.length, '?').join(', ');
  final rows = selectQuery(
    db,
    'SELECT id, product_id, name, barcode, conversion_factor, is_base_unit, '
    'sell_price, buy_price FROM product_units '
    'WHERE product_id IN ($placeholders) '
    'ORDER BY product_id, is_base_unit DESC, conversion_factor, '
    'name COLLATE NOCASE',
    productIds,
  );
  final grouped = <String, List<ProductUnitRow>>{};
  for (final row in rows) {
    final productId = row['product_id'] as String;
    grouped
        .putIfAbsent(productId, () => <ProductUnitRow>[])
        .add(
          ProductUnitRow(
            id: row['id'] as String,
            productId: productId,
            name: row['name'] as String,
            barcode: row['barcode'] as String?,
            conversionFactor: row['conversion_factor'] as int,
            isBaseUnit: (row['is_base_unit'] as int) == 1,
            sellPrice: row['sell_price'] as int,
            buyPrice: row['buy_price'] as int,
          ),
        );
  }
  return grouped;
}
