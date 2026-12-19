/// Koreksi stok (opname/rusak) dan stok awal, append-only + cache.
library;

import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../../core/db/database.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import 'costing.dart';
import 'domain_errors.dart';
import 'service_support.dart';

/// Permintaan koreksi stok. [qtyDelta] boleh negatif (rusak/kurang).
final class PostAdjustmentRequest {
  const PostAdjustmentRequest({
    required this.adjustmentRefId,
    required this.warehouseId,
    required this.productId,
    required this.qtyDelta,
    required this.createdBy,
    this.unitCost,
    this.note,
  });

  final String adjustmentRefId;
  final String warehouseId;
  final String productId;
  final int qtyDelta;
  final String createdBy;
  final int? unitCost;
  final String? note;
}

/// Hasil koreksi stok.
final class PostAdjustmentResult {
  const PostAdjustmentResult({
    required this.productId,
    required this.qtyDelta,
    required this.valueDelta,
    required this.stockQty,
    required this.stockValue,
  });

  final String productId;
  final int qtyDelta;
  final int valueDelta;
  final int stockQty;
  final int stockValue;
}

/// Permintaan stok awal untuk satu produk/gudang.
final class PostOpeningRequest {
  const PostOpeningRequest({
    required this.openingRefId,
    required this.warehouseId,
    required this.productId,
    required this.qty,
    required this.totalValue,
    required this.createdBy,
    this.note,
  });

  final String openingRefId;
  final String warehouseId;
  final String productId;
  final int qty;
  final int totalValue;
  final String createdBy;
  final String? note;
}

/// Menerapkan koreksi stok atomik dan idempoten berdasarkan ref id.
PostAdjustmentResult postAdjustment(
  Database db,
  PostAdjustmentRequest request, {
  Clock? clock,
  UuidV7Generator? ids,
}) {
  if (!isUuidV7(request.adjustmentRefId)) {
    throw const DomainValidationException('adjustmentRefId harus UUIDv7.');
  }
  if (request.qtyDelta == 0) {
    throw const DomainValidationException('qtyDelta adjustment wajib != 0.');
  }
  final warehouseId = requireNonEmpty(request.warehouseId, 'warehouseId');
  final createdBy = requireNonEmpty(request.createdBy, 'createdBy');
  final effectiveClock = clock ?? Clock();
  final createdAt = formatUtcIso8601(effectiveClock.nowUtc());
  final idGen = ids ?? UuidV7Generator(clock: effectiveClock);
  final requestPayload = <String, Object?>{
    'ref_id': request.adjustmentRefId,
    'warehouse_id': warehouseId,
    'product_id': request.productId,
    'qty_delta': request.qtyDelta,
    'unit_cost': request.unitCost,
    'created_by': createdBy,
    'note': request.note,
  };

  return db.inTransaction(() {
    final existingAudit = db.select(
      'SELECT details FROM audit_log WHERE event_type = ? AND entity_type = ? '
      'AND entity_id = ? AND instr(details, ?) > 0 '
      'ORDER BY created_at LIMIT 1',
      [
        'adjustment',
        'product',
        request.productId,
        _refFragment(request.adjustmentRefId),
      ],
    );
    if (existingAudit.isNotEmpty) {
      final original = existingAudit.first['details'] as String?;
      if (!_matchesStoredPayload(original, requestPayload)) {
        throw const IdempotencyConflictException();
      }
      return _replayAdjustment(db, request, movementType: 'adjustment');
    }
    _rejectExistingMovement(db, request.adjustmentRefId);

    final product = readProduct(db, request.productId);
    final int valueDelta;
    final int lastCost;
    final int costKnown;

    if (request.qtyDelta > 0) {
      final unitCost = request.unitCost;
      if (unitCost != null && unitCost < 0) {
        throw const DomainValidationException('unitCost tidak boleh negatif.');
      }
      if (unitCost == null) {
        valueDelta = 0;
        lastCost = product.lastCost;
        costKnown = product.costKnown;
      } else {
        final totalValue = multiplyInt64(request.qtyDelta, unitCost);
        final cost = applyPurchaseCost(
          qtyStok: product.stockQty,
          stockValue: product.stockValue,
          qtyBeli: request.qtyDelta,
          totalBayar: totalValue,
          lastCost: product.lastCost,
          costKnown: product.costKnown,
        );
        valueDelta = subtractInt64(cost.stockValue, product.stockValue);
        lastCost = cost.lastCost;
        costKnown = cost.costKnown;
      }
    } else {
      if (request.unitCost != null) {
        throw const DomainValidationException(
          'unitCost hanya untuk penambahan stok.',
        );
      }
      lastCost = product.lastCost;
      costKnown = product.costKnown;
      if (product.stockQty <= 0) {
        valueDelta = 0;
      } else {
        final removeQty = negateInt64(request.qtyDelta);
        final newQty = addInt64(product.stockQty, request.qtyDelta);
        if (newQty <= 0) {
          valueDelta = negateInt64(product.stockValue);
        } else {
          final removed = divRoundHalfUp(
            multiplyInt64(product.stockValue, removeQty),
            product.stockQty,
          );
          valueDelta = negateInt64(removed);
        }
      }
    }

    final newQty = addInt64(product.stockQty, request.qtyDelta);
    final newValue = addInt64(product.stockValue, valueDelta);
    insertMovement(
      db,
      ids: idGen,
      productId: request.productId,
      warehouseId: warehouseId,
      movementType: 'adjustment',
      qtyDelta: request.qtyDelta,
      valueDelta: valueDelta,
      refType: 'adjustment',
      refId: request.adjustmentRefId,
      createdBy: createdBy,
      createdAt: createdAt,
      note: request.note,
    );
    updateProductCache(
      db,
      productId: request.productId,
      stockQty: newQty,
      stockValue: newValue,
      costKnown: costKnown,
      lastCost: lastCost,
      updatedAt: createdAt,
    );
    insertAuditLog(
      db,
      ids: idGen,
      eventType: 'adjustment',
      entityType: 'product',
      entityId: request.productId,
      actorId: createdBy,
      approvedBy: null,
      details: canonicalJson({...requestPayload, 'value_delta': valueDelta}),
      createdAt: createdAt,
    );

    return PostAdjustmentResult(
      productId: request.productId,
      qtyDelta: request.qtyDelta,
      valueDelta: valueDelta,
      stockQty: newQty,
      stockValue: newValue,
    );
  });
}

