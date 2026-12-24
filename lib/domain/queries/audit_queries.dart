/// Query baca Menu Audit dan Batch Closing DB Utama (ADR `0006` §4-§6).
///
/// Read-only: keputusan admin ditulis oleh `lib/domain/sync/batch_closing.dart`,
/// bukan di sini. Nilai modal/persediaan **tidak** dibaca oleh layar ini.
library;

import 'package:sqlite3/sqlite3.dart';

import 'query_support.dart';

/// Jumlah per status karantina untuk satu hari kerja.
final class AuditDayRow {
  const AuditDayRow({
    required this.businessDate,
    required this.closingId,
    required this.closingStatus,
    required this.deviceCount,
    required this.staged,
    required this.quarantined,
    required this.applied,
    required this.rejected,
    required this.productProposals,
  });

  final String businessDate;

  /// Batch `open`/`applied` untuk tanggal ini, bila ada.
  final String? closingId;
  final String? closingStatus;

  /// Perangkat berbeda yang punya baris karantina pada tanggal ini.
  final int deviceCount;
  final int staged;
  final int quarantined;
  final int applied;
  final int rejected;

  /// Usulan barang baru berstatus `pending`.
  final int productProposals;

  /// True bila masih ada peristiwa yang bisa diproses Tutup Buku.
  bool get hasPendingWork => staged > 0 || quarantined > 0 || productProposals > 0;
}

/// Satu baris item peristiwa karantina.
final class AuditLineRow {
  const AuditLineRow({
    required this.lineNo,
    required this.conversionFactor,
    required this.qty,
    required this.unitPrice,
    required this.lineTotal,
    this.productId,
    this.tempProductId,
    this.unitId,
    this.tempUnitId,
    this.unitName,
  });

  final int lineNo;
  final int conversionFactor;
  final int qty;
  final int unitPrice;
  final int lineTotal;
  final String? productId;
  final String? tempProductId;
  final String? unitId;
  final String? tempUnitId;
  final String? unitName;

  /// Qty dalam satuan dasar.
  int get qtyBase => qty * conversionFactor;
}

/// Satu peristiwa karantina untuk layar Audit.
final class AuditEventRow {
  const AuditEventRow({
    required this.eventId,
    required this.deviceId,
    required this.eventType,
    required this.businessDate,
    required this.createdAt,
    required this.receivedAt,
    required this.warehouseId,
    required this.status,
    required this.lines,
    this.staffId,
    this.invoiceNumber,
    this.totalAmount,
    this.totalBayar,
    this.voidRefId,
    this.reason,
    this.rejectReason,
  });

  final String eventId;
  final String deviceId;
  final String eventType;
  final String businessDate;
  final String createdAt;
  final String receivedAt;
  final String warehouseId;

  /// `staged`, `quarantined`, `applied`, atau `rejected`.
  final String status;
  final List<AuditLineRow> lines;
  final String? staffId;
  final String? invoiceNumber;
  final int? totalAmount;
  final int? totalBayar;
  final String? voidRefId;
  final String? reason;
  final String? rejectReason;

  /// Menunggu keputusan admin (bukan hasil closing sebelumnya).
  bool get needsDecision => status == 'staged' || status == 'quarantined';
}

/// Satuan usulan barang baru dari perangkat Gudang.
final class AuditProductUnitRow {
  const AuditProductUnitRow({
    required this.id,
    required this.name,
    required this.conversionFactor,
    required this.isBaseUnit,
    required this.sellPrice,
    this.barcode,
  });

  final String id;
  final String name;
  final int conversionFactor;
  final bool isBaseUnit;
  final int sellPrice;
  final String? barcode;
}

/// Usulan barang baru (`staging_products.status = 'pending'`).
final class AuditProductProposalRow {
  const AuditProductProposalRow({
    required this.id,
    required this.deviceId,
    required this.name,
    required this.eventId,
    required this.createdAt,
    required this.units,
    this.category,
  });

  final String id;
  final String deviceId;
  final String name;
  final String eventId;
  final String createdAt;
  final List<AuditProductUnitRow> units;
  final String? category;
}

