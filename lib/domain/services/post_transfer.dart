/// Transfer stok: draft tidak menyentuh stok; completed menulis dua mutasi.
library;

import 'package:sqlite3/sqlite3.dart';

import '../../core/db/database.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import 'costing.dart';
import 'domain_errors.dart';
import 'service_support.dart';

/// Satu baris transfer (qty dalam satuan [productUnitId]).
final class TransferLineInput {
  const TransferLineInput({
    required this.productId,
    required this.productUnitId,
    required this.qty,
  });

  final String productId;
  final String productUnitId;
  final int qty;
}

/// Permintaan transfer. [complete] true langsung menyelesaikan dalam transaksi.
final class PostTransferRequest {
  const PostTransferRequest({
    required this.transferId,
    required this.fromWarehouseId,
    required this.toWarehouseId,
    required this.createdBy,
    required this.lines,
    this.complete = false,
    this.note,
  });

  final String transferId;
  final String fromWarehouseId;
  final String toWarehouseId;
  final String createdBy;
  final List<TransferLineInput> lines;
  final bool complete;
  final String? note;
}

/// Hasil transfer.
final class PostTransferResult {
  const PostTransferResult({
    required this.transferId,
    required this.status,
    required this.itemCount,
  });

  final String transferId;
  final String status;
  final int itemCount;
}

final class _ResolvedTransferLine {
  const _ResolvedTransferLine({
    required this.productId,
    required this.productUnitId,
    required this.qty,
    required this.conversionFactor,
    required this.qtyBase,
  });

  final String productId;
  final String productUnitId;
  final int qty;
  final int conversionFactor;
  final int qtyBase;
}

/// Membuat transfer (draft atau langsung completed) dalam satu transaksi.
PostTransferResult postTransfer(
  Database db,
  PostTransferRequest request, {
  Clock? clock,
  UuidV7Generator? ids,
}) {
  if (!isUuidV7(request.transferId)) {
    throw const DomainValidationException('transferId harus UUIDv7.');
  }
  final fromWarehouseId = requireNonEmpty(
    request.fromWarehouseId,
    'fromWarehouseId',
  );
  final toWarehouseId = requireNonEmpty(request.toWarehouseId, 'toWarehouseId');
  if (fromWarehouseId == toWarehouseId) {
    throw const DomainValidationException(
      'Gudang asal dan tujuan wajib berbeda.',
    );
  }
  final createdBy = requireNonEmpty(request.createdBy, 'createdBy');
  if (request.lines.isEmpty) {
    throw const DomainValidationException(
      'Transfer wajib punya minimal 1 item.',
    );
  }
  final effectiveClock = clock ?? Clock();
  final createdAt = formatUtcIso8601(effectiveClock.nowUtc());
  final idGen = ids ?? UuidV7Generator(clock: effectiveClock);

  return db.inTransaction(() {
    final existing = db.select('SELECT 1 FROM stock_transfers WHERE id = ?', [
      request.transferId,
    ]);
    if (existing.isNotEmpty) {
      throw const DomainValidationException('Transfer sudah ada.');
    }
    final lines = _resolveLines(db, request.lines);

    db.execute(
      'INSERT INTO stock_transfers (id, from_warehouse_id, to_warehouse_id, '
      'status, created_by, completed_at, note, created_at, updated_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        request.transferId,
        fromWarehouseId,
        toWarehouseId,
        'draft',
        createdBy,
        null,
        request.note,
        createdAt,
        createdAt,
      ],
    );
    _insertItems(
      db,
      ids: idGen,
      transferId: request.transferId,
      lines: lines,
      createdAt: createdAt,
    );

    var status = 'draft';
    if (request.complete) {
      _writeCompletedMovements(
        db,
        ids: idGen,
        transferId: request.transferId,
        fromWarehouseId: fromWarehouseId,
        toWarehouseId: toWarehouseId,
        createdBy: createdBy,
        lines: lines,
        createdAt: createdAt,
      );
      db.execute(
        'UPDATE stock_transfers SET status = ?, completed_at = ?, '
        'updated_at = ? WHERE id = ?',
        ['completed', createdAt, createdAt, request.transferId],
      );
      status = 'completed';
    }

    insertAuditLog(
      db,
      ids: idGen,
      eventType: 'transfer',
      entityType: 'stock_transfer',
      entityId: request.transferId,
      actorId: createdBy,
      approvedBy: null,
      details: canonicalJson({
        'from_warehouse_id': fromWarehouseId,
        'to_warehouse_id': toWarehouseId,
        'status': status,
        'item_count': lines.length,
      }),
      createdAt: createdAt,
    );

    return PostTransferResult(
      transferId: request.transferId,
      status: status,
      itemCount: lines.length,
    );
  });
}

