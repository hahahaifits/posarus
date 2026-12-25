/// Penulisan paket perangkat ke lapisan karantina (ADR `0006` §3-§4).
///
/// Peristiwa `C&W` **tidak pernah** menulis langsung ke `products`,
/// `stock_movements`, atau `transactions`. Fungsi di sini hanya mengisi
/// `staging_*` setelah validasi bentuk dasar + dedup `event_id`.
library;

import 'package:sqlite3/sqlite3.dart';

import '../../core/crypto/hex_codec.dart';
import '../../core/db/database.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import '../services/costing.dart';
import '../services/service_support.dart';
import 'sync_errors.dart';
/// Batas selisih jam perangkat sebelum masuk karantina `clock_skew`.
const Duration kClockSkewTolerance = Duration(minutes: 15);

/// Jenis peristiwa yang boleh diparkir di `staging_events`.
const Set<String> kStagingEventTypes = {
  'sale',
  'purchase',
  'void_sale',
  'adjustment',
  'transfer',
};

final RegExp _businessDatePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');
final RegExp _utcIsoPattern =
    RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$');
final RegExp _invoicePattern = RegExp(
  r'^[0-9A-Za-z]{4}-\d{6}-\d+$',
);

/// Satu baris item paket perangkat.
final class StageLineInput {
  const StageLineInput({
    required this.lineNo,
    required this.conversionFactor,
    required this.qty,
    required this.unitPrice,
    this.productId,
    this.tempProductId,
    this.unitId,
    this.tempUnitId,
    this.unitName,
    this.note,
  });

  final int lineNo;
  final int conversionFactor;
  final int qty;
  final int unitPrice;
  final String? productId;
  final String? tempProductId;
  final String? unitId;
  final String? tempUnitId;
  final String? unitName;
  final String? note;

  /// Total baris sesuai CHECK `staging_event_lines`.
  int get lineTotal => multiplyInt64(qty, unitPrice);
}

/// Satu satuan usulan barang baru (`local_temp`).
final class StageProductUnitInput {
  const StageProductUnitInput({
    required this.tempUnitId,
    required this.name,
    required this.conversionFactor,
    required this.isBaseUnit,
    this.barcode,
    this.sellPrice = 0,
  });

  final String tempUnitId;
  final String name;
  final int conversionFactor;
  final bool isBaseUnit;
  final String? barcode;
  final int sellPrice;
}

/// Usulan barang baru dari perangkat Gudang.
final class StageProductInput {
  const StageProductInput({
    required this.tempProductId,
    required this.name,
    required this.units,
    this.category,
  });

  final String tempProductId;
  final String name;
  final String? category;
  final List<StageProductUnitInput> units;
}

/// Permintaan parkir satu peristiwa perangkat.
final class StageEventRequest {
  const StageEventRequest({
    required this.eventId,
    required this.deviceId,
    required this.eventType,
    required this.businessDate,
    required this.createdAt,
    required this.warehouseId,
    required this.payloadSha256,
    required this.lines,
    this.staffId,
    this.invoiceNumber,
    this.paymentMethod,
    this.totalAmount,
    this.paidAmount,
    this.changeAmount,
    this.totalBayar,
    this.supplierName,
    this.counterpartyWarehouseId,
    this.voidRefId,
    this.reason,
    this.product,
    this.receivedAt,
  });

  final String eventId;
  final String deviceId;
  final String eventType;
  final String businessDate;
  final String createdAt;
  final String warehouseId;
  final String payloadSha256;
  final List<StageLineInput> lines;
  final String? staffId;
  final String? invoiceNumber;
  final String? paymentMethod;
  final int? totalAmount;
  final int? paidAmount;
  final int? changeAmount;
  final int? totalBayar;
  final String? supplierName;
  final String? counterpartyWarehouseId;
  final String? voidRefId;
  final String? reason;
  final StageProductInput? product;
  final String? receivedAt;
}

