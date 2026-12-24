/// Audit ulang batch sebelum `COMMIT` (ADR `0006` §5, `rules.md` §20.5).
///
/// Gagal satu cek = seluruh batch rollback. Semua cek membaca keadaan di
/// dalam transaksi yang belum commit.
library;

import 'package:sqlite3/sqlite3.dart';

import 'staged_event.dart';
import 'sync_errors.dart';

final RegExp _invoicePattern = RegExp(r'^[0-9A-Za-z]{4}-\d{6}-\d+$');

/// Ringkasan audit ulang yang lolos.
final class BatchReauditReport {
  const BatchReauditReport({
    required this.productCount,
    required this.movementCount,
    required this.appliedEventCount,
  });

  final int productCount;
  final int movementCount;
  final int appliedEventCount;
}

/// Menjalankan seluruh cek audit ulang batch [closingId].
BatchReauditReport runBatchReaudit(
  Database db, {
  required String closingId,
  required List<StagedEvent> appliedEvents,
}) {
  _requireForeignKeyCheck(db);
  final productCount = _requireStockCacheMatchesLedger(db);
  final movementCount = _requireStockInvariants(db);
  _requireBarcodeUniqueness(db);
  for (final event in appliedEvents) {
    _requireEventShape(event);
  }
  _requireReplaySequence(db, closingId: closingId, expected: appliedEvents.length);
  return BatchReauditReport(
    productCount: productCount,
    movementCount: movementCount,
    appliedEventCount: appliedEvents.length,
  );
}

void _requireForeignKeyCheck(Database db) {
  final rows = db.select('PRAGMA foreign_key_check');
  if (rows.isNotEmpty) {
    final row = rows.first;
    throw SyncReauditException(
      'foreign_key',
      'tabel ${row['table']} baris ${row['rowid']}',
    );
  }
}

int _requireStockCacheMatchesLedger(Database db) {
  final rows = db.select(
    'SELECT p.id, p.stock_qty, p.stock_value, p.cost_known, p.last_cost, '
    'COALESCE(SUM(m.qty_delta), 0) AS sum_qty, '
    'COALESCE(SUM(m.value_delta), 0) AS sum_value '
    'FROM products p LEFT JOIN stock_movements m ON m.product_id = p.id '
    'GROUP BY p.id',
  );
  for (final row in rows) {
    final productId = row['id'] as String;
    if ((row['stock_qty'] as int) != (row['sum_qty'] as int)) {
      throw SyncReauditException(
        'sum_qty',
        'produk $productId: cache ${row['stock_qty']} != SUM ${row['sum_qty']}',
      );
    }
    if ((row['stock_value'] as int) != (row['sum_value'] as int)) {
      throw SyncReauditException(
        'sum_value',
        'produk $productId: cache ${row['stock_value']} != '
            'SUM ${row['sum_value']}',
      );
    }
  }
  return rows.length;
}

int _requireStockInvariants(Database db) {
  final rows = db.select(
    'SELECT id, stock_qty, stock_value, last_cost, cost_known FROM products',
  );
  for (final row in rows) {
    final productId = row['id'] as String;
    final qty = row['stock_qty'] as int;
    final value = row['stock_value'] as int;
    if (value < 0) {
      throw SyncReauditException('stock_value', 'produk $productId negatif');
    }
    if (qty <= 0 && value != 0) {
      throw SyncReauditException(
        'zero_stock',
        'produk $productId: qty $qty tetapi value $value',
      );
    }
    if ((row['last_cost'] as int) < 0) {
      throw SyncReauditException('last_cost', 'produk $productId negatif');
    }
  }
  final movementCount =
      db.select('SELECT COUNT(*) AS c FROM stock_movements').first['c'] as int;
  return movementCount;
}

void _requireBarcodeUniqueness(Database db) {
  final duplicates = db.select(
    'SELECT barcode FROM product_units WHERE barcode IS NOT NULL '
    'GROUP BY barcode HAVING COUNT(*) > 1 LIMIT 1',
  );
  if (duplicates.isNotEmpty) {
    throw SyncReauditException(
      'barcode',
      'barcode ${duplicates.first['barcode']} duplikat di product_units',
    );
  }
  // Satuan usulan yang dikonfirmasi wajib tercermin 1:1 di master. Satuan
  // yang digabungkan tidak diperiksa karena memang memakai barcode barang
  // resmi lewat `temp_entity_aliases`.
  final copies = db.select(
    'SELECT su.id, su.barcode FROM staging_product_units su '
    'JOIN staging_products sp ON sp.id = su.temp_product_id '
    'WHERE sp.status = ? AND ('
    '  NOT EXISTS (SELECT 1 FROM product_units pu WHERE pu.id = su.id) OR '
    '  EXISTS (SELECT 1 FROM product_units pu WHERE pu.id = su.id '
    '    AND pu.barcode IS NOT su.barcode)'
    ') LIMIT 1',
    ['approved'],
  );
  if (copies.isNotEmpty) {
    throw SyncReauditException(
      'barcode',
      'satuan ${copies.first['id']} tidak tercermin di master',
    );
  }
}

void _requireEventShape(StagedEvent event) {
  if (event.lines.isEmpty && event.eventType != 'void_sale') {
    throw SyncReauditException('event_lines', 'event ${event.eventId} kosong');
  }
  if (event.eventType != 'sale') return;
  final total = event.totalAmount;
  final paid = event.paidAmount;
  final change = event.changeAmount;
  if (total == null || paid == null || change == null) {
    throw SyncReauditException('sale_shape', 'event ${event.eventId}');
  }
  if (paid != total + change) {
    throw SyncReauditException(
      'paid_total_change',
      'event ${event.eventId}: $paid != $total + $change',
    );
  }
  var lineSum = 0;
  for (final line in event.lines) {
    lineSum += line.lineTotal;
  }
  if (lineSum != total) {
    throw SyncReauditException(
      'sale_total_lines',
      'event ${event.eventId}: $total != jumlah baris $lineSum',
    );
  }
  final invoice = event.invoiceNumber;
  if (invoice == null || !_invoicePattern.hasMatch(invoice)) {
    throw SyncReauditException(
      'invoice_format',
      'event ${event.eventId}',
    );
  }
}

void _requireReplaySequence(
  Database db, {
  required String closingId,
  required int expected,
}) {
  final rows = db.select(
    'SELECT replay_seq FROM applied_events WHERE closing_id = ? '
    'ORDER BY replay_seq',
    [closingId],
  );
  if (rows.length != expected) {
    throw SyncReauditException(
      'replay_seq',
      'closing $closingId: ${rows.length} baris, diharapkan $expected',
    );
  }
  for (var index = 0; index < rows.length; index++) {
    final seq = rows[index]['replay_seq'] as int;
    if (seq != index + 1) {
      throw SyncReauditException(
        'replay_seq',
        'urutan $seq pada posisi ${index + 1}',
      );
    }
  }
}