/// Menyelesaikan transfer draft yang sudah ada.
PostTransferResult completeTransfer(
  Database db, {
  required String transferId,
  Clock? clock,
  UuidV7Generator? ids,
}) {
  if (!isUuidV7(transferId)) {
    throw const DomainValidationException('transferId harus UUIDv7.');
  }
  final effectiveClock = clock ?? Clock();
  final completedAt = formatUtcIso8601(effectiveClock.nowUtc());
  final idGen = ids ?? UuidV7Generator(clock: effectiveClock);

  return db.inTransaction(() {
    final headers = db.select(
      'SELECT from_warehouse_id, to_warehouse_id, status, created_by '
      'FROM stock_transfers WHERE id = ?',
      [transferId],
    );
    if (headers.isEmpty) {
      throw const DomainNotFoundException('Transfer tidak ditemukan.');
    }
    final header = headers.first;
    if ((header['status'] as String) == 'completed') {
      throw const DomainValidationException('Transfer sudah completed.');
    }

    final itemRows = db.select(
      'SELECT id, product_id, product_unit_id, qty, conversion_factor, '
      'qty_base FROM stock_transfer_items WHERE transfer_id = ? ORDER BY id',
      [transferId],
    );
    if (itemRows.isEmpty) {
      throw const DomainValidationException('Transfer tidak punya item.');
    }
    final lines = [
      for (final row in itemRows)
        _ResolvedTransferLine(
          productId: row['product_id'] as String,
          productUnitId: row['product_unit_id'] as String,
          qty: row['qty'] as int,
          conversionFactor: row['conversion_factor'] as int,
          qtyBase: row['qty_base'] as int,
        ),
    ];

    _writeCompletedMovements(
      db,
      ids: idGen,
      transferId: transferId,
      fromWarehouseId: header['from_warehouse_id'] as String,
      toWarehouseId: header['to_warehouse_id'] as String,
      createdBy: header['created_by'] as String,
      lines: lines,
      createdAt: completedAt,
    );
    db.execute(
      'UPDATE stock_transfers SET status = ?, completed_at = ?, '
      'updated_at = ? WHERE id = ?',
      ['completed', completedAt, completedAt, transferId],
    );
    insertAuditLog(
      db,
      ids: idGen,
      eventType: 'transfer',
      entityType: 'stock_transfer',
      entityId: transferId,
      actorId: header['created_by'] as String,
      approvedBy: null,
      details: canonicalJson({
        'from_warehouse_id': header['from_warehouse_id'],
        'to_warehouse_id': header['to_warehouse_id'],
        'status': 'completed',
        'item_count': lines.length,
      }),
      createdAt: completedAt,
    );

    return PostTransferResult(
      transferId: transferId,
      status: 'completed',
      itemCount: lines.length,
    );
  });
}

/// Menghapus transfer draft: item lebih dulu, lalu header.
void deleteTransferDraft(Database db, {required String transferId}) {
  db.inTransaction(() {
    final headers = db.select(
      'SELECT status FROM stock_transfers WHERE id = ?',
      [transferId],
    );
    if (headers.isEmpty) {
      throw const DomainNotFoundException('Transfer tidak ditemukan.');
    }
    if ((headers.first['status'] as String) == 'completed') {
      throw const DomainValidationException(
        'Transfer completed tidak boleh dihapus.',
      );
    }
    db.execute('DELETE FROM stock_transfer_items WHERE transfer_id = ?', [
      transferId,
    ]);
    db.execute('DELETE FROM stock_transfers WHERE id = ?', [transferId]);
  });
}

List<_ResolvedTransferLine> _resolveLines(
  Database db,
  List<TransferLineInput> lines,
) {
  final resolved = <_ResolvedTransferLine>[];
  for (final line in lines) {
    if (line.qty <= 0) {
      throw const DomainValidationException('qty transfer wajib > 0.');
    }
    final conversionFactor = readConversionFactor(
      db,
      productUnitId: line.productUnitId,
      productId: line.productId,
    );
    resolved.add(
      _ResolvedTransferLine(
        productId: line.productId,
        productUnitId: line.productUnitId,
        qty: line.qty,
        conversionFactor: conversionFactor,
        qtyBase: multiplyInt64(line.qty, conversionFactor),
      ),
    );
  }
  return resolved;
}

void _insertItems(
  Database db, {
  required UuidV7Generator ids,
  required String transferId,
  required List<_ResolvedTransferLine> lines,
  required String createdAt,
}) {
  for (final line in lines) {
    db.execute(
      'INSERT INTO stock_transfer_items (id, transfer_id, product_id, '
      'product_unit_id, qty, conversion_factor, qty_base, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [
        ids.nextId(),
        transferId,
        line.productId,
        line.productUnitId,
        line.qty,
        line.conversionFactor,
        line.qtyBase,
        createdAt,
      ],
    );
  }
}

void _writeCompletedMovements(
  Database db, {
  required UuidV7Generator ids,
  required String transferId,
  required String fromWarehouseId,
  required String toWarehouseId,
  required String createdBy,
  required List<_ResolvedTransferLine> lines,
  required String createdAt,
}) {
  for (final line in lines) {
    insertMovement(
      db,
      ids: ids,
      productId: line.productId,
      warehouseId: fromWarehouseId,
      movementType: 'transfer_out',
      qtyDelta: negateInt64(line.qtyBase),
      valueDelta: 0,
      refType: 'transfer',
      refId: transferId,
      createdBy: createdBy,
      createdAt: createdAt,
    );
    insertMovement(
      db,
      ids: ids,
      productId: line.productId,
      warehouseId: toWarehouseId,
      movementType: 'transfer_in',
      qtyDelta: line.qtyBase,
      valueDelta: 0,
      refType: 'transfer',
      refId: transferId,
      createdBy: createdBy,
      createdAt: createdAt,
    );
  }
}
