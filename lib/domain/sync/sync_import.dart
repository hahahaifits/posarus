/// Impor paket `PSREV01` dari perangkat `C&W` ke lapisan karantina (ADR `0006`
/// §3-§4, AT-07).
///
/// Urutan pemeriksaan: header -> perangkat terpasang (`paired_devices`) ->
/// tanda tangan Ed25519 kunci publik perangkat -> tag AES-256-GCM dengan
/// `pairing_secret` perangkat -> dedup `event_id` per baris -> karantina.
/// Paket yang gagal pada salah satu langkah itu **tidak** menulis baris
/// `staging_*` sama sekali.
///
/// Payload amplop berbentuk JSON kanonik:
/// ```json
/// {"events": [{"event_id": "...", "event_type": "sale", ...}]}
/// ```
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import '../../core/crypto/hex_codec.dart';
import '../../core/crypto/sync_envelope.dart';
import '../../core/db/database.dart';
import '../../core/utils/clock.dart';
import '../services/service_support.dart';
import 'staging_store.dart';
import 'sync_errors.dart';

/// Hasil impor satu paket perangkat.
final class SyncImportResult {
  const SyncImportResult({
    required this.deviceId,
    required this.deviceCode,
    required this.allowedRole,
    required this.eventCount,
    required this.staged,
    required this.quarantined,
    required this.duplicated,
    required this.payloadSha256,
  });

  final String deviceId;
  final String deviceCode;

  /// `cashier` atau `warehouse` dari `paired_devices.allowed_role`.
  final String allowedRole;

  /// Jumlah peristiwa di payload (bukan jumlah baris baru).
  final int eventCount;

  /// Baris baru berstatus `staged`.
  final int staged;

  /// Baris baru berstatus `quarantined` (peran, revoked, clock skew).
  final int quarantined;

  /// `event_id` yang sudah pernah masuk (impor ganda diabaikan).
  final int duplicated;

  final String payloadSha256;

  /// Jumlah peristiwa yang benar-benar menambah baris karantina.
  int get inserted => staged + quarantined;
}

/// Perangkat pemilik paket setelah header + tanda tangan + tag diverifikasi.
final class SyncEnvelopeDevice {
  const SyncEnvelopeDevice({
    required this.id,
    required this.deviceCode,
    required this.allowedRole,
    required this.warehouseId,
    required this.contents,
  });

  final String id;
  final String deviceCode;
  final String allowedRole;
  final String warehouseId;

  /// Amplop yang sudah didekripsi (payload milik perangkat ini).
  final SyncEnvelopeContents contents;
}

/// Membuka amplop dan memastikan perangkatnya terpasang di DB Utama.
///
/// Tidak membuka transaksi: pemanggil yang ingin satu commit untuk seluruh
/// paket wajib memakai [importSyncEnvelope] (atau transaksi sendiri).
Future<SyncEnvelopeDevice> openDeviceSyncEnvelope(
  Database db,
  Uint8List envelopeBytes,
) async {
  final header = readSyncEnvelopeHeader(envelopeBytes);
  validateSyncEnvelopeHeader(header);

  final deviceCode = header['device_code'] as String;
  final rows = db.select(
    'SELECT id, allowed_role, warehouse_id, sign_public_key, pairing_secret, '
    'revoked_at FROM paired_devices '
    'WHERE device_code = ? AND deleted_at IS NULL',
    [deviceCode],
  );
  if (rows.isEmpty) {
    throw const SyncValidationException('Perangkat tidak dikenal.');
  }
  final device = rows.first;
  if (device['id'] as String != header['device_id']) {
    throw const SyncValidationException(
      'device_id tidak cocok dengan device_code terdaftar.',
    );
  }
  final publicKey = device['sign_public_key'] as String?;
  if (publicKey == null) {
    throw const SyncValidationException(
      'Perangkat belum selesai pairing; kunci publik belum terpasang.',
    );
  }
  final allowedRole = device['allowed_role'] as String;
  if (allowedRole != header['allowed_role']) {
    throw const SyncValidationException(
      'Peran paket tidak cocok dengan peran perangkat.',
    );
  }

  final contents = await const SyncEnvelopeCodec().open(
    envelopeBytes: envelopeBytes,
    pairingSecret: hexToBytes(device['pairing_secret'] as String),
    signPublicKey: hexToBytes(publicKey),
  );
  return SyncEnvelopeDevice(
    id: device['id'] as String,
    deviceCode: deviceCode,
    allowedRole: allowedRole,
    warehouseId: device['warehouse_id'] as String,
    contents: contents,
  );
}

