/// Batch Closing atomik: keputusan admin, replay total order, audit ulang
/// sebelum `COMMIT` (ADR `0006` §4-§6, `rules.md` §20.5-§20.6).
library;

import 'package:sqlite3/sqlite3.dart';

import '../../core/db/database.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import '../services/domain_errors.dart';
import '../services/service_support.dart';
import 'reaudit.dart';
import 'replay_engine.dart';
import 'replay_order.dart';
import 'staged_event.dart';
import 'sync_errors.dart';

/// Keputusan admin untuk satu usulan barang baru.
enum StagingProductAction { confirm, merge, reject }

/// Keputusan admin atas usulan barang (`staging_products`).
final class StagingProductDecision {
  /// Konfirmasi menjadi barang resmi; ID sementara dipakai ulang.
  const StagingProductDecision.confirm({this.name, this.category})
    : action = StagingProductAction.confirm,
      officialProductId = null,
      unitAliases = const {},
      rejectReason = null;

  /// Gabungkan ke barang resmi; setiap satuan wajib dipetakan.
  const StagingProductDecision.merge({
    required this.officialProductId,
    this.unitAliases = const {},
  }) : action = StagingProductAction.merge,
       name = null,
       category = null,
       rejectReason = null;

  /// Tolak/karantina usulan; alasan wajib.
  const StagingProductDecision.reject({required this.rejectReason})
    : action = StagingProductAction.reject,
      name = null,
      category = null,
      officialProductId = null,
      unitAliases = const {};

  final StagingProductAction action;
  final String? name;
  final String? category;
  final String? officialProductId;
  final Map<String, String> unitAliases;
  final String? rejectReason;
}

/// Permintaan satu putaran Tutup Buku.
final class BatchClosingRequest {
  const BatchClosingRequest({
    required this.closingId,
    required this.businessDate,
    required this.approvedBy,
    this.productDecisions = const {},
    this.rejectedEvents = const {},
    this.releasedQuarantines = const [],
  });

  /// Idempotency key UUIDv7 buatan pemanggil.
  final String closingId;
  final String businessDate;
  final String approvedBy;
  final Map<String, StagingProductDecision> productDecisions;

  /// `event_id` -> alasan penolakan admin (baris tidak pernah dihapus).
  final Map<String, String> rejectedEvents;

  /// `event_id` berstatus `quarantined` yang disetujui admin untuk ikut batch.
  final List<String> releasedQuarantines;
}

/// Hasil satu putaran Tutup Buku.
final class BatchClosingResult {
  const BatchClosingResult({
    required this.closingId,
    required this.appliedEvents,
    required this.rejectedEvents,
    required this.quarantinedEvents,
    required this.deviceCount,
    required this.catalogVersion,
    required this.lastReplaySeq,
  });

  final String closingId;
  final int appliedEvents;
  final int rejectedEvents;
  final int quarantinedEvents;
  final int deviceCount;
  final int catalogVersion;
  final int lastReplaySeq;
}

