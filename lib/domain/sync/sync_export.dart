/// Pembuat paket `PSREV01` dari berkas temp `C&W` (ADR `0006` §3-§4).
///
/// Peristiwa diambil dari `pending_events` + `pending_event_lines` apa adanya
/// (append-only), lalu dibungkus amplop bertanda tangan kunci perangkat.
/// Paket yang sudah diterima DB Utama tercatat di `sent_events`; pembuat paket
/// **tidak** menghapus antrean — pemangkasan terjadi saat sinkron balik
/// katalog diterapkan (`catalog_sync.dart`).
library;

import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import '../../core/crypto/device_signing.dart';
import '../../core/crypto/sync_envelope.dart';
import '../../core/db/temp/temp_database.dart';
import '../../core/db/temp/temp_schema.dart';
import '../../core/utils/clock.dart';
import 'sync_errors.dart';
import 'sync_import.dart';

/// Satu paket perangkat siap dibawa ke `O&A`.
final class DevicePacket {
  const DevicePacket({
    required this.bytes,
    required this.deviceId,
    required this.deviceCode,
    required this.allowedRole,
    required this.businessDate,
    required this.eventCount,
  });

  /// Amplop `PSREV01` (magic + header + ciphertext + signature).
  final Uint8List bytes;
  final String deviceId;
  final String deviceCode;
  final String allowedRole;
  final String businessDate;
  final int eventCount;
}

/// Membuat amplop paket dari seluruh antrean satu hari kerja [businessDate].
///
/// `pairing_secret` dan kunci tanda tangan berasal dari sesi `C&W` (Fase F
/// menyimpan kunci privat di Keystore). Melempar [SyncValidationException] bila
/// berkas belum punya identitas perangkat atau antrean kosong.
Future<DevicePacket> sealPendingDevicePacket(
  Database db, {
  required DeviceSigningKey deviceKey,
  required List<int> pairingSecret,
  required String appVersion,
  required String businessDate,
  String? createdAt,
  Clock? clock,
  SyncEnvelopeCodec codec = const SyncEnvelopeCodec(),
}) async {
  final role = readTemporarySetting(db, 'allowed_role');
  if (role == null || !kTemporaryRoles.contains(role)) {
    throw const SyncValidationException(
      'Berkas temp belum punya peran perangkat yang sah.',
    );
  }
  final deviceCode = readTemporarySetting(db, 'device_code');
  if (deviceCode == null || deviceCode.trim().length != 4) {
    throw const SyncValidationException(
      'Berkas temp belum punya kode perangkat 4 karakter.',
    );
  }

  final headers = db.select(
    'SELECT event_id, device_id, event_type, business_date, created_at, '
    'warehouse_id, counterparty_warehouse_id, staff_id, invoice_number, '
    'payment_method, total_amount, paid_amount, change_amount, total_bayar, '
    'supplier_name, void_ref_id, reason, payload_sha256 FROM pending_events '
    'WHERE business_date = ? ORDER BY created_at, event_id',
    [businessDate],
  );
  if (headers.isEmpty) {
    throw const SyncValidationException(
      'Antrean perangkat kosong untuk hari kerja itu.',
    );
  }
  final deviceId = headers.first['device_id'] as String;
  final warehouseId = headers.first['warehouse_id'] as String;

  final events = <Map<String, Object?>>[];
  for (final header in headers) {
    final eventId = header['event_id'] as String;
    final lines = db.select(
      'SELECT line_no, product_id, temp_product_id, unit_id, temp_unit_id, '
      'unit_name, conversion_factor, qty, unit_price, line_total, note '
      'FROM pending_event_lines WHERE event_id = ? ORDER BY line_no',
      [eventId],
    );
    final event = <String, Object?>{
      'event_id': eventId,
      'device_id': header['device_id'],
      'event_type': header['event_type'],
      'business_date': header['business_date'],
      'created_at': header['created_at'],
      'warehouse_id': header['warehouse_id'],
      'payload_sha256': header['payload_sha256'],
    };
    for (final key in const <String>[
      'counterparty_warehouse_id',
      'staff_id',
      'invoice_number',
      'payment_method',
      'total_amount',
      'paid_amount',
      'change_amount',
      'total_bayar',
      'supplier_name',
      'void_ref_id',
      'reason',
    ]) {
      final value = header[key];
      if (value != null) {
        event[key] = value;
      }
    }
    event['lines'] = [
      for (final line in lines)
        <String, Object?>{
          'line_no': line['line_no'],
          'product_id': line['product_id'],
          'temp_product_id': line['temp_product_id'],
          'unit_id': line['unit_id'],
          'temp_unit_id': line['temp_unit_id'],
          'unit_name': line['unit_name'],
          'conversion_factor': line['conversion_factor'],
          'qty': line['qty'],
          'unit_price': line['unit_price'],
          'line_total': line['line_total'],
          'note': line['note'],
        },
    ];
    final product = _localProductProposal(db, lines);
    if (product != null) {
      event['product'] = product;
    }
    events.add(event);
  }

  final payload = encodeSyncPayload(events);
  final sealed = await codec.seal(
    pairingSecret: pairingSecret,
    header: <String, Object?>{
      'format': kSyncEnvelopeHeaderFormat,
      'format_version': kSyncEnvelopeFormatVersion,
      'device_id': deviceId,
      'device_code': deviceCode,
      'allowed_role': role,
      'warehouse_id': warehouseId,
      'business_date': businessDate,
      'created_at': createdAt ?? formatUtcIso8601((clock ?? Clock()).nowUtc()),
      'event_count': events.length,
      'schema_version': kTemporarySchemaVersion,
      'app_version': appVersion,
      'cipher_version': 'sqlcipher-4',
      'payload_sha256': await syncPayloadSha256(payload),
    },
    payload: payload,
    deviceKey: deviceKey,
  );
  return DevicePacket(
    bytes: sealed,
    deviceId: deviceId,
    deviceCode: deviceCode,
    allowedRole: role,
    businessDate: businessDate,
    eventCount: events.length,
  );
}