/// Mencatat stok awal (mutasi `opening`) secara idempoten.
///
/// Membuka transaksi sendiri sehingga perilaku publik tidak berubah. Pemanggil
/// yang sudah punya transaksi aktif (mis. pembuatan master produk + stok awal)
/// memakai [postOpeningStockInTransaction].
PostAdjustmentResult postOpeningStock(
  Database db,
  PostOpeningRequest request, {
  Clock? clock,
  UuidV7Generator? ids,
}) => db.inTransaction(
  () => postOpeningStockInTransaction(db, request, clock: clock, ids: ids),
);

/// Inti [postOpeningStock] tanpa membuka transaksi baru.
///
/// Wajib dipanggil di dalam transaksi milik pemanggil agar master produk dan
/// stok awal commit/rollback bersama. Melempar [StateError] bila dipanggil di
/// luar transaksi supaya tidak ada tulisan setengah jadi.
PostAdjustmentResult postOpeningStockInTransaction(
  Database db,
  PostOpeningRequest request, {
  Clock? clock,
  UuidV7Generator? ids,
}) {
  if (db.autocommit) {
    throw StateError(
      'postOpeningStockInTransaction wajib dipanggil di dalam transaksi.',
    );
  }
  if (!isUuidV7(request.openingRefId)) {
    throw const DomainValidationException('openingRefId harus UUIDv7.');
  }
  if (request.qty <= 0) {
    throw const DomainValidationException('qty opening wajib > 0.');
  }
  if (request.totalValue < 0) {
    throw const DomainValidationException('totalValue tidak boleh negatif.');
  }
  final warehouseId = requireNonEmpty(request.warehouseId, 'warehouseId');
  final createdBy = requireNonEmpty(request.createdBy, 'createdBy');
  final effectiveClock = clock ?? Clock();
  final createdAt = formatUtcIso8601(effectiveClock.nowUtc());
  final idGen = ids ?? UuidV7Generator(clock: effectiveClock);
  final requestPayload = <String, Object?>{
    'ref_id': request.openingRefId,
    'warehouse_id': warehouseId,
    'product_id': request.productId,
    'qty': request.qty,
    'total_value': request.totalValue,
    'created_by': createdBy,
    'note': request.note,
  };

  final existingAudit = db.select(
    'SELECT details FROM audit_log WHERE event_type = ? AND entity_type = ? '
    'AND entity_id = ? AND instr(details, ?) > 0 '
    'ORDER BY created_at LIMIT 1',
    [
      'opening',
      'product',
      request.productId,
      _refFragment(request.openingRefId),
    ],
  );
  if (existingAudit.isNotEmpty) {
    final original = existingAudit.first['details'] as String?;
    if (!_matchesStoredPayload(original, requestPayload)) {
      throw const IdempotencyConflictException();
    }
    return _replayAdjustment(
      db,
      PostAdjustmentRequest(
        adjustmentRefId: request.openingRefId,
        warehouseId: warehouseId,
        productId: request.productId,
        qtyDelta: request.qty,
        createdBy: createdBy,
      ),
      movementType: 'opening',
    );
  }
  _rejectExistingMovement(db, request.openingRefId);

  final product = readProduct(db, request.productId);
  final cost = applyPurchaseCost(
    qtyStok: product.stockQty,
    stockValue: product.stockValue,
    qtyBeli: request.qty,
    totalBayar: request.totalValue,
    lastCost: product.lastCost,
    costKnown: product.costKnown,
  );
  final newQty = cost.qty;
  final newValue = cost.stockValue;
  final valueDelta = subtractInt64(newValue, product.stockValue);
  final lastCost = divRoundHalfUp(request.totalValue, request.qty);
  final costKnown = product.costKnown == 1 || request.totalValue > 0 ? 1 : 0;

  insertMovement(
    db,
    ids: idGen,
    productId: request.productId,
    warehouseId: warehouseId,
    movementType: 'opening',
    qtyDelta: request.qty,
    valueDelta: valueDelta,
    refType: 'opening',
    refId: request.openingRefId,
    createdBy: createdBy,
    createdAt: createdAt,
    note: request.note,
  );
  updateProductCache(
    db,
    productId: request.productId,
    stockQty: newQty,
    stockValue: newValue,
    costKnown: costKnown,
    lastCost: lastCost,
    updatedAt: createdAt,
  );
  insertAuditLog(
    db,
    ids: idGen,
    eventType: 'opening',
    entityType: 'product',
    entityId: request.productId,
    actorId: createdBy,
    approvedBy: null,
    details: canonicalJson({...requestPayload, 'value_delta': valueDelta}),
    createdAt: createdAt,
  );

  return PostAdjustmentResult(
    productId: request.productId,
    qtyDelta: request.qty,
    valueDelta: valueDelta,
    stockQty: newQty,
    stockValue: newValue,
  );
}

