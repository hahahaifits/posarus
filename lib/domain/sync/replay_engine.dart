/// Replay peristiwa karantina ke buku besar DB Utama (ADR `0006` §5).
///
/// Seluruh fungsi di sini wajib dipanggil di dalam satu transaksi batch
/// (lihat `batch_closing.dart`). Nilai persediaan dihitung oleh
/// `lib/domain/services/costing.dart` apa adanya; tidak ada aturan pembulatan
/// baru.
library;

import 'package:sqlite3/sqlite3.dart';

import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import '../services/costing.dart';
import '../services/post_purchase.dart'
    show ensureSupplier, kLegacySupplierName;
import '../services/post_sale.dart';
import '../services/post_void.dart';
import '../services/service_support.dart';
import 'staged_event.dart';
import 'sync_errors.dart';

/// Baris staging yang sudah dipetakan ke ID resmi.
final class ResolvedStagedLine {
  const ResolvedStagedLine({
    required this.lineNo,
    required this.productId,
    required this.unitId,
    required this.conversionFactor,
    required this.qty,
    required this.unitPrice,
    required this.lineTotal,
    this.note,
  });

  final int lineNo;
  final String productId;
  final String unitId;
  final int conversionFactor;
  final int qty;
  final int unitPrice;
  final int lineTotal;
  final String? note;

  /// Qty dalam satuan dasar.
  int get qtyBase => multiplyInt64(qty, conversionFactor);
}

/// Membaca `staging_events` berstatus `staged` untuk satu hari kerja.
List<StagedEvent> loadStagedEvents(
  Database db, {
  required String businessDate,
}) {
  final headers = db.select(
    'SELECT event_id, device_id, event_type, business_date, created_at, '
    'warehouse_id, counterparty_warehouse_id, staff_id, invoice_number, '
    'payment_method, total_amount, paid_amount, change_amount, total_bayar, '
    'supplier_name, void_ref_id, reason, status, replay_seq '
    'FROM staging_events WHERE business_date = ? AND status = ? '
    'ORDER BY event_id',
    [businessDate, 'staged'],
  );
  final events = <StagedEvent>[];
  for (final row in headers) {
    final eventId = row['event_id'] as String;
    final lineRows = db.select(
      'SELECT line_no, product_id, temp_product_id, unit_id, temp_unit_id, '
      'unit_name, conversion_factor, qty, unit_price, line_total, note '
      'FROM staging_event_lines WHERE event_id = ? ORDER BY line_no',
      [eventId],
    );
    events.add(
      StagedEvent(
        eventId: eventId,
        deviceId: row['device_id'] as String,
        eventType: row['event_type'] as String,
        businessDate: row['business_date'] as String,
        createdAt: row['created_at'] as String,
        warehouseId: row['warehouse_id'] as String,
        counterpartyWarehouseId: row['counterparty_warehouse_id'] as String?,
        staffId: row['staff_id'] as String?,
        invoiceNumber: row['invoice_number'] as String?,
        paymentMethod: row['payment_method'] as String?,
        totalAmount: row['total_amount'] as int?,
        paidAmount: row['paid_amount'] as int?,
        changeAmount: row['change_amount'] as int?,
        totalBayar: row['total_bayar'] as int?,
        supplierName: row['supplier_name'] as String?,
        voidRefId: row['void_ref_id'] as String?,
        reason: row['reason'] as String?,
        status: row['status'] as String?,
        replaySeq: row['replay_seq'] as int?,
        lines: [
          for (final line in lineRows)
            StagedLine(
              lineNo: line['line_no'] as int,
              productId: line['product_id'] as String?,
              tempProductId: line['temp_product_id'] as String?,
              unitId: line['unit_id'] as String?,
              tempUnitId: line['temp_unit_id'] as String?,
              unitName: line['unit_name'] as String?,
              conversionFactor: line['conversion_factor'] as int,
              qty: line['qty'] as int,
              unitPrice: line['unit_price'] as int,
              lineTotal: line['line_total'] as int,
              note: line['note'] as String?,
            ),
        ],
      ),
    );
  }
  return events;
}

/// Memetakan seluruh baris [event] ke ID resmi dan memvalidasi faktornya.
List<ResolvedStagedLine> resolveStagedLines(
  Database db,
  StagedEvent event,
) {
  final resolved = <ResolvedStagedLine>[];
  for (final line in event.lines) {
    final productId = _resolveProductId(db, line);
    final unitId = _resolveUnitId(db, line, productId: productId);
    final unit = db.select(
      'SELECT conversion_factor FROM product_units WHERE id = ?',
      [unitId],
    );
    if (unit.isEmpty) {
      throw SyncValidationException('Satuan resmi $unitId tidak ditemukan.');
    }
    // Master resmi adalah kebenaran: koreksi admin (mis. faktor 12 -> 10 di
    // AT-08) wajib mengubah `qty_base` replay, bukan ditolak sebagai selisih.
    final factor = unit.first['conversion_factor'] as int;
    if (factor <= 0) {
      throw SyncValidationException('Faktor satuan $unitId tidak valid.');
    }
    resolved.add(
      ResolvedStagedLine(
        lineNo: line.lineNo,
        productId: productId,
        unitId: unitId,
        conversionFactor: factor,
        qty: line.qty,
        unitPrice: line.unitPrice,
        lineTotal: line.lineTotal,
        note: line.note,
      ),
    );
  }
  return resolved;
}