final RegExp _businessDatePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// Menjalankan Tutup Buku satu hari kerja dalam satu DB transaction.
///
/// Satu kegagalan (validasi, replay, audit ulang) membatalkan seluruh batch:
/// master, buku besar, `audit_log`, `applied_events`, dan status karantina
/// kembali seperti sebelum closing.
BatchClosingResult runBatchClosing(
  Database db,
  BatchClosingRequest request, {
  Clock? clock,
  UuidV7Generator? ids,
}) {
  if (!isUuidV7(request.closingId)) {
    throw const SyncValidationException('closing_id harus UUIDv7.');
  }
  if (!_businessDatePattern.hasMatch(request.businessDate)) {
    throw const SyncValidationException('business_date wajib YYYY-MM-DD.');
  }
  final approvedBy = requireNonEmpty(request.approvedBy, 'approvedBy');
  final effectiveClock = clock ?? Clock();
  final appliedAt = formatUtcIso8601(effectiveClock.nowUtc());
  final idGen = ids ?? UuidV7Generator(clock: effectiveClock);

  return db.inTransaction(() {
    final existing = _readClosing(db, request.closingId);
    if (existing != null) {
      final status = existing['status'] as String;
      if (status == 'applied') {
        return _existingResult(db, existing, request);
      }
      if (status == 'rejected') {
        throw const SyncValidationException('Batch closing ini ditolak.');
      }
      if ((existing['business_date'] as String) != request.businessDate) {
        throw const IdempotencyConflictException();
      }
    }
    _requireApprover(db, approvedBy);

    // Batch `open` untuk tanggal kerja ini (dibuat saat buka toko) wajib
    // dipakai ulang supaya satu hari kerja = satu baris `batch_closings`.
    final openRows = db.select(
      'SELECT id FROM batch_closings WHERE business_date = ? AND status = ? '
      'ORDER BY created_at LIMIT 1',
      [request.businessDate, 'open'],
    );
    if (openRows.isNotEmpty) {
      final openId = openRows.first['id'] as String;
      if (openId != request.closingId) {
        throw SyncValidationException(
          'Tanggal kerja ini masih punya batch terbuka $openId; '
          'pakai closing_id tersebut.',
        );
      }
    } else {
      final duplicate = db.select(
        'SELECT id FROM batch_closings WHERE business_date = ? AND status = ? '
        'LIMIT 1',
        [request.businessDate, 'applied'],
      );
      if (duplicate.isNotEmpty) {
        throw const SyncValidationException(
          'Tanggal kerja ini sudah punya batch applied.',
        );
      }
      db.execute(
        'INSERT INTO batch_closings (id, business_date, status, opened_by, '
        'approved_by, applied_at, event_count, device_count, note, created_at, '
        'updated_at) VALUES (?, ?, ?, ?, ?, NULL, 0, 0, NULL, ?, ?)',
        [
          request.closingId,
          request.businessDate,
          'open',
          approvedBy,
          approvedBy,
          appliedAt,
          appliedAt,
        ],
      );
    }

    _releaseQuarantines(
      db,
      request,
      appliedAt: appliedAt,
      ids: idGen,
    );

    for (final entry in request.productDecisions.entries) {
      _applyProductDecision(
        db,
        tempProductId: entry.key,
        decision: entry.value,
        closingId: request.closingId,
        approvedBy: approvedBy,
        appliedAt: appliedAt,
        ids: idGen,
      );
    }

    final staged = sortStagedEventsForReplay(
      loadStagedEvents(db, businessDate: request.businessDate),
    );
    _requireProductDecisions(
      db,
      staged,
      request.productDecisions,
      request.rejectedEvents,
    );

    var seq = 0;
    var rejected = 0;
    var quarantined = 0;
    final applied = <StagedEvent>[];
    for (final event in staged) {
      final rejectReason = request.rejectedEvents[event.eventId];
      if (rejectReason != null) {
        _rejectEvent(
          db,
          event,
          reason: requireNonEmpty(rejectReason, 'rejectedEvents'),
          closingId: request.closingId,
          approvedBy: approvedBy,
          appliedAt: appliedAt,
          ids: idGen,
        );
        rejected += 1;
        continue;
      }
      if (!isPhaseOneReplayType(event.eventType)) {
        _quarantineEvent(
          db,
          event,
          reason: 'phase_not_enabled',
          closingId: request.closingId,
          approvedBy: approvedBy,
          appliedAt: appliedAt,
          ids: idGen,
        );
        quarantined += 1;
        continue;
      }
      final rejectedProduct = _rejectedProductId(db, event);
      if (rejectedProduct != null) {
        _rejectEvent(
          db,
          event,
          reason: 'product_rejected:$rejectedProduct',
          closingId: request.closingId,
          approvedBy: approvedBy,
          appliedAt: appliedAt,
          ids: idGen,
        );
        rejected += 1;
        continue;
      }
      if (!isVoidReplayable(db, event)) {
        _rejectEvent(
          db,
          event,
          reason: 'void_ref_unavailable',
          closingId: request.closingId,
          approvedBy: approvedBy,
          appliedAt: appliedAt,
          ids: idGen,
        );
        rejected += 1;
        continue;
      }
      final lines = resolveStagedLines(db, event);
      seq += 1;
      replayStagedEvent(
        db,
        event,
        lines: lines,
        closingId: request.closingId,
        approvedBy: approvedBy,
        ids: idGen,
      );
      db.execute(
        'UPDATE staging_events SET status = ?, replay_seq = ?, closing_id = ? '
        'WHERE event_id = ?',
        ['applied', seq, request.closingId, event.eventId],
      );
      db.execute(
        'INSERT INTO applied_events (event_id, device_id, event_type, '
        'closing_id, replay_seq, applied_at) VALUES (?, ?, ?, ?, ?, ?)',
        [
          event.eventId,
          event.deviceId,
          event.eventType,
          request.closingId,
          seq,
          appliedAt,
        ],
      );
      applied.add(event);
    }

    runBatchReaudit(
      db,
      closingId: request.closingId,
      appliedEvents: applied,
    );

    final deviceCount =
        applied.map((event) => event.deviceId).toSet().length;
    db.execute(
      'UPDATE batch_closings SET status = ?, approved_by = ?, applied_at = ?, '
      'event_count = ?, device_count = ?, updated_at = ? WHERE id = ?',
      [
        'applied',
        approvedBy,
        appliedAt,
        applied.length,
        deviceCount,
        appliedAt,
        request.closingId,
      ],
    );

    final catalogVersion = _bumpCatalogVersion(
      db,
      appliedEvents: applied.length,
      updatedAt: appliedAt,
      ids: idGen,
    );

    insertAuditLog(
      db,
      ids: idGen,
      eventType: 'batch_closing',
      entityType: 'batch_closing',
      entityId: request.closingId,
      actorId: approvedBy,
      approvedBy: approvedBy,
      details: canonicalJson({
        'business_date': request.businessDate,
        'applied_events': applied.length,
        'rejected_events': rejected,
        'quarantined_events': quarantined,
        'device_count': deviceCount,
        'catalog_version': catalogVersion,
        'last_replay_seq': seq,
      }),
      createdAt: appliedAt,
    );

    return BatchClosingResult(
      closingId: request.closingId,
      appliedEvents: applied.length,
      rejectedEvents: rejected,
      quarantinedEvents: quarantined,
      deviceCount: deviceCount,
      catalogVersion: catalogVersion,
      lastReplaySeq: seq,
    );
  });
}