/// Hasil parkir satu peristiwa.
final class StageEventResult {
  const StageEventResult({
    required this.status,
    required this.duplicated,
    this.quarantineReason,
  });

  /// `staged` atau `quarantined`.
  final String status;

  /// True bila `event_id` sudah pernah masuk (impor ganda diabaikan).
  final bool duplicated;

  /// Alasan karantina (`role_violation`, `device_revoked`, `clock_skew`).
  final String? quarantineReason;
}

/// Memarkir satu peristiwa atomik (transaksi sendiri).
StageEventResult stageEvent(
  Database db,
  StageEventRequest request, {
  Clock? clock,
}) => db.inTransaction(
  () => stageEventInTransaction(db, request, clock: clock),
);

/// Inti [stageEvent] tanpa membuka transaksi baru.
///
/// Wajib dipanggil di dalam transaksi impor paket agar satu berkas
/// commit/rollback bersama.
StageEventResult stageEventInTransaction(
  Database db,
  StageEventRequest request, {
  Clock? clock,
}) {
  if (db.autocommit) {
    throw StateError(
      'stageEventInTransaction wajib dipanggil di dalam transaksi.',
    );
  }
  if (!isUuidV7(request.eventId)) {
    throw const SyncValidationException('event_id harus UUIDv7.');
  }
  if (!kStagingEventTypes.contains(request.eventType)) {
    throw const SyncValidationException('event_type tidak dikenal.');
  }
  if (!_businessDatePattern.hasMatch(request.businessDate)) {
    throw const SyncValidationException('business_date wajib YYYY-MM-DD.');
  }
  if (!_utcIsoPattern.hasMatch(request.createdAt)) {
    throw const SyncValidationException(
      'created_at wajib ISO-8601 UTC berakhiran Z.',
    );
  }
  if (request.payloadSha256.length != 64 ||
      !isLowerHex(request.payloadSha256)) {
    throw const SyncValidationException(
      'payload_sha256 wajib 64 karakter hex huruf kecil.',
    );
  }
  // `void_sale` boleh tanpa baris: pembatalan mengacu ke transaksi, bukan
  // item. Jenis lain wajib punya item agar nilai replay tidak ambigu.
  if (request.lines.isEmpty && request.eventType != 'void_sale') {
    throw const SyncValidationException('Peristiwa wajib punya item.');
  }

  final deviceRows = db.select(
    'SELECT allowed_role, revoked_at FROM paired_devices '
    'WHERE id = ? AND deleted_at IS NULL',
    [request.deviceId],
  );
  if (deviceRows.isEmpty) {
    throw const SyncValidationException('Perangkat tidak dikenal.');
  }
  final device = deviceRows.first;
  final role = device['allowed_role'] as String;
  final revokedAt = device['revoked_at'] as String?;

  final duplicated = db.select(
    'SELECT 1 FROM staging_events WHERE event_id = ? LIMIT 1',
    [request.eventId],
  ).isNotEmpty ||
      db.select(
        'SELECT 1 FROM applied_events WHERE event_id = ? LIMIT 1',
        [request.eventId],
      ).isNotEmpty;
  if (duplicated) {
    return const StageEventResult(
      status: 'staged',
      duplicated: true,
    );
  }

  final receivedAt = request.receivedAt ??
      formatUtcIso8601((clock ?? Clock()).nowUtc());
  if (!_utcIsoPattern.hasMatch(receivedAt)) {
    throw const SyncValidationException(
      'received_at wajib ISO-8601 UTC berakhiran Z.',
    );
  }

  _validateEventShape(request, role);

  String? quarantineReason;
  if (revokedAt != null && request.createdAt.compareTo(revokedAt) > 0) {
    quarantineReason = 'device_revoked';
  } else if (!_roleAllows(role, request.eventType)) {
    quarantineReason = 'role_violation';
  } else {
    final skew = DateTime.parse(receivedAt)
        .difference(DateTime.parse(request.createdAt))
        .abs();
    if (skew > kClockSkewTolerance) {
      quarantineReason = 'clock_skew';
    }
  }

  final status = quarantineReason == null ? 'staged' : 'quarantined';
  db.execute(
    'INSERT INTO staging_events (event_id, device_id, event_type, '
    'business_date, created_at, received_at, warehouse_id, '
    'counterparty_warehouse_id, staff_id, invoice_number, payment_method, '
    'total_amount, paid_amount, change_amount, total_bayar, supplier_name, '
    'void_ref_id, reason, closing_id, status, replay_seq, payload_sha256, '
    'reject_reason) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, '
    'NULL, ?, ?)',
    [
      request.eventId,
      request.deviceId,
      request.eventType,
      request.businessDate,
      request.createdAt,
      receivedAt,
      request.warehouseId,
      request.counterpartyWarehouseId,
      request.staffId,
      request.invoiceNumber,
      request.paymentMethod,
      request.totalAmount,
      request.paidAmount,
      request.changeAmount,
      request.totalBayar,
      request.supplierName,
      request.voidRefId,
      request.reason,
      status,
      request.payloadSha256,
      quarantineReason,
    ],
  );

  for (final line in request.lines) {
    db.execute(
      'INSERT INTO staging_event_lines (event_id, line_no, product_id, '
      'temp_product_id, unit_id, temp_unit_id, unit_name, conversion_factor, '
      'qty, unit_price, line_total, note) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        request.eventId,
        line.lineNo,
        line.productId,
        line.tempProductId,
        line.unitId,
        line.tempUnitId,
        line.unitName,
        line.conversionFactor,
        line.qty,
        line.unitPrice,
        line.lineTotal,
        line.note,
      ],
    );
  }

  final product = request.product;
  if (product != null) {
    if (request.eventType != 'purchase' || role != 'warehouse') {
      throw const SyncValidationException(
        'Usulan barang baru hanya lewat pembelian perangkat Gudang.',
      );
    }
    _stageProduct(
      db,
      product,
      deviceId: request.deviceId,
      eventId: request.eventId,
      createdAt: request.createdAt,
      receivedAt: receivedAt,
    );
  }

  if (quarantineReason != null) {
    insertAuditLog(
      db,
      ids: UuidV7Generator(clock: clock ?? Clock()),
      eventType: 'staging_event_quarantined',
      entityType: 'staging_event',
      entityId: request.eventId,
      actorId: null,
      approvedBy: null,
      details: canonicalJson({
        'reason': quarantineReason,
        'event_type': request.eventType,
        'device_id': request.deviceId,
        'received_at': receivedAt,
      }),
      createdAt: receivedAt,
    );
  }

  return StageEventResult(
    status: status,
    duplicated: false,
    quarantineReason: quarantineReason,
  );
}