/// Menerapkan satu peristiwa ke buku besar; wajib di dalam transaksi batch.
void replayStagedEvent(
  Database db,
  StagedEvent event, {
  required List<ResolvedStagedLine> lines,
  required String closingId,
  required String approvedBy,
  required UuidV7Generator ids,
}) {
  if (db.autocommit) {
    throw StateError('replayStagedEvent wajib di dalam transaksi batch.');
  }
  switch (event.eventType) {
    case 'sale':
      _replaySale(db, event, lines: lines, approvedBy: approvedBy, ids: ids);
    case 'purchase':
      _replayPurchase(
        db,
        event,
        lines: lines,
        closingId: closingId,
        approvedBy: approvedBy,
        ids: ids,
      );
    case 'void_sale':
      _replayVoidSale(db, event, approvedBy: approvedBy, ids: ids);
    default:
      throw SyncPhaseException(
        'Jenis event ${event.eventType} belum aktif pada fase 1.',
      );
  }
}

/// True bila `void_sale` [event] punya penjualan yang bisa dibatalkan.
bool isVoidReplayable(Database db, StagedEvent event) {
  if (event.eventType != 'void_sale') return true;
  final refId = event.voidRefId;
  if (refId == null) return false;
  final rows = db.select(
    'SELECT status FROM transactions WHERE id = ?',
    [refId],
  );
  if (rows.isEmpty) return false;
  return (rows.first['status'] as String) == 'completed';
}

String _resolveProductId(Database db, StagedLine line) {
  final official = line.productId;
  if (official != null) return official;
  final tempId = line.tempProductId;
  if (tempId == null) {
    throw const SyncValidationException('Baris tanpa produk.');
  }
  final alias = db.select(
    'SELECT official_id FROM temp_entity_aliases '
    'WHERE temp_id = ? AND entity_type = ?',
    [tempId, 'product'],
  );
  if (alias.isNotEmpty) return alias.first['official_id'] as String;
  if (db.select('SELECT 1 FROM products WHERE id = ?', [tempId]).isNotEmpty) {
    return tempId;
  }
  throw SyncValidationException('Produk sementara $tempId belum dikonfirmasi.');
}

String _resolveUnitId(
  Database db,
  StagedLine line, {
  required String productId,
}) {
  final official = line.unitId;
  String unitId;
  if (official != null) {
    unitId = official;
  } else {
    final tempId = line.tempUnitId;
    if (tempId == null) {
      throw const SyncValidationException('Baris tanpa satuan.');
    }
    final alias = db.select(
      'SELECT official_id FROM temp_entity_aliases '
      'WHERE temp_id = ? AND entity_type = ?',
      [tempId, 'unit'],
    );
    if (alias.isNotEmpty) {
      unitId = alias.first['official_id'] as String;
    } else {
      unitId = tempId;
    }
  }
  final rows = db.select(
    'SELECT product_id FROM product_units WHERE id = ?',
    [unitId],
  );
  if (rows.isEmpty) {
    throw SyncValidationException('Satuan resmi $unitId tidak ditemukan.');
  }
  if ((rows.first['product_id'] as String) != productId) {
    throw SyncValidationException('Satuan $unitId bukan milik produk $productId.');
  }
  return unitId;
}

void _replaySale(
  Database db,
  StagedEvent event, {
  required List<ResolvedStagedLine> lines,
  required String approvedBy,
  required UuidV7Generator ids,
}) {
  final invoiceNumber = event.invoiceNumber;
  final staffId = event.staffId;
  final paymentMethod = event.paymentMethod;
  final paidAmount = event.paidAmount;
  if (invoiceNumber == null ||
      staffId == null ||
      paymentMethod == null ||
      paidAmount == null) {
    throw const SyncValidationException('Bentuk event sale tidak lengkap.');
  }
  final clock = Clock.fixed(DateTime.parse(event.createdAt));
  postSaleInTransaction(
    db,
    PostSaleRequest(
      transactionId: event.eventId,
      warehouseId: event.warehouseId,
      staffId: staffId,
      paymentMethod: paymentMethod,
      paidAmount: paidAmount,
      invoiceNumber: invoiceNumber,
      lines: [
        for (final line in lines)
          SaleLineInput(
            productId: line.productId,
            productUnitId: line.unitId,
            qty: line.qty,
            unitPrice: line.unitPrice,
          ),
      ],
    ),
    clock: clock,
    ids: ids,
  );
}