Row? _readClosing(Database db, String closingId) {
  final rows = db.select(
    'SELECT id, business_date, status FROM batch_closings WHERE id = ?',
    [closingId],
  );
  return rows.isEmpty ? null : rows.first;
}

BatchClosingResult _existingResult(
  Database db,
  Row closing,
  BatchClosingRequest request,
) {
  final status = closing['status'] as String;
  if (status != 'applied') {
    throw const SyncValidationException(
      'Closing ini belum pernah diterapkan.',
    );
  }
  if ((closing['business_date'] as String) != request.businessDate) {
    throw const IdempotencyConflictException();
  }
  final counts = db.select(
    'SELECT status, COUNT(*) AS c FROM staging_events WHERE closing_id = ? '
    'GROUP BY status',
    [request.closingId],
  );
  var applied = 0;
  var rejected = 0;
  var quarantined = 0;
  for (final row in counts) {
    switch (row['status'] as String) {
      case 'applied':
        applied = row['c'] as int;
      case 'rejected':
        rejected = row['c'] as int;
      case 'quarantined':
        quarantined = row['c'] as int;
    }
  }
  final devices = db.select(
    'SELECT COUNT(DISTINCT device_id) AS c FROM applied_events '
    'WHERE closing_id = ?',
    [request.closingId],
  );
  final seqRows = db.select(
    'SELECT COALESCE(MAX(replay_seq), 0) AS seq FROM applied_events '
    'WHERE closing_id = ?',
    [request.closingId],
  );
  return BatchClosingResult(
    closingId: request.closingId,
    appliedEvents: applied,
    rejectedEvents: rejected,
    quarantinedEvents: quarantined,
    deviceCount: devices.first['c'] as int,
    catalogVersion: _readCatalogVersion(db),
    lastReplaySeq: seqRows.first['seq'] as int,
  );
}

void _requireApprover(Database db, String approvedBy) {
  final rows = db.select(
    'SELECT role, is_active FROM staff_users '
    'WHERE id = ? AND deleted_at IS NULL',
    [approvedBy],
  );
  if (rows.isEmpty) {
    throw const DomainNotFoundException('Penyetuju tidak ditemukan.');
  }
  final role = rows.first['role'] as String;
  if ((role != 'owner' && role != 'admin') ||
      (rows.first['is_active'] as int) != 1) {
    throw const DomainAuthorizationException(
      'Tutup Buku wajib disetujui owner/admin aktif.',
    );
  }
}