/// Perangkat terpasang (untuk menampilkan sumber paket).
final class AuditDeviceRow {
  const AuditDeviceRow({
    required this.id,
    required this.deviceCode,
    required this.allowedRole,
    required this.paired,
    this.label,
    this.revokedAt,
  });

  final String id;
  final String deviceCode;
  final String allowedRole;
  final bool paired;
  final String? label;
  final String? revokedAt;
}

/// Hari kerja yang punya baris karantina atau batch closing, terbaru dulu.
List<AuditDayRow> listAuditDays(Database db) {
  final rows = selectQuery(
    db,
    'SELECT business_date, '
    'SUM(CASE WHEN status = ? THEN 1 ELSE 0 END) AS staged, '
    'SUM(CASE WHEN status = ? THEN 1 ELSE 0 END) AS quarantined, '
    'SUM(CASE WHEN status = ? THEN 1 ELSE 0 END) AS applied, '
    'SUM(CASE WHEN status = ? THEN 1 ELSE 0 END) AS rejected, '
    'COUNT(DISTINCT device_id) AS device_count '
    'FROM staging_events GROUP BY business_date',
    ['staged', 'quarantined', 'applied', 'rejected'],
  );
  final proposalRows = selectQuery(
    db,
    'SELECT substr(created_at, 1, 10) AS day, COUNT(*) AS c '
    'FROM staging_products WHERE status = ? GROUP BY day',
    ['pending'],
  );
  final proposals = <String, int>{
    for (final row in proposalRows) row['day'] as String: row['c'] as int,
  };
  final batchRows = selectQuery(
    db,
    'SELECT id, business_date, status FROM batch_closings '
    'ORDER BY business_date DESC, created_at DESC',
  );
  final batches = <String, Row>{};
  for (final row in batchRows) {
    batches.putIfAbsent(row['business_date'] as String, () => row);
  }

  final days = <String>{
    for (final row in rows) row['business_date'] as String,
    for (final row in batchRows) row['business_date'] as String,
    ...proposals.keys,
  }.toList()..sort((a, b) => b.compareTo(a));

  return [
    for (final day in days)
      _dayRow(
        day,
        rows.isEmpty
            ? null
            : rows.where((row) => row['business_date'] == day).first,
        batches[day],
        proposals[day] ?? 0,
      ),
  ];
}

AuditDayRow _dayRow(
  String day,
  Row? staging,
  Row? batch,
  int proposals,
) {
  return AuditDayRow(
    businessDate: day,
    closingId: batch?['id'] as String?,
    closingStatus: batch?['status'] as String?,
    deviceCount: (staging?['device_count'] as int?) ?? 0,
    staged: (staging?['staged'] as int?) ?? 0,
    quarantined: (staging?['quarantined'] as int?) ?? 0,
    applied: (staging?['applied'] as int?) ?? 0,
    rejected: (staging?['rejected'] as int?) ?? 0,
    productProposals: proposals,
  );
}

/// Peristiwa satu hari kerja, termasuk yang sudah diproses (jejak audit).
List<AuditEventRow> listAuditEvents(
  Database db, {
  required String businessDate,
}) {
  final headers = selectQuery(
    db,
    'SELECT event_id, device_id, event_type, business_date, created_at, '
    'received_at, warehouse_id, staff_id, invoice_number, total_amount, '
    'total_bayar, void_ref_id, reason, status, reject_reason '
    'FROM staging_events WHERE business_date = ? '
    'ORDER BY created_at, event_type, event_id',
    [businessDate],
  );
  return [
    for (final row in headers)
      AuditEventRow(
        eventId: row['event_id'] as String,
        deviceId: row['device_id'] as String,
        eventType: row['event_type'] as String,
        businessDate: row['business_date'] as String,
        createdAt: row['created_at'] as String,
        receivedAt: row['received_at'] as String,
        warehouseId: row['warehouse_id'] as String,
        status: row['status'] as String,
        staffId: row['staff_id'] as String?,
        invoiceNumber: row['invoice_number'] as String?,
        totalAmount: row['total_amount'] as int?,
        totalBayar: row['total_bayar'] as int?,
        voidRefId: row['void_ref_id'] as String?,
        reason: row['reason'] as String?,
        rejectReason: row['reject_reason'] as String?,
        lines: _eventLines(db, row['event_id'] as String),
      ),
  ];
}