/// Mengimpor satu paket perangkat; tiap peristiwa diparkir di `staging_*`.
///
/// Impor ganda tidak menggandakan baris (dedup `event_id` di
/// [stageEventInTransaction]). Berkas peristiwa yang sudah `applied` juga
/// diabaikan.
Future<SyncImportResult> importSyncEnvelope(
  Database db,
  Uint8List envelopeBytes, {
  Clock? clock,
}) async {
  final device = await openDeviceSyncEnvelope(db, envelopeBytes);
  return db.inTransaction(
    () => importSyncInTransaction(db, device, clock: clock),
  );
}

/// Inti [importSyncEnvelope] tanpa membuka transaksi baru.
///
/// Wajib dipanggil di dalam transaksi agar satu paket commit/rollback bersama.
SyncImportResult importSyncInTransaction(
  Database db,
  SyncEnvelopeDevice device, {
  Clock? clock,
}) {
  if (db.autocommit) {
    throw StateError(
      'importSyncInTransaction wajib dipanggil di dalam transaksi.',
    );
  }
  final header = device.contents.header;
  final events = decodeSyncPayload(device.contents.payload);
  if (events.length != header['event_count']) {
    throw const SyncValidationException(
      'event_count header tidak sama dengan jumlah peristiwa payload.',
    );
  }
  if (header['warehouse_id'] != device.warehouseId) {
    throw const SyncValidationException(
      'warehouse_id paket tidak cocok dengan gudang perangkat.',
    );
  }

  var staged = 0;
  var quarantined = 0;
  var duplicated = 0;
  for (final raw in events) {
    final request = _toStageRequest(raw, device);
    final result = stageEventInTransaction(db, request, clock: clock);
    if (result.duplicated) {
      duplicated += 1;
    } else if (result.status == 'quarantined') {
      quarantined += 1;
    } else {
      staged += 1;
    }
  }
  return SyncImportResult(
    deviceId: device.id,
    deviceCode: device.deviceCode,
    allowedRole: device.allowedRole,
    eventCount: events.length,
    staged: staged,
    quarantined: quarantined,
    duplicated: duplicated,
    payloadSha256: device.contents.payloadSha256,
  );
}

/// Membaca payload amplop menjadi daftar peristiwa JSON.
List<Map<String, Object?>> decodeSyncPayload(Uint8List payload) {
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(payload));
  } on FormatException {
    throw const SyncValidationException('Payload paket bukan JSON valid.');
  }
  if (decoded is! Map) {
    throw const SyncValidationException('Payload paket harus objek JSON.');
  }
  final events = decoded['events'];
  if (events is! List) {
    throw const SyncValidationException('Payload wajib memuat "events".');
  }
  final result = <Map<String, Object?>>[];
  for (final entry in events) {
    if (entry is! Map) {
      throw const SyncValidationException('Peristiwa payload harus objek.');
    }
    result.add(Map<String, Object?>.from(entry));
  }
  return result;
}