void _releaseQuarantines(
  Database db,
  BatchClosingRequest request, {
  required String appliedAt,
  required UuidV7Generator ids,
}) {
  for (final eventId in request.releasedQuarantines) {
    final rows = db.select(
      'SELECT status, reject_reason FROM staging_events WHERE event_id = ? '
      'AND business_date = ?',
      [eventId, request.businessDate],
    );
    if (rows.isEmpty) {
      throw SyncValidationException('Event karantina $eventId tidak ditemukan.');
    }
    if ((rows.first['status'] as String) != 'quarantined') {
      throw SyncValidationException('Event $eventId bukan karantina.');
    }
    db.execute(
      'UPDATE staging_events SET status = ?, reject_reason = NULL '
      'WHERE event_id = ?',
      ['staged', eventId],
    );
    insertAuditLog(
      db,
      ids: ids,
      eventType: 'staging_quarantine_released',
      entityType: 'staging_event',
      entityId: eventId,
      actorId: request.approvedBy,
      approvedBy: request.approvedBy,
      details: canonicalJson({
        'reason_before': rows.first['reject_reason'],
        'released_at': appliedAt,
      }),
      createdAt: appliedAt,
    );
  }
}

void _applyProductDecision(
  Database db, {
  required String tempProductId,
  required StagingProductDecision decision,
  required String closingId,
  required String approvedBy,
  required String appliedAt,
  required UuidV7Generator ids,
}) {
  final rows = db.select(
    'SELECT device_id, name, category, status FROM staging_products '
    'WHERE id = ?',
    [tempProductId],
  );
  if (rows.isEmpty) {
    throw SyncValidationException('Usulan barang $tempProductId tidak ada.');
  }
  final row = rows.first;
  if ((row['status'] as String) != 'pending') {
    throw SyncValidationException(
      'Usulan barang $tempProductId sudah diputuskan.',
    );
  }
  switch (decision.action) {
    case StagingProductAction.confirm:
      _confirmProduct(
        db,
        tempProductId: tempProductId,
        stagedName: row['name'] as String,
        stagedCategory: row['category'] as String?,
        decision: decision,
        closingId: closingId,
        approvedBy: approvedBy,
        appliedAt: appliedAt,
        ids: ids,
      );
    case StagingProductAction.merge:
      _mergeProduct(
        db,
        tempProductId: tempProductId,
        deviceId: row['device_id'] as String,
        decision: decision,
        closingId: closingId,
        approvedBy: approvedBy,
        appliedAt: appliedAt,
        ids: ids,
      );
    case StagingProductAction.reject:
      final reason = requireNonEmpty(decision.rejectReason, 'rejectReason');
      db.execute(
        'UPDATE staging_products SET status = ?, reject_reason = ?, '
        'closing_id = ? WHERE id = ?',
        ['rejected', reason, closingId, tempProductId],
      );
      insertAuditLog(
        db,
        ids: ids,
        eventType: 'staging_product_rejected',
        entityType: 'staging_product',
        entityId: tempProductId,
        actorId: approvedBy,
        approvedBy: approvedBy,
        details: canonicalJson({
          'reason': reason,
          'closing_id': closingId,
        }),
        createdAt: appliedAt,
      );
  }
}

