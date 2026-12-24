/// Void penjualan: status `voided` + mutasi cermin + audit, satu transaksi.
library;

import 'package:sqlite3/sqlite3.dart';

import '../../core/db/database.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import 'costing.dart';
import 'domain_errors.dart';
import 'service_support.dart';

/// Permintaan void; [approvedBy] wajib admin yang menyetujui.
final class PostVoidRequest {
  const PostVoidRequest({
    required this.transactionId,
    required this.approvedBy,
    required this.voidReason,
  });

  final String transactionId;
  final String approvedBy;
  final String voidReason;
}

/// Hasil void.
final class PostVoidResult {
  const PostVoidResult({
    required this.transactionId,
    required this.mirroredQty,
    required this.mirroredValue,
  });

  final String transactionId;
  final int mirroredQty;
  final int mirroredValue;
}

/// Membalik seluruh mutasi `sale` milik transaksi dengan nilai tepat.
PostVoidResult postVoid(
  Database db,
  PostVoidRequest request, {
  Clock? clock,
  UuidV7Generator? ids,
}) => db.inTransaction(
  () => postVoidInTransaction(db, request, clock: clock, ids: ids),
);

/// Inti [postVoid] tanpa membuka transaksi baru.
///
/// Wajib dipanggil di dalam transaksi milik pemanggil (mis. replay Batch
/// Closing) agar seluruh batch commit/rollback bersama. Melempar
/// [StateError] bila dipanggil di luar transaksi supaya tidak ada tulisan
/// setengah jadi.
PostVoidResult postVoidInTransaction(
  Database db,
  PostVoidRequest request, {
  Clock? clock,
  UuidV7Generator? ids,
}) {
  if (db.autocommit) {
    throw StateError(
      'postVoidInTransaction wajib dipanggil di dalam transaksi.',
    );
  }
  if (!isUuidV7(request.transactionId)) {
    throw const DomainValidationException('transactionId harus UUIDv7.');
  }
  final approvedBy = requireNonEmpty(request.approvedBy, 'approvedBy');
  final reason = requireNonEmpty(request.voidReason, 'voidReason');
  final effectiveClock = clock ?? Clock();
  final voidedAt = formatUtcIso8601(effectiveClock.nowUtc());
  final idGen = ids ?? UuidV7Generator(clock: effectiveClock);

  final staffRows = db.select(
    'SELECT role, is_active FROM staff_users '
    'WHERE id = ? AND deleted_at IS NULL',
    [approvedBy],
  );
  if (staffRows.isEmpty) {
    throw const DomainNotFoundException('Admin penyetuju tidak ditemukan.');
  }
  final staff = staffRows.first;
  final role = staff['role'] as String;
  if ((role != 'owner' && role != 'admin') ||
      (staff['is_active'] as int) != 1) {
    throw const DomainValidationException(
      'approvedBy wajib owner/admin aktif.',
    );
  }

  final transactions = db.select(
    'SELECT id, staff_id, status FROM transactions WHERE id = ?',
    [request.transactionId],
  );
  if (transactions.isEmpty) {
    throw const DomainNotFoundException('Transaksi tidak ditemukan.');
  }
  final transaction = transactions.first;
  final status = transaction['status'] as String;
  if (status == 'voided') {
    throw const DomainValidationException('Transaksi sudah void.');
  }
  if (status != 'completed') {
    throw const DomainValidationException(
      'Hanya transaksi completed yang boleh void.',
    );
  }
  final originalStaffId = transaction['staff_id'] as String;

  final movements = db.select(
    'SELECT product_id, warehouse_id, qty_delta, value_delta '
    'FROM stock_movements WHERE ref_type = ? AND ref_id = ? '
    'AND movement_type = ? ORDER BY id',
    ['transaction', request.transactionId, 'sale'],
  );
  if (movements.isEmpty) {
    throw const DomainValidationException(
      'Transaksi tidak punya mutasi penjualan.',
    );
  }

  final states = <String, _VoidProductState>{};
  final applications = <_VoidApplication>[];
  for (final movement in movements) {
    final productId = movement['product_id'] as String;
    final state =
        states[productId] ??
        _VoidProductState.fromProduct(readProduct(db, productId));
    final mirrorQty = negateInt64(movement['qty_delta'] as int);
    final mirrorValue = negateInt64(movement['value_delta'] as int);
    final newQty = addInt64(state.qty, mirrorQty);
    final newValue = addInt64(state.value, mirrorValue);
    if (newValue < 0 || (newQty <= 0 && newValue > 0)) {
      throw const VoidInvariantConflictException();
    }
    states[productId] = state.after(qty: newQty, value: newValue);
    applications.add(
      _VoidApplication(
        productId: productId,
        warehouseId: movement['warehouse_id'] as String,
        mirrorQty: mirrorQty,
        mirrorValue: mirrorValue,
        newQty: newQty,
        newValue: newValue,
        costKnown: state.costKnown,
        lastCost: state.lastCost,
      ),
    );
  }

  var mirroredQty = 0;
  var mirroredValue = 0;
  for (final application in applications) {
    insertMovement(
      db,
      ids: idGen,
      productId: application.productId,
      warehouseId: application.warehouseId,
      movementType: 'void_sale',
      qtyDelta: application.mirrorQty,
      valueDelta: application.mirrorValue,
      refType: 'transaction',
      refId: request.transactionId,
      createdBy: approvedBy,
      createdAt: voidedAt,
    );
    updateProductCache(
      db,
      productId: application.productId,
      stockQty: application.newQty,
      stockValue: application.newValue,
      costKnown: application.costKnown,
      lastCost: application.lastCost,
      updatedAt: voidedAt,
    );
    mirroredQty = addInt64(mirroredQty, application.mirrorQty);
    mirroredValue = addInt64(mirroredValue, application.mirrorValue);
  }

  db.execute(
    'UPDATE transactions SET status = ?, approved_by = ?, voided_at = ?, '
    'void_reason = ?, updated_at = ? WHERE id = ?',
    ['voided', approvedBy, voidedAt, reason, voidedAt, request.transactionId],
  );

  insertAuditLog(
    db,
    ids: idGen,
    eventType: 'void_sale',
    entityType: 'transaction',
    entityId: request.transactionId,
    actorId: originalStaffId,
    approvedBy: approvedBy,
    details: canonicalJson({
      'reason': reason,
      'mirrored_qty': mirroredQty,
      'mirrored_value': mirroredValue,
    }),
    createdAt: voidedAt,
  );

  return PostVoidResult(
    transactionId: request.transactionId,
    mirroredQty: mirroredQty,
    mirroredValue: mirroredValue,
  );
}

final class _VoidProductState {
  const _VoidProductState({
    required this.qty,
    required this.value,
    required this.costKnown,
    required this.lastCost,
  });

  factory _VoidProductState.fromProduct(ProductState product) =>
      _VoidProductState(
        qty: product.stockQty,
        value: product.stockValue,
        costKnown: product.costKnown,
        lastCost: product.lastCost,
      );

  final int qty;
  final int value;
  final int costKnown;
  final int lastCost;

  _VoidProductState after({required int qty, required int value}) =>
      _VoidProductState(
        qty: qty,
        value: value,
        costKnown: costKnown,
        lastCost: lastCost,
      );
}

final class _VoidApplication {
  const _VoidApplication({
    required this.productId,
    required this.warehouseId,
    required this.mirrorQty,
    required this.mirrorValue,
    required this.newQty,
    required this.newValue,
    required this.costKnown,
    required this.lastCost,
  });

  final String productId;
  final String warehouseId;
  final int mirrorQty;
  final int mirrorValue;
  final int newQty;
  final int newValue;
  final int costKnown;
  final int lastCost;
}