StageEventRequest _toStageRequest(
  Map<String, Object?> raw,
  SyncEnvelopeDevice device,
) {
  final eventId = _requireText(raw, 'event_id');
  final deviceId = _requireText(raw, 'device_id');
  if (deviceId != device.id) {
    throw const SyncValidationException(
      'Peristiwa memakai device_id perangkat lain.',
    );
  }
  final businessDate = _requireText(raw, 'business_date');
  if (businessDate != device.contents.header['business_date']) {
    throw const SyncValidationException(
      'business_date peristiwa beda dengan header paket.',
    );
  }
  final eventType = _requireText(raw, 'event_type');
  if (!kStagingEventTypes.contains(eventType)) {
    throw const SyncValidationException('event_type tidak dikenal.');
  }

  final lines = <StageLineInput>[];
  final rawLines = raw['lines'];
  if (rawLines is List) {
    for (final entry in rawLines) {
      if (entry is! Map) {
        throw const SyncValidationException('Baris peristiwa harus objek.');
      }
      final line = Map<String, Object?>.from(entry);
      lines.add(
        StageLineInput(
          lineNo: _requireInt(line, 'line_no'),
          conversionFactor: _requireInt(line, 'conversion_factor'),
          qty: _requireInt(line, 'qty'),
          unitPrice: _requireInt(line, 'unit_price'),
          productId: _optionalText(line, 'product_id'),
          tempProductId: _optionalText(line, 'temp_product_id'),
          unitId: _optionalText(line, 'unit_id'),
          tempUnitId: _optionalText(line, 'temp_unit_id'),
          unitName: _optionalText(line, 'unit_name'),
          note: _optionalText(line, 'note'),
        ),
      );
    }
  }

  return StageEventRequest(
    eventId: eventId,
    deviceId: deviceId,
    eventType: eventType,
    businessDate: businessDate,
    createdAt: _requireText(raw, 'created_at'),
    warehouseId: _requireText(raw, 'warehouse_id'),
    payloadSha256: _requireText(raw, 'payload_sha256'),
    lines: lines,
    staffId: _optionalText(raw, 'staff_id'),
    invoiceNumber: _optionalText(raw, 'invoice_number'),
    paymentMethod: _optionalText(raw, 'payment_method'),
    totalAmount: _optionalInt(raw, 'total_amount'),
    paidAmount: _optionalInt(raw, 'paid_amount'),
    changeAmount: _optionalInt(raw, 'change_amount'),
    totalBayar: _optionalInt(raw, 'total_bayar'),
    supplierName: _optionalText(raw, 'supplier_name'),
    counterpartyWarehouseId: _optionalText(raw, 'counterparty_warehouse_id'),
    voidRefId: _optionalText(raw, 'void_ref_id'),
    reason: _optionalText(raw, 'reason'),
    product: _toProduct(raw['product']),
  );
}

StageProductInput? _toProduct(Object? raw) {
  if (raw == null) {
    return null;
  }
  if (raw is! Map) {
    throw const SyncValidationException('Usulan barang harus objek.');
  }
  final map = Map<String, Object?>.from(raw);
  final units = <StageProductUnitInput>[];
  final rawUnits = map['units'];
  if (rawUnits is! List || rawUnits.isEmpty) {
    throw const SyncValidationException('Usulan barang wajib punya satuan.');
  }
  for (final entry in rawUnits) {
    if (entry is! Map) {
      throw const SyncValidationException('Satuan usulan harus objek.');
    }
    final unit = Map<String, Object?>.from(entry);
    final isBase = unit['is_base_unit'];
    if (isBase is! bool) {
      throw const SyncValidationException('is_base_unit harus boolean.');
    }
    units.add(
      StageProductUnitInput(
        tempUnitId: _requireText(unit, 'temp_unit_id'),
        name: _requireText(unit, 'name'),
        conversionFactor: _requireInt(unit, 'conversion_factor'),
        isBaseUnit: isBase,
        barcode: _optionalText(unit, 'barcode'),
        sellPrice: _optionalInt(unit, 'sell_price') ?? 0,
      ),
    );
  }
  return StageProductInput(
    tempProductId: _requireText(map, 'temp_product_id'),
    name: _requireText(map, 'name'),
    category: _optionalText(map, 'category'),
    units: units,
  );
}

String _requireText(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value is! String || value.trim().isEmpty) {
    throw SyncValidationException('Peristiwa wajib memuat "$key" berupa teks.');
  }
  return value;
}

String? _optionalText(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value == null) {
    return null;
  }
  if (value is! String) {
    throw SyncValidationException('"$key" harus teks.');
  }
  return value;
}

int _requireInt(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value is! int) {
    throw SyncValidationException('"$key" harus integer.');
  }
  return value;
}

int? _optionalInt(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value == null) {
    return null;
  }
  if (value is! int) {
    throw SyncValidationException('"$key" harus integer.');
  }
  return value;
}

/// JSON kanonik payload paket dari daftar peristiwa (untuk pembuat paket).
Uint8List encodeSyncPayload(List<Map<String, Object?>> events) =>
    Uint8List.fromList(utf8.encode(canonicalJson({'events': events})));