void _confirmProduct(
  Database db, {
  required String tempProductId,
  required String stagedName,
  required String? stagedCategory,
  required StagingProductDecision decision,
  required String closingId,
  required String approvedBy,
  required String appliedAt,
  required UuidV7Generator ids,
}) {
  final name = (decision.name ?? stagedName).trim();
  final category = decision.category ?? stagedCategory;
  if (name.isEmpty) {
    throw const SyncValidationException('Nama barang baru wajib diisi.');
  }
  if (db.select(
    'SELECT 1 FROM products WHERE id = ?',
    [tempProductId],
  ).isNotEmpty) {
    throw SyncValidationException('Produk $tempProductId sudah ada.');
  }
  final units = db.select(
    'SELECT id, name, barcode, conversion_factor, is_base_unit, sell_price '
    'FROM staging_product_units WHERE temp_product_id = ? ORDER BY id',
    [tempProductId],
  );
  if (units.isEmpty) {
    throw SyncValidationException('Usulan $tempProductId tanpa satuan.');
  }
  var baseCount = 0;
  for (final unit in units) {
    if ((unit['is_base_unit'] as int) == 1) baseCount += 1;
  }
  if (baseCount != 1) {
    throw SyncValidationException(
      'Usulan $tempProductId wajib tepat satu satuan dasar.',
    );
  }

  db.execute(
    'INSERT INTO products (id, sku, name, category, is_active, cost_known, '
    'stock_qty, stock_value, last_cost, created_at, updated_at) '
    'VALUES (?, NULL, ?, ?, 1, 0, 0, 0, 0, ?, ?)',
    [tempProductId, name, category, appliedAt, appliedAt],
  );
  for (final unit in units) {
    db.execute(
      'INSERT INTO product_units (id, product_id, name, barcode, '
      'conversion_factor, is_base_unit, sell_price, created_at, updated_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        unit['id'],
        tempProductId,
        unit['name'],
        unit['barcode'],
        unit['conversion_factor'],
        unit['is_base_unit'],
        unit['sell_price'],
        appliedAt,
        appliedAt,
      ],
    );
  }
  db.execute(
    'UPDATE staging_products SET status = ?, official_product_id = ?, '
    'closing_id = ? WHERE id = ?',
    ['approved', tempProductId, closingId, tempProductId],
  );
  insertAuditLog(
    db,
    ids: ids,
    eventType: 'staging_product_confirmed',
    entityType: 'staging_product',
    entityId: tempProductId,
    actorId: approvedBy,
    approvedBy: approvedBy,
    details: canonicalJson({
      'name': name,
      'category': category,
      'units': units.length,
      'closing_id': closingId,
    }),
    createdAt: appliedAt,
  );
}

void _mergeProduct(
  Database db, {
  required String tempProductId,
  required String deviceId,
  required StagingProductDecision decision,
  required String closingId,
  required String approvedBy,
  required String appliedAt,
  required UuidV7Generator ids,
}) {
  final officialId = requireNonEmpty(
    decision.officialProductId,
    'officialProductId',
  );
  final product = db.select(
    'SELECT is_active FROM products WHERE id = ?',
    [officialId],
  );
  if (product.isEmpty) {
    throw SyncValidationException('Produk resmi $officialId tidak ada.');
  }
  if ((product.first['is_active'] as int) != 1) {
    throw SyncValidationException('Produk resmi $officialId tidak aktif.');
  }
  final eventRow = db.select(
    'SELECT event_id FROM staging_products WHERE id = ?',
    [tempProductId],
  );
  final eventId = eventRow.first['event_id'] as String?;
  _insertAlias(
    db,
    tempId: tempProductId,
    entityType: 'product',
    officialId: officialId,
    deviceId: deviceId,
    eventId: eventId,
    approvedBy: approvedBy,
    createdAt: appliedAt,
  );
  final units = db.select(
    'SELECT id FROM staging_product_units WHERE temp_product_id = ? ORDER BY id',
    [tempProductId],
  );
  for (final unit in units) {
    final tempUnitId = unit['id'] as String;
    final officialUnitId = decision.unitAliases[tempUnitId];
    if (officialUnitId == null) {
      throw SyncValidationException(
        'Satuan $tempUnitId belum dipetakan ke satuan resmi.',
      );
    }
    final unitRow = db.select(
      'SELECT product_id FROM product_units WHERE id = ?',
      [officialUnitId],
    );
    if (unitRow.isEmpty ||
        (unitRow.first['product_id'] as String) != officialId) {
      throw SyncValidationException(
        'Satuan $officialUnitId bukan milik produk $officialId.',
      );
    }
    _insertAlias(
      db,
      tempId: tempUnitId,
      entityType: 'unit',
      officialId: officialUnitId,
      deviceId: deviceId,
      eventId: eventId,
      approvedBy: approvedBy,
      createdAt: appliedAt,
    );
  }
  db.execute(
    'UPDATE staging_products SET status = ?, official_product_id = ?, '
    'closing_id = ? WHERE id = ?',
    ['merged', officialId, closingId, tempProductId],
  );
  insertAuditLog(
    db,
    ids: ids,
    eventType: 'staging_product_merged',
    entityType: 'staging_product',
    entityId: tempProductId,
    actorId: approvedBy,
    approvedBy: approvedBy,
    details: canonicalJson({
      'official_product_id': officialId,
      'units': units.length,
      'closing_id': closingId,
    }),
    createdAt: appliedAt,
  );
}