void _replayPurchase(
  Database db,
  StagedEvent event, {
  required List<ResolvedStagedLine> lines,
  required String closingId,
  required String approvedBy,
  required UuidV7Generator ids,
}) {
  final totalBayar = event.totalBayar;
  if (totalBayar == null || totalBayar < 0) {
    throw const SyncValidationException('purchase wajib total_bayar >= 0.');
  }
  final createdBy = requireNonEmpty(event.staffId, 'staffId');
  final amounts = _apportionNotaTotal(totalBayar, lines);
  final createdAt = event.createdAt;
  final supplierName = (event.supplierName ?? '').trim().isEmpty
      ? kLegacySupplierName
      : event.supplierName!.trim();
  final supplierId = ensureSupplier(
    db,
    name: supplierName,
    createdAt: createdAt,
    ids: ids,
  );
  db.execute(
    'INSERT INTO purchases (id, supplier_id, warehouse_id, staff_id, '
    'business_date, total_amount, note, source, created_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [
      event.eventId,
      supplierId,
      event.warehouseId,
      createdBy,
      event.businessDate,
      totalBayar,
      event.reason,
      'cw',
      createdAt,
    ],
  );
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    db.execute(
      'INSERT INTO purchase_items (purchase_id, line_no, product_id, '
      'product_unit_id, qty, conversion_factor, qty_base, unit_cost, '
      'line_total, note) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        event.eventId,
        line.lineNo,
        line.productId,
        line.unitId,
        line.qty,
        line.conversionFactor,
        line.qtyBase,
        line.unitPrice,
        line.lineTotal,
        line.note,
      ],
    );
  }
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    final product = readProduct(db, line.productId);
    if (product.isActive != 1) {
      throw SyncValidationException('Produk ${line.productId} tidak aktif.');
    }
    final cost = applyPurchaseCost(
      qtyStok: product.stockQty,
      stockValue: product.stockValue,
      qtyBeli: line.qtyBase,
      totalBayar: amounts[index],
      lastCost: product.lastCost,
      costKnown: product.costKnown,
    );
    final added = subtractInt64(cost.stockValue, product.stockValue);
    insertMovement(
      db,
      ids: ids,
      productId: line.productId,
      warehouseId: event.warehouseId,
      movementType: 'purchase',
      qtyDelta: line.qtyBase,
      valueDelta: added,
      refType: 'purchase',
      refId: event.eventId,
      createdBy: createdBy,
      createdAt: createdAt,
      note: 'sync ${event.deviceId}',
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
  }
  insertAuditLog(
    db,
    ids: ids,
    eventType: 'purchase',
    entityType: 'purchase',
    entityId: event.eventId,
    actorId: event.staffId,
    approvedBy: approvedBy,
    details: canonicalJson({
      'ref_id': event.eventId,
      'closing_id': closingId,
      'device_id': event.deviceId,
      'warehouse_id': event.warehouseId,
      'total_bayar': totalBayar,
      'lines': [
        for (var index = 0; index < lines.length; index++)
          {
            'product_id': lines[index].productId,
            'qty_base': lines[index].qtyBase,
            'amount': amounts[index],
          },
      ],
    }),
    createdAt: createdAt,
  );
}

void _replayVoidSale(
  Database db,
  StagedEvent event, {
  required String approvedBy,
  required UuidV7Generator ids,
}) {
  final refId = event.voidRefId;
  final reason = event.reason;
  if (refId == null) {
    throw const SyncValidationException('void_ref_id wajib diisi.');
  }
  if (reason == null || reason.trim().isEmpty) {
    throw const SyncValidationException('void_sale wajib punya alasan.');
  }
  postVoidInTransaction(
    db,
    PostVoidRequest(
      transactionId: refId,
      approvedBy: approvedBy,
      voidReason: reason,
    ),
    clock: Clock.fixed(DateTime.parse(event.createdAt)),
    ids: ids,
  );
}

/// Membagi total nota ke baris secara proporsional dan deterministik.
///
/// Bobot memakai `line_total` bila ada nilainya, selain itu `qty_base`. Baris
/// terakhir menyerap sisa pembulatan sehingga `SUM(hasil) = total` persis
/// (vektor terkunci: nota 200000 untuk 3 renceng -> bukan 6667 * 30).
List<int> _apportionNotaTotal(int total, List<ResolvedStagedLine> lines) {
  if (lines.isEmpty) {
    throw const SyncValidationException('Pembelian tanpa baris.');
  }
  final weights = <int>[];
  var weightSum = 0;
  for (final line in lines) {
    final weight = line.lineTotal > 0 ? line.lineTotal : line.qtyBase;
    weights.add(weight);
    weightSum = addInt64(weightSum, weight);
  }
  if (weightSum <= 0) {
    throw const SyncValidationException('Bobot pembelian wajib > 0.');
  }
  var cumulative = 0;
  var previous = 0;
  final amounts = <int>[];
  for (final weight in weights) {
    cumulative = addInt64(cumulative, weight);
    final target = divRoundHalfUp(multiplyInt64(total, cumulative), weightSum);
    amounts.add(subtractInt64(target, previous));
    previous = target;
  }
  return amounts;
}