bool _roleAllows(String role, String eventType) {
  switch (eventType) {
    case 'sale':
    case 'void_sale':
      return role == 'cashier';
    case 'purchase':
    case 'adjustment':
    case 'transfer':
      return role == 'warehouse';
    default:
      return false;
  }
}

void _validateEventShape(StageEventRequest request, String role) {
  switch (request.eventType) {
    case 'sale':
      if (request.invoiceNumber == null ||
          !_invoicePattern.hasMatch(request.invoiceNumber!) ||
          request.staffId == null ||
          request.paymentMethod == null ||
          request.totalAmount == null ||
          request.paidAmount == null ||
          request.changeAmount == null) {
        throw const SyncValidationException('Bentuk event sale tidak lengkap.');
      }
      if (request.paidAmount !=
          request.totalAmount! + request.changeAmount!) {
        throw const SyncValidationException(
          'sale wajib paid = total + change.',
        );
      }
      var total = 0;
      for (final line in request.lines) {
        if (line.productId == null || line.unitId == null) {
          throw const SyncValidationException(
            'sale wajib memakai ID resmi (barang baru belum boleh dijual).',
          );
        }
        total += line.lineTotal;
      }
      if (total != request.totalAmount) {
        throw const SyncValidationException(
          'total_amount sale wajib sama dengan jumlah baris.',
        );
      }
    case 'purchase':
      if (request.totalBayar == null || request.totalBayar! < 0) {
        throw const SyncValidationException(
          'purchase wajib total_bayar >= 0.',
        );
      }
      if (request.staffId == null || request.staffId!.trim().isEmpty) {
        throw const SyncValidationException(
          'purchase wajib mencantumkan staff_id.',
        );
      }
      for (final line in request.lines) {
        final hasProduct =
            line.productId != null || line.tempProductId != null;
        final hasUnit = line.unitId != null || line.tempUnitId != null;
        if (!hasProduct || !hasUnit) {
          throw const SyncValidationException(
            'Baris pembelian wajib punya produk dan satuan.',
          );
        }
        if (line.tempProductId != null &&
            request.product?.tempProductId != line.tempProductId) {
          throw const SyncValidationException(
            'temp_product_id baris tidak cocok dengan usulan barang.',
          );
        }
      }
    case 'void_sale':
      if (request.voidRefId == null || !isUuidV7(request.voidRefId!)) {
        throw const SyncValidationException('void_ref_id wajib UUIDv7.');
      }
      if (request.reason == null || request.reason!.trim().isEmpty) {
        throw const SyncValidationException('void_sale wajib punya alasan.');
      }
  }
  if (request.eventType != 'purchase' && request.product != null) {
    throw const SyncValidationException(
      'Usulan barang baru hanya boleh menempel pada purchase.',
    );
  }
  if (request.eventType == 'purchase' && role != 'warehouse') {
    throw const SyncValidationException('Pembelian hanya dari Gudang.');
  }
}

