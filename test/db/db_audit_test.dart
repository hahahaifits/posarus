import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/db/db_audit.dart';
import 'package:sqlite3/sqlite3.dart';

import '_support.dart';

const String _t = fixtureTime;

void _insertProduct(
  Database db, {
  required String id,
  required String name,
  required int stockQty,
  required int stockValue,
}) {
  db.execute(
    'INSERT INTO products (id, name, stock_qty, stock_value, created_at, '
    'updated_at) VALUES (?, ?, ?, ?, ?, ?)',
    [id, name, stockQty, stockValue, _t, _t],
  );
}

void _insertWarehouse(Database db) {
  db.execute(
    'INSERT INTO warehouses (id, name, is_default, is_active, created_at, '
    'updated_at) VALUES (?, ?, ?, ?, ?, ?)',
    ['w1', 'Gudang Utama', 1, 1, _t, _t],
  );
}

void main() {
  test('auditStockCache bersih saat cache = SUM buku besar', () {
    final db = openMigratedInMemory();
    addTearDown(db.close);
    _insertWarehouse(db);

    _insertProduct(db, id: 'pa', name: 'Kopi', stockQty: 5, stockValue: 1000);
    insertMovement(
      db,
      id: 'mv1',
      productId: 'pa',
      warehouseId: 'w1',
      movementType: 'opening',
      qtyDelta: 2,
      valueDelta: 400,
      refType: 'opening',
    );
    insertMovement(
      db,
      id: 'mv2',
      productId: 'pa',
      warehouseId: 'w1',
      movementType: 'opening',
      qtyDelta: 3,
      valueDelta: 600,
      refType: 'opening',
    );
    _insertProduct(db, id: 'pb', name: 'Teh', stockQty: 0, stockValue: 0);

    expect(auditStockCache(db), isEmpty);
    expect(isStockCacheConsistent(db), isTrue);
  });

  test('auditStockCache melaporkan qty cache yang dirusak', () {
    final db = openMigratedInMemory();
    addTearDown(db.close);
    _insertWarehouse(db);

    _insertProduct(db, id: 'pa', name: 'Kopi', stockQty: 5, stockValue: 1000);
    insertMovement(
      db,
      id: 'mv1',
      productId: 'pa',
      warehouseId: 'w1',
      movementType: 'opening',
      qtyDelta: 5,
      valueDelta: 1000,
      refType: 'opening',
    );

    db.execute("UPDATE products SET stock_qty = 6 WHERE id = 'pa'");

    final mismatches = auditStockCache(db);
    expect(mismatches, hasLength(1));
    final mismatch = mismatches.single;
    expect(mismatch.productId, 'pa');
    expect(mismatch.productName, 'Kopi');
    expect(mismatch.cachedQty, 6);
    expect(mismatch.ledgerQty, 5);
    expect(mismatch.hasQtyMismatch, isTrue);
    expect(mismatch.hasValueMismatch, isFalse);
    expect(isStockCacheConsistent(db), isFalse);
  });

  test('auditStockCache melaporkan value cache yang dirusak', () {
    final db = openMigratedInMemory();
    addTearDown(db.close);
    _insertWarehouse(db);

    _insertProduct(db, id: 'pa', name: 'Kopi', stockQty: 5, stockValue: 1000);
    insertMovement(
      db,
      id: 'mv1',
      productId: 'pa',
      warehouseId: 'w1',
      movementType: 'opening',
      qtyDelta: 5,
      valueDelta: 1000,
      refType: 'opening',
    );

    db.execute("UPDATE products SET stock_value = 999 WHERE id = 'pa'");

    final mismatch = auditStockCache(db).single;
    expect(mismatch.cachedValue, 999);
    expect(mismatch.ledgerValue, 1000);
    expect(mismatch.hasQtyMismatch, isFalse);
    expect(mismatch.hasValueMismatch, isTrue);
  });

  test('auditStockCache menangkap produk tanpa mutasi tapi cache terisi', () {
    final db = openMigratedInMemory();
    addTearDown(db.close);
    _insertWarehouse(db);

    _insertProduct(db, id: 'pc', name: 'Gula', stockQty: 1, stockValue: 100);

    final mismatch = auditStockCache(db).single;
    expect(mismatch.productId, 'pc');
    expect(mismatch.cachedQty, 1);
    expect(mismatch.ledgerQty, 0);
    expect(mismatch.cachedValue, 100);
    expect(mismatch.ledgerValue, 0);
  });

  test('auditStockCache bersih lagi setelah cache diperbaiki', () {
    final db = openMigratedInMemory();
    addTearDown(db.close);
    _insertWarehouse(db);

    _insertProduct(db, id: 'pa', name: 'Kopi', stockQty: 5, stockValue: 1000);
    insertMovement(
      db,
      id: 'mv1',
      productId: 'pa',
      warehouseId: 'w1',
      movementType: 'opening',
      qtyDelta: 5,
      valueDelta: 1000,
      refType: 'opening',
    );
    db.execute("UPDATE products SET stock_qty = 9 WHERE id = 'pa'");
    expect(auditStockCache(db), isNotEmpty);

    db.execute("UPDATE products SET stock_qty = 5 WHERE id = 'pa'");
    expect(auditStockCache(db), isEmpty);
  });
}