PostAdjustmentResult _replayAdjustment(
  Database db,
  PostAdjustmentRequest request, {
  required String movementType,
}) {
  final refType = movementType == 'opening' ? 'opening' : 'adjustment';
  final movements = db.select(
    'SELECT qty_delta, value_delta FROM stock_movements '
    'WHERE ref_type = ? AND ref_id = ? AND movement_type = ? LIMIT 1',
    [refType, request.adjustmentRefId, movementType],
  );
  if (movements.isEmpty) {
    throw const IdempotencyConflictException();
  }
  final product = readProduct(db, request.productId);
  final movement = movements.first;
  return PostAdjustmentResult(
    productId: request.productId,
    qtyDelta: movement['qty_delta'] as int,
    valueDelta: movement['value_delta'] as int,
    stockQty: product.stockQty,
    stockValue: product.stockValue,
  );
}

void _rejectExistingMovement(Database db, String refId) {
  final orphan = db.select(
    'SELECT 1 FROM stock_movements WHERE ref_id = ? LIMIT 1',
    [refId],
  );
  if (orphan.isNotEmpty) {
    throw const IdempotencyConflictException();
  }
}

String _refFragment(String refId) => '"ref_id":${jsonEncode(refId)}';

bool _matchesStoredPayload(
  String? storedDetails,
  Map<String, Object?> expected,
) {
  if (storedDetails == null) return false;
  final Object? decoded;
  try {
    decoded = jsonDecode(storedDetails);
  } on FormatException {
    return false;
  }
  if (decoded is! Map) return false;
  for (final entry in expected.entries) {
    if (decoded[entry.key] != entry.value) return false;
  }
  return true;
}