void _insertAlias(
  Database db, {
  required String tempId,
  required String entityType,
  required String officialId,
  required String deviceId,
  required String? eventId,
  required String approvedBy,
  required String createdAt,
}) {
  db.execute(
    'INSERT INTO temp_entity_aliases (temp_id, entity_type, official_id, '
    'device_id, event_id, created_at, approved_by) '
    'VALUES (?, ?, ?, ?, ?, ?, ?)',
    [tempId, entityType, officialId, deviceId, eventId, createdAt, approvedBy],
  );
}

void _requireProductDecisions(
  Database db,
  List<StagedEvent> staged,
  Map<String, StagingProductDecision> decisions,
  Map<String, String> rejectedEvents,
) {
  final referenced = <String>{};
  for (final event in staged) {
    if (rejectedEvents.containsKey(event.eventId)) continue;
    for (final line in event.lines) {
      final tempId = line.tempProductId;
      if (tempId != null) referenced.add(tempId);
    }
  }
  for (final tempId in referenced) {
    if (decisions.containsKey(tempId)) continue;
    final rows = db.select(
      'SELECT status FROM staging_products WHERE id = ?',
      [tempId],
    );
    if (rows.isEmpty) {
      throw SyncValidationException('Usulan barang $tempId tidak ada.');
    }
    final status = rows.first['status'] as String;
    if (status == 'pending') {
      throw SyncValidationException(
        'Usulan barang $tempId belum diputuskan admin.',
      );
    }
  }
}

/// ID usulan yang sudah ditolak admin pada event [event], bila ada.
String? _rejectedProductId(Database db, StagedEvent event) {
  for (final line in event.lines) {
    final tempId = line.tempProductId;
    if (tempId == null) continue;
    final rows = db.select(
      'SELECT status FROM staging_products WHERE id = ?',
      [tempId],
    );
    if (rows.isNotEmpty && (rows.first['status'] as String) == 'rejected') {
      return tempId;
    }
  }
  return null;
}

void _rejectEvent(
  Database db,
  StagedEvent event, {
  required String reason,
  required String closingId,
  required String approvedBy,
  required String appliedAt,
  required UuidV7Generator ids,
}) {
  db.execute(
    'UPDATE staging_events SET status = ?, reject_reason = ?, closing_id = ? '
    'WHERE event_id = ?',
    ['rejected', reason, closingId, event.eventId],
  );
  insertAuditLog(
    db,
    ids: ids,
    eventType: 'staging_event_rejected',
    entityType: 'staging_event',
    entityId: event.eventId,
    actorId: approvedBy,
    approvedBy: approvedBy,
    details: canonicalJson({
      'reason': reason,
      'event_type': event.eventType,
      'closing_id': closingId,
    }),
    createdAt: appliedAt,
  );
}

void _quarantineEvent(
  Database db,
  StagedEvent event, {
  required String reason,
  required String closingId,
  required String approvedBy,
  required String appliedAt,
  required UuidV7Generator ids,
}) {
  db.execute(
    'UPDATE staging_events SET status = ?, reject_reason = ?, closing_id = ? '
    'WHERE event_id = ?',
    ['quarantined', reason, closingId, event.eventId],
  );
  insertAuditLog(
    db,
    ids: ids,
    eventType: 'staging_event_quarantined',
    entityType: 'staging_event',
    entityId: event.eventId,
    actorId: approvedBy,
    approvedBy: approvedBy,
    details: canonicalJson({
      'reason': reason,
      'event_type': event.eventType,
      'closing_id': closingId,
    }),
    createdAt: appliedAt,
  );
}

int _readCatalogVersion(Database db) {
  final raw = readSetting(db, 'catalog_version');
  if (raw == null) return 1;
  final parsed = int.tryParse(raw);
  if (parsed == null || parsed < 1) {
    throw const SyncValidationException('settings.catalog_version tidak valid.');
  }
  return parsed;
}

int _bumpCatalogVersion(
  Database db, {
  required int appliedEvents,
  required String updatedAt,
  required UuidV7Generator ids,
}) {
  final current = _readCatalogVersion(db);
  final next = appliedEvents > 0 ? current + 1 : current;
  if (next != current) {
    upsertSetting(
      db,
      ids: ids,
      key: 'catalog_version',
      value: '$next',
      updatedAt: updatedAt,
    );
  }
  return next;
}
