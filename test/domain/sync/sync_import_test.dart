import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/device_signing.dart';
import 'package:kasir_app/core/crypto/hex_codec.dart';
import 'package:kasir_app/core/crypto/sync_envelope.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/sync/sync_errors.dart';
import 'package:kasir_app/domain/sync/sync_import.dart';
import 'package:sqlite3/sqlite3.dart';

import '../_support.dart';
import 'sync_support.dart';

const String _pairedAt = '2026-12-22T00:00:00.000Z';

void main() {
  group('AT-07 - impor paket PSREV01 ke karantina', () {
    test('paket sah masuk staging tanpa menyentuh buku besar', () async {
      final db = _openSeededDb();
      addTearDown(db.close);
      final key = await _installKey(db, 'dev-ksr', 1);
      addTearDown(key.destroy);

      final packet = await _sealSale(
        key: key,
        secretHex: 'a' * 64,
        deviceId: 'dev-ksr',
        deviceCode: 'KSR1',
        role: 'cashier',
      );
      final result = await importSyncEnvelope(
        db,
        packet,
        clock: Clock.fixed(DateTime.utc(2026, 12, 23, 4, 1)),
      );

      expect(result.deviceId, 'dev-ksr');
      expect(result.allowedRole, 'cashier');
      expect(result.eventCount, 1);
      expect(result.staged, 1);
      expect(result.quarantined, 0);
      expect(result.duplicated, 0);
      expect(_count(db, 'staging_events'), 1);
      expect(_count(db, 'products'), 1);
      expect(_count(db, 'transactions'), 0);
      expect(_count(db, 'applied_events'), 0);
      expect(
        db.select('SELECT status, device_id FROM staging_events').first,
        containsPair('status', 'staged'),
      );
    });

    test('impor ganda tidak menggandakan staging', () async {
      final db = _openSeededDb();
      addTearDown(db.close);
      final key = await _installKey(db, 'dev-ksr', 1);
      addTearDown(key.destroy);
      final packet = await _sealSale(
        key: key,
        secretHex: 'a' * 64,
        deviceId: 'dev-ksr',
        deviceCode: 'KSR1',
        role: 'cashier',
      );
      final clock = Clock.fixed(DateTime.utc(2026, 12, 23, 4, 1));

      final first = await importSyncEnvelope(db, packet, clock: clock);
      final second = await importSyncEnvelope(db, packet, clock: clock);
      expect(first.staged, 1);
      expect(second.staged, 0);
      expect(second.duplicated, 1);
      expect(_count(db, 'staging_events'), 1);
    });

    test('tanda tangan salah dan device_code asing ditolak', () async {
      final db = _openSeededDb();
      addTearDown(db.close);
      final key = await _installKey(db, 'dev-ksr', 1);
      addTearDown(key.destroy);
      final other = await DeviceSigningKey.generate();
      addTearDown(other.destroy);

      final packet = await _sealSale(
        key: key,
        secretHex: 'a' * 64,
        deviceId: 'dev-ksr',
        deviceCode: 'KSR1',
        role: 'cashier',
      );
      final forged = Uint8List.fromList(packet);
      forged[forged.length - 1] ^= 0xFF;

      await expectLater(
        importSyncEnvelope(db, forged),
        throwsA(isA<SyncSignatureException>()),
      );
      await expectLater(
        importSyncEnvelope(
          db,
          await _sealSale(
            key: other,
            secretHex: 'a' * 64,
            deviceId: 'dev-ksr',
            deviceCode: 'KSR1',
            role: 'cashier',
          ),
        ),
        throwsA(isA<SyncSignatureException>()),
      );
      await expectLater(
        importSyncEnvelope(
          db,
          await _sealSale(
            key: key,
            secretHex: 'a' * 64,
            deviceId: 'dev-ksr',
            deviceCode: 'ZZ99',
            role: 'cashier',
          ),
        ),
        throwsA(isA<SyncValidationException>()),
      );
      expect(_count(db, 'staging_events'), 0);
    });

    test('pairing_secret lain gagal pada tag GCM', () async {
      final db = _openSeededDb();
      addTearDown(db.close);
      final key = await _installKey(db, 'dev-ksr', 1);
      addTearDown(key.destroy);

      final packet = await _sealSale(
        key: key,
        secretHex: 'c' * 64,
        deviceId: 'dev-ksr',
        deviceCode: 'KSR1',
        role: 'cashier',
      );
      await expectLater(
        importSyncEnvelope(db, packet),
        throwsA(isA<SyncAuthenticationException>()),
      );
      expect(_count(db, 'staging_events'), 0);
    });

    test('peran tidak sesuai dikarantina role_violation', () async {
      final db = _openSeededDb();
      addTearDown(db.close);
      final key = await _installKey(db, 'dev-gdg', 2);
      addTearDown(key.destroy);

      final packet = await _sealSale(
        key: key,
        secretHex: 'b' * 64,
        deviceId: 'dev-gdg',
        deviceCode: 'GDG1',
        role: 'warehouse',
      );
      final result = await importSyncEnvelope(
        db,
        packet,
        clock: Clock.fixed(DateTime.utc(2026, 12, 23, 4, 1)),
      );
      expect(result.staged, 0);
      expect(result.quarantined, 1);
      final row = db.select(
        'SELECT status, reject_reason FROM staging_events',
      ).first;
      expect(row['status'], 'quarantined');
      expect(row['reject_reason'], 'role_violation');
    });

    test('pencabutan menolak event setelah revoked_at saja', () async {
      final db = _openSeededDb();
      addTearDown(db.close);
      final key = await _installKey(db, 'dev-ksr', 1);
      addTearDown(key.destroy);
      db.execute(
        'UPDATE paired_devices SET revoked_at = ? WHERE id = ?',
        ['2026-12-23T03:00:00.000Z', 'dev-ksr'],
      );

      final beforeRevoke = await _sealSale(
        key: key,
        secretHex: 'a' * 64,
        deviceId: 'dev-ksr',
        deviceCode: 'KSR1',
        role: 'cashier',
        createdAt: '2026-12-23T02:30:00.000Z',
      );
      final accepted = await importSyncEnvelope(
        db,
        beforeRevoke,
        clock: Clock.fixed(DateTime.utc(2026, 12, 23, 2, 31)),
      );
      expect(accepted.staged, 1);
      expect(accepted.quarantined, 0);

      final afterRevoke = await _sealSale(
        key: key,
        secretHex: 'a' * 64,
        deviceId: 'dev-ksr',
        deviceCode: 'KSR1',
        role: 'cashier',
        createdAt: '2026-12-23T03:30:00.000Z',
        eventSuffix: 'b',
      );
      final revoked = await importSyncEnvelope(
        db,
        afterRevoke,
        clock: Clock.fixed(DateTime.utc(2026, 12, 23, 3, 31)),
      );
      expect(revoked.staged, 0);
      expect(revoked.quarantined, 1);
      final row = db.select(
        "SELECT reject_reason FROM staging_events WHERE created_at = ?",
        ['2026-12-23T03:30:00.000Z'],
      ).first;
      expect(row['reject_reason'], 'device_revoked');
    });

    test('selisih jam > 15 menit dikarantina clock_skew', () async {
      final db = _openSeededDb();
      addTearDown(db.close);
      final key = await _installKey(db, 'dev-ksr', 1);
      addTearDown(key.destroy);

      final packet = await _sealSale(
        key: key,
        secretHex: 'a' * 64,
        deviceId: 'dev-ksr',
        deviceCode: 'KSR1',
        role: 'cashier',
      );
      final result = await importSyncEnvelope(
        db,
        packet,
        clock: Clock.fixed(DateTime.utc(2026, 12, 23, 7)),
      );
      expect(result.quarantined, 1);
      expect(
        db.select('SELECT reject_reason FROM staging_events').first[
            'reject_reason'
        ],
        'clock_skew',
      );
      expect(_count(db, 'applied_events'), 0);
    });

    test('payload cacat tidak menulis baris staging', () async {
      final db = _openSeededDb();
      addTearDown(db.close);
      final key = await _installKey(db, 'dev-ksr', 1);
      addTearDown(key.destroy);

      final packet = await _sealPayload(
        key: key,
        secretHex: 'a' * 64,
        deviceId: 'dev-ksr',
        deviceCode: 'KSR1',
        role: 'cashier',
        events: [
          {
            'event_id': 'not-a-uuid',
            'device_id': 'dev-ksr',
            'event_type': 'sale',
            'business_date': syncBusinessDate,
            'created_at': '2026-12-23T04:00:00.000Z',
            'warehouse_id': 'wh-01',
            'payload_sha256': syncPayloadHash('x'),
            'lines': const <Object?>[],
          },
        ],
      );
      await expectLater(
        importSyncEnvelope(db, packet, clock: Clock.fixed(DateTime.utc(2026, 12, 23, 4, 1))),
        throwsA(isA<SyncValidationException>()),
      );
      expect(_count(db, 'staging_events'), 0);
      expect(_count(db, 'staging_event_lines'), 0);
    });

    test('event_count header wajib sama dengan payload', () async {
      final db = _openSeededDb();
      addTearDown(db.close);
      final key = await _installKey(db, 'dev-ksr', 1);
      addTearDown(key.destroy);

      final packet = await _sealPayload(
        key: key,
        secretHex: 'a' * 64,
        deviceId: 'dev-ksr',
        deviceCode: 'KSR1',
        role: 'cashier',
        events: const <Map<String, Object?>>[],
        eventCount: 2,
      );
      await expectLater(
        importSyncEnvelope(db, packet),
        throwsA(isA<SyncValidationException>()),
      );
      expect(_count(db, 'staging_events'), 0);
    });
  });
}

