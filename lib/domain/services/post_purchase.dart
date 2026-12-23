/// Pembelian: mutasi `purchase` + cache + audit, idempoten di level service.
///
/// Tabel `purchases`/`purchase_items` belum ada; idempotensi ditegakkan lewat
/// `ref_id` UUIDv7 pada `stock_movements` dan canonical payload di `audit_log`.
library;

import 'package:sqlite3/sqlite3.dart';

import '../../core/db/database.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import 'costing.dart';
import 'domain_errors.dart';
import 'service_support.dart';

/// Satu baris pembelian (qty dalam satuan [productUnitId]).
final class PurchaseLineInput {
  const PurchaseLineInput({
    required this.productId,
    required this.productUnitId,
    required this.qty,
    required this.unitCost,
  });

  final String productId;
  final String productUnitId;
  final int qty;
  final int unitCost;
}

/// Permintaan pembelian. [purchaseRefId] adalah idempotency key buatan pemanggil.
final class PostPurchaseRequest {
  const PostPurchaseRequest({
    required this.purchaseRefId,
    required this.warehouseId,
    required this.staffId,
    required this.lines,
  });

  final String purchaseRefId;
  final String warehouseId;
  final String staffId;
  final List<PurchaseLineInput> lines;
}

/// Hasil pembelian.
final class PostPurchaseResult {
  const PostPurchaseResult({
    required this.purchaseRefId,
    required this.totalAmount,
    required this.valueAdded,
    required this.reusedExisting,
  });

  final String purchaseRefId;
  final int totalAmount;
  final int valueAdded;
  final bool reusedExisting;
}

final class _ResolvedPurchaseLine {
  const _ResolvedPurchaseLine({
    required this.productId,
    required this.qtyBase,
    required this.lineTotal,
  });

  final String productId;
  final int qtyBase;
  final int lineTotal;
}

/// Menjalankan pembelian atomik dan idempoten berdasarkan [PostPurchaseRequest].
PostPurchaseResult postPurchase(
  Database db,
  PostPurchaseRequest request, {
  Clock? clock,
  UuidV7Generator? ids,
}) => db.inTransaction(
  () => postPurchaseInTransaction(db, request, clock: clock, ids: ids),
);