/// Usulan barang baru (`local_temp`) yang dirujuk baris [lines], bila ada.
Map<String, Object?>? _localProductProposal(Database db, List<Row> lines) {
  final tempIds = <String>{
    for (final line in lines)
      if (line['temp_product_id'] != null) line['temp_product_id'] as String,
  };
  if (tempIds.isEmpty) {
    return null;
  }
  if (tempIds.length != 1) {
    throw const SyncValidationException(
      'Satu peristiwa hanya boleh mengusulkan satu barang baru.',
    );
  }
  final tempId = tempIds.first;
  final product = db.select(
    'SELECT name, category, status FROM catalog_products WHERE id = ?',
    [tempId],
  );
  if (product.isEmpty) {
    throw SyncValidationException(
      'Usulan barang $tempId tidak ada di katalog lokal.',
    );
  }
  if ((product.first['status'] as String) != 'local_temp') {
    throw SyncValidationException(
      'Barang $tempId sudah resmi; usulan baru tidak dapat dikirim.',
    );
  }
  final units = db.select(
    'SELECT id, name, barcode, conversion_factor, is_base_unit, sell_price '
    'FROM catalog_items WHERE product_id = ? ORDER BY id',
    [tempId],
  );
  if (units.isEmpty) {
    throw SyncValidationException(
      'Usulan barang $tempId tidak punya satuan.',
    );
  }
  return <String, Object?>{
    'temp_product_id': tempId,
    'name': product.first['name'],
    'category': product.first['category'],
    'units': [
      for (final unit in units)
        <String, Object?>{
          'temp_unit_id': unit['id'],
          'name': unit['name'],
          'barcode': unit['barcode'],
          'conversion_factor': unit['conversion_factor'],
          'is_base_unit': (unit['is_base_unit'] as int) == 1,
          'sell_price': unit['sell_price'],
        },
    ],
  };
}