Database _openSeededDb() {
  final db = openDomainDb();
  seedSyncVector(db);
  return db;
}

Future<DeviceSigningKey> _installKey(Database db, String deviceId, int seed) async {
  final key = await DeviceSigningKey.fromSeed(
    List<int>.generate(32, (index) => (index + seed) & 0xFF),
  );
  db.execute(
    'UPDATE paired_devices SET sign_public_key = ?, paired_at = ? WHERE id = ?',
    [key.publicKeyHex, _pairedAt, deviceId],
  );
  return key;
}

Future<Uint8List> _sealSale({
  required DeviceSigningKey key,
  required String secretHex,
  required String deviceId,
  required String deviceCode,
  required String role,
  String createdAt = '2026-12-23T04:00:00.000Z',
  String eventSuffix = 'a',
}) => _sealPayload(
  key: key,
  secretHex: secretHex,
  deviceId: deviceId,
  deviceCode: deviceCode,
  role: role,
  events: [
    {
      'event_id': '00000000-0000-7000-8000-00000000000$eventSuffix',
      'device_id': deviceId,
      'event_type': 'sale',
      'business_date': syncBusinessDate,
      'created_at': createdAt,
      'warehouse_id': 'wh-01',
      'payload_sha256': syncPayloadHash('sale-$eventSuffix'),
      'staff_id': 'siti',
      'invoice_number': 'KSR1-261223-0001',
      'payment_method': 'cash',
      'total_amount': 87500,
      'paid_amount': 100000,
      'change_amount': 12500,
      'lines': [
        {
          'line_no': 1,
          'product_id': 'p-indomie',
          'unit_id': 'u-indomie-pcs',
          'conversion_factor': 1,
          'qty': 25,
          'unit_price': 3500,
        },
      ],
    },
  ],
);

Future<Uint8List> _sealPayload({
  required DeviceSigningKey key,
  required String secretHex,
  required String deviceId,
  required String deviceCode,
  required String role,
  required List<Map<String, Object?>> events,
  int? eventCount,
}) async {
  final payload = Uint8List.fromList(
    utf8.encode(jsonEncode({'events': events})),
  );
  return const SyncEnvelopeCodec().seal(
    pairingSecret: hexToBytes(secretHex),
    header: {
      'format': kSyncEnvelopeHeaderFormat,
      'format_version': kSyncEnvelopeFormatVersion,
      'device_id': deviceId,
      'device_code': deviceCode,
      'allowed_role': role,
      'warehouse_id': 'wh-01',
      'business_date': syncBusinessDate,
      'created_at': '2026-12-23T03:59:00.000Z',
      'event_count': eventCount ?? events.length,
      'schema_version': 1,
      'app_version': '0.13.0-alpha',
      'cipher_version': 'sqlcipher-4',
      'payload_sha256': await syncPayloadSha256(payload),
    },
    payload: payload,
    deviceKey: key,
  );
}

int _count(Database db, String table) =>
    db.select('SELECT COUNT(*) AS c FROM $table').first['c'] as int;