/// Inti [postPurchase] tanpa membuka transaksi baru.
///
/// Wajib dipanggil di dalam transaksi milik pemanggil (mis. replay Batch
/// Closing) agar seluruh batch commit/rollback bersama. Melempar
/// [StateError] bila dipanggil di luar transaksi supaya tidak ada tulisan
/// setengah jadi.
PostPurchaseResult postPurchaseInTransaction(
  Database db,
  PostPurchaseRequest request, {
  Clock? clock,
  UuidV7Generator? ids,
}) {
  if (db.autocommit) {
    throw StateError(
      'postPurchaseInTransaction wajib dipanggil di dalam transaksi.',
    );
  }
  if (!isUuidV7(request.purchaseRefId)) {
    throw const DomainValidationException('purchaseRefId harus UUIDv7.');
  }
  if (request.lines.isEmpty) {
    throw const DomainValidationException(
      'Pembelian wajib punya minimal 1 item.',
    );
  }
  final effectiveClock = clock ?? Clock();
  final createdAt = formatUtcIso8601(effectiveClock.nowUtc());
  final idGen = ids ?? UuidV7Generator(clock: effectiveClock);
  final warehouseId = requireNonEmpty(request.warehouseId, 'warehouseId');
  final staffId = requireNonEmpty(request.staffId, 'staffId');
  for (final line in request.lines) {
    if (line.qty <= 0) {
      throw const DomainValidationException('qty pembelian wajib > 0.');
    }
    if (line.unitCost < 0) {
      throw const DomainValidationException('unit_cost tidak boleh negatif.');
    }
  }
  final payload = _purchasePayload(warehouseId, request.lines);

  final existingAudit = db.select(
    'SELECT actor_id, details FROM audit_log WHERE event_type = ? '
    'AND entity_type = ? AND entity_id = ? ORDER BY created_at LIMIT 1',
    ['purchase', 'purchase', request.purchaseRefId],
  );
  if (existingAudit.isNotEmpty) {
    final record = existingAudit.first;
    final original = record['details'] as String?;
    if ((record['actor_id'] as String?) != staffId || original != payload) {
      throw const IdempotencyConflictException();
    }
    return _replayResult(db, request.purchaseRefId, request.lines);
  }

  final orphanMovement = db.select(
    'SELECT 1 FROM stock_movements WHERE ref_type = ? AND ref_id = ? LIMIT 1',
    ['purchase', request.purchaseRefId],
  );
  if (orphanMovement.isNotEmpty) {
    throw const IdempotencyConflictException();
  }

  final resolved = _resolvePurchase(db, request.lines);
  var totalAmount = 0;
  var valueAdded = 0;
  for (final line in resolved) {
    final product = readProduct(db, line.productId);
    if (product.isActive != 1) {
      throw const DomainValidationException('Produk tidak aktif.');
    }
    final cost = applyPurchaseCost(
      qtyStok: product.stockQty,
      stockValue: product.stockValue,
      qtyBeli: line.qtyBase,
      totalBayar: line.lineTotal,
      lastCost: product.lastCost,
      costKnown: product.costKnown,
    );
    final added = subtractInt64(cost.stockValue, product.stockValue);
    insertMovement(
      db,
      ids: idGen,
      productId: line.productId,
      warehouseId: warehouseId,
      movementType: 'purchase',
      qtyDelta: line.qtyBase,
      valueDelta: added,
      refType: 'purchase',
      refId: request.purchaseRefId,
      createdBy: staffId,
      createdAt: createdAt,
    );
    updateProductCache(
      db,
      productId: line.productId,
      stockQty: cost.qty,
      stockValue: cost.stockValue,
      costKnown: cost.costKnown,
      lastCost: cost.lastCost,
      updatedAt: createdAt,
    );
    totalAmount = addInt64(totalAmount, line.lineTotal);
    valueAdded = addInt64(valueAdded, added);
  }

  insertAuditLog(
    db,
    ids: idGen,
    eventType: 'purchase',
    entityType: 'purchase',
    entityId: request.purchaseRefId,
    actorId: staffId,
    approvedBy: null,
    details: payload,
    createdAt: createdAt,
  );

  return PostPurchaseResult(
    purchaseRefId: request.purchaseRefId,
    totalAmount: totalAmount,
    valueAdded: valueAdded,
    reusedExisting: false,
  );
}

PostPurchaseResult _replayResult(
  Database db,
  String purchaseRefId,
  List<PurchaseLineInput> lines,
) {
  var totalAmount = 0;
  for (final line in lines) {
    totalAmount = addInt64(totalAmount, multiplyInt64(line.qty, line.unitCost));
  }
  final rows = db.select(
    'SELECT COALESCE(SUM(value_delta), 0) AS total_value '
    'FROM stock_movements WHERE ref_type = ? AND ref_id = ?',
    ['purchase', purchaseRefId],
  );
  final valueAdded = rows.first['total_value'] as int;
  return PostPurchaseResult(
    purchaseRefId: purchaseRefId,
    totalAmount: totalAmount,
    valueAdded: valueAdded,
    reusedExisting: true,
  );
}

List<_ResolvedPurchaseLine> _resolvePurchase(
  Database db,
  List<PurchaseLineInput> lines,
) {
  final resolved = <_ResolvedPurchaseLine>[];
  for (final line in lines) {
    if (line.qty <= 0) {
      throw const DomainValidationException('qty pembelian wajib > 0.');
    }
    if (line.unitCost < 0) {
      throw const DomainValidationException('unit_cost tidak boleh negatif.');
    }
    final conversionFactor = readConversionFactor(
      db,
      productUnitId: line.productUnitId,
      productId: line.productId,
    );
    final qtyBase = multiplyInt64(line.qty, conversionFactor);
    final lineTotal = multiplyInt64(line.qty, line.unitCost);
    resolved.add(
      _ResolvedPurchaseLine(
        productId: line.productId,
        qtyBase: qtyBase,
        lineTotal: lineTotal,
      ),
    );
  }
  return resolved;
}

String _purchasePayload(String warehouseId, List<PurchaseLineInput> lines) {
  return canonicalJson({
    'warehouse_id': warehouseId,
    'lines': [
      for (final line in lines)
        {
          'product_id': line.productId,
          'product_unit_id': line.productUnitId,
          'qty': line.qty,
          'unit_cost': line.unitCost,
        },
    ],
  });
}