void _stageProduct(
  Database db,
  StageProductInput product, {
  required String deviceId,
  required String eventId,
  required String createdAt,
  required String receivedAt,
}) {
  if (!isUuidV7(product.tempProductId)) {
    throw const SyncValidationException(
      'temp_product_id harus UUIDv7.',
    );
  }
  if (product.units.isEmpty) {
    throw const SyncValidationException('Usulan barang wajib punya satuan.');
  }
  var baseCount = 0;
  for (final unit in product.units) {
    if (!isUuidV7(unit.tempUnitId)) {
      throw const SyncValidationException('temp_unit_id harus UUIDv7.');
    }
    if (unit.conversionFactor <= 0) {
      throw const SyncValidationException('conversion_factor wajib > 0.');
    }
    if (unit.isBaseUnit) {
      baseCount += 1;
      if (unit.conversionFactor != 1) {
        throw const SyncValidationException(
          'Satuan dasar wajib conversion_factor = 1.',
        );
      }
    }
    if (unit.sellPrice < 0) {
      throw const SyncValidationException('sell_price tidak boleh negatif.');
    }
  }
  if (baseCount != 1) {
    throw const SyncValidationException(
      'Usulan barang wajib tepat satu satuan dasar.',
    );
  }

  db.execute(
    'INSERT INTO staging_products (id, device_id, name, category, status, '
    'official_product_id, event_id, closing_id, reject_reason, created_at, '
    'received_at) VALUES (?, ?, ?, ?, ?, NULL, ?, NULL, NULL, ?, ?)',
    [
      product.tempProductId,
      deviceId,
      product.name,
      product.category,
      'pending',
      eventId,
      createdAt,
      receivedAt,
    ],
  );
  for (final unit in product.units) {
    db.execute(
      'INSERT INTO staging_product_units (id, temp_product_id, name, barcode, '
      'conversion_factor, is_base_unit, sell_price, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [
        unit.tempUnitId,
        product.tempProductId,
        unit.name,
        unit.barcode,
        unit.conversionFactor,
        unit.isBaseUnit ? 1 : 0,        unit.sellPrice,
        createdAt,
      ],
    );
  }
}