List<AuditLineRow> _eventLines(Database db, String eventId) {
  final rows = selectQuery(
    db,
    'SELECT line_no, product_id, temp_product_id, unit_id, temp_unit_id, '
    'unit_name, conversion_factor, qty, unit_price, line_total '
    'FROM staging_event_lines WHERE event_id = ? ORDER BY line_no',
    [eventId],
  );
  return [
    for (final row in rows)
      AuditLineRow(
        lineNo: row['line_no'] as int,
        conversionFactor: row['conversion_factor'] as int,
        qty: row['qty'] as int,
        unitPrice: row['unit_price'] as int,
        lineTotal: row['line_total'] as int,
        productId: row['product_id'] as String?,
        tempProductId: row['temp_product_id'] as String?,
        unitId: row['unit_id'] as String?,
        tempUnitId: row['temp_unit_id'] as String?,
        unitName: row['unit_name'] as String?,
      ),
  ];
}

/// Usulan barang baru yang masih `pending` (wajib diputuskan sebelum closing).
List<AuditProductProposalRow> listAuditProductProposals(
  Database db, {
  String? businessDate,
}) {
  final rows = selectQuery(
    db,
    'SELECT id, device_id, name, category, event_id, created_at '
    'FROM staging_products WHERE status = ?'
    '${businessDate == null ? '' : ' AND substr(created_at, 1, 10) = ?'} '
    'ORDER BY created_at, id',
    ['pending', ?businessDate],
  );
  return [
    for (final row in rows)
      AuditProductProposalRow(
        id: row['id'] as String,
        deviceId: row['device_id'] as String,
        name: row['name'] as String,
        category: row['category'] as String?,
        eventId: row['event_id'] as String,
        createdAt: row['created_at'] as String,
        units: _proposalUnits(db, row['id'] as String),
      ),
  ];
}

List<AuditProductUnitRow> _proposalUnits(Database db, String productId) {
  final rows = selectQuery(
    db,
    'SELECT id, name, barcode, conversion_factor, is_base_unit, sell_price '
    'FROM staging_product_units WHERE temp_product_id = ? ORDER BY id',
    [productId],
  );
  return [
    for (final row in rows)
      AuditProductUnitRow(
        id: row['id'] as String,
        name: row['name'] as String,
        conversionFactor: row['conversion_factor'] as int,
        isBaseUnit: (row['is_base_unit'] as int) == 1,
        sellPrice: row['sell_price'] as int,
        barcode: row['barcode'] as String?,
      ),
  ];
}

/// Gudang aktif untuk undangan pairing perangkat.
final class AuditWarehouseRow {
  const AuditWarehouseRow({
    required this.id,
    required this.name,
    required this.isDefault,
  });

  final String id;
  final String name;
  final bool isDefault;
}

/// Gudang aktif, gudang baku lebih dulu.
List<AuditWarehouseRow> listActiveWarehouses(Database db) {
  final rows = selectQuery(
    db,
    'SELECT id, name, is_default FROM warehouses '
    'WHERE is_active = 1 ORDER BY is_default DESC, name',
  );
  return [
    for (final row in rows)
      AuditWarehouseRow(
        id: row['id'] as String,
        name: row['name'] as String,
        isDefault: (row['is_default'] as int) == 1,
      ),
  ];
}

/// Perangkat terpasang (untuk menampilkan sumber paket).
List<AuditDeviceRow> listAuditDevices(Database db) {
  final rows = selectQuery(
    db,
    'SELECT id, device_code, label, allowed_role, sign_public_key, revoked_at '
    'FROM paired_devices WHERE deleted_at IS NULL '
    'ORDER BY allowed_role, device_code',
  );
  return [
    for (final row in rows)
      AuditDeviceRow(
        id: row['id'] as String,
        deviceCode: row['device_code'] as String,
        allowedRole: row['allowed_role'] as String,
        paired: (row['sign_public_key'] as String?) != null,
        label: row['label'] as String?,
        revokedAt: row['revoked_at'] as String?,
      ),
  ];
}
