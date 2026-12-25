import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/device_signing.dart';
import 'package:kasir_app/core/crypto/hex_codec.dart';
import 'package:kasir_app/core/crypto/signing_key_store.dart';
import 'package:kasir_app/core/db/temp/temp_database.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/services/cw_device_service.dart';
import 'package:kasir_app/domain/services/cw_pos_service.dart';
import 'package:kasir_app/domain/services/cw_temp_db_service.dart';
import 'package:kasir_app/domain/sync/catalog_sync.dart';
import 'package:kasir_app/domain/sync/cw_pairing.dart';
import 'package:sqlite3/sqlite3.dart';

import '../db/_support.dart';
import 'cw_support.dart';
import '_support.dart';
import 'sync/sync_support.dart';

/// Penyimpanan seed tanda tangan di memori.
class _MemorySigningStore implements DeviceSigningKeyStore {
  String? seedHex;

  @override
  Future<String?> readSeedHex() async => seedHex;

  @override
  Future<void> writeSeed(List<int> seed) async {
    seedHex = bytesToHex(seed);
  }

  @override
  Future<void> clear() async {
    seedHex = null;
  }
}

void main() {
  late Directory dir;
  late String cashierPath;

  final day23 = Clock.fixed(DateTime.utc(2026, 12, 23, 4));
  final day24 = Clock.fixed(DateTime.utc(2026, 12, 24, 4));

  setUp(() {
    dir = Directory.systemTemp.createTempSync('posarus_cw_sync_export_test_');
    cashierPath = '${dir.path}${Platform.pathSeparator}cashier.db';
  });

  tearDown(() {
    deleteDbFiles(cashierPath);
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });

  CwTempDb tempOf(Database db) =>
      CwTempDb(role: 'cashier', path: cashierPath, database: db);

  /// Berkas temp kasir terpasang + satu transaksi menunggu dikirim.
  Future<Database> openPairedCashier(Clock clock) async {
    final db = openCwDb(cashierPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');
    db.execute(
      'INSERT INTO local_staff (id, name, role, pin_hash, pin_salt, '
      'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [
        'st-ksr',
        'Siti',
        'cashier',
        base64Encode(List<int>.filled(32, 0)),
        base64Encode(List<int>.filled(16, 0)),
        cwFixtureTime,
        cwFixtureTime,
      ],
    );
    seedCwCatalog(
      db,
      productId: 'p-indomie',
      unitId: 'u-indomie-pcs',
      name: 'Indomie',
      sellPrice: 3500,
    );
    await postCwSale(
      db,
      const CwSaleRequest(
        deviceId: 'dev-cw-1',
        staffId: 'st-ksr',
        warehouseId: 'wh-01',
        paymentMethod: 'cash',
        paidAmount: 100000,
        lines: [
          CwSaleLineInput(
            productId: 'p-indomie',
            unitId: 'u-indomie-pcs',
            qty: 25,
          ),
        ],
      ),
      clock: clock,
      ids: fixtureIds(clock: clock),
    );
    _seedPairedDevice(db);
    return db;
  }

  test('menolak berkas yang belum dipasangkan', () async {
    final db = openCwDb(cashierPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');
    final store = _MemorySigningStore()
      ..seedHex = bytesToHex(List<int>.filled(32, 7));
    final service = CwDeviceService(
      temp: tempOf(db),
      signingStore: store,
      appVersion: '1.2.0',
    );

    await expectLater(
      service.sealPendingPacket(),
      throwsA(
        isA<CwDeviceServiceException>().having(
          (error) => error.message,
          'message',
          contains('belum dipasangkan'),
        ),
      ),
    );
  });

  test('menolak berkas tanpa transaksi menunggu', () async {
    final db = openCwDb(cashierPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');
    _seedPairedDevice(db);
    final store = _MemorySigningStore()
      ..seedHex = bytesToHex(List<int>.filled(32, 7));
    final service = CwDeviceService(
      temp: tempOf(db),
      signingStore: store,
      appVersion: '1.2.0',
    );

    expect(service.pendingCount(), 0);
    expect(service.oldestPendingBusinessDate(), isNull);
    await expectLater(
      service.sealPendingPacket(),
      throwsA(
        isA<CwDeviceServiceException>().having(
          (error) => error.message,
          'message',
          contains('Belum ada transaksi'),
        ),
      ),
    );
  });

  test('menyegel amplop PSREV01 satu hari kerja', () async {
    final db = await openPairedCashier(day23);
    final store = _MemorySigningStore()
      ..seedHex = bytesToHex(List<int>.filled(32, 7));
    final service = CwDeviceService(
      temp: tempOf(db),
      signingStore: store,
      appVersion: '1.2.0',
      clock: day23,
    );

    expect(service.pendingCount(), 1);
    final packet = await service.sealPendingPacket();

    expect(utf8.decode(packet.bytes.sublist(0, 7)), 'PSREV01');
    expect(packet.deviceCode, 'KSR1');
    expect(packet.businessDate, '2026-12-23');
    expect(packet.eventCount, 1);
    expect(packet.laterPendingCount, 0);
    expect(packet.fileName, 'KSR1-paket-2026-12-23-Posarus.enc');
    // Antrean tidak dipangkas sebelum katalog balik diterapkan.
    expect(service.pendingCount(), 1);
  });

  test('memilih hari kerja tertua dan menghitung sisa', () async {
    final db = await openPairedCashier(day23);
    await postCwSale(
      db,
      const CwSaleRequest(
        deviceId: 'dev-cw-1',
        staffId: 'st-ksr',
        warehouseId: 'wh-01',
        paymentMethod: 'cash',
        paidAmount: 17500,
        lines: [
          CwSaleLineInput(
            productId: 'p-indomie',
            unitId: 'u-indomie-pcs',
            qty: 5,
          ),
        ],
      ),
      clock: day24,
      ids: fixtureIds(clock: day24, seed: 9),
    );
    final store = _MemorySigningStore()
      ..seedHex = bytesToHex(List<int>.filled(32, 7));
    final service = CwDeviceService(
      temp: tempOf(db),
      signingStore: store,
      appVersion: '1.2.0',
      clock: day24,
    );

    expect(service.pendingCount(), 2);
    expect(service.oldestPendingBusinessDate(), '2026-12-23');

    final first = await service.sealPendingPacket();
    expect(first.businessDate, '2026-12-23');
    expect(first.eventCount, 1);
    expect(first.laterPendingCount, 1);

    final second = await service.sealPendingPacket(businessDate: '2026-12-24');
    expect(second.businessDate, '2026-12-24');
    expect(second.eventCount, 1);
    expect(second.laterPendingCount, 0);
  });

  test('menolak bila seed tanda tangan perangkat hilang', () async {
    final db = await openPairedCashier(day23);
    final service = CwDeviceService(
      temp: tempOf(db),
      signingStore: _MemorySigningStore(),
      appVersion: '1.2.0',
    );

    await expectLater(
      service.sealPendingPacket(),
      throwsA(
        isA<CwDeviceServiceException>().having(
          (error) => error.message,
          'message',
          contains('Kunci perangkat tidak ada'),
        ),
      ),
    );
  });

  test('impor katalog menolak berkas tanpa kunci tanda tangan O&A', () async {
    final db = await openPairedCashier(day23);
    final service = CwDeviceService(
      temp: tempOf(db),
      signingStore: _MemorySigningStore()..seedHex = bytesToHex(List<int>.filled(32, 7)),
      appVersion: '1.2.0',
    );

    expect(service.canImportCatalog, isFalse);
    await expectLater(
      service.importCatalogPacket(Uint8List(0)),
      throwsA(
        isA<CwDeviceServiceException>().having(
          (error) => error.message,
          'message',
          contains('belum memuat kunci tanda tangan O&A'),
        ),
      ),
    );
  });

  test('impor katalog balik lewat facade memangkas antrean', () async {
    final db = await openPairedCashier(day23);
    final main = openDomainDb();
    addTearDown(main.close);
    seedSyncVector(main);
    const closingId = '00000000-0000-7000-8000-0000000000c1';
    final eventId = db
        .select('SELECT event_id FROM pending_events')
        .first['event_id'] as String;
    const t = '2026-12-23T05:00:00.000Z';
    main.execute(
      'INSERT INTO batch_closings (id, business_date, status, opened_by, '
      'approved_by, applied_at, event_count, device_count, created_at, '
      'updated_at) VALUES (?, ?, ?, ?, ?, ?, 1, 1, ?, ?)',
      [closingId, syncBusinessDate, 'applied', 'adm', 'adm', t, t, t],
    );
    main.execute(
      'INSERT INTO applied_events (event_id, device_id, event_type, '
      'closing_id, replay_seq, applied_at) VALUES (?, ?, ?, ?, 1, ?)',
      [eventId, 'dev-ksr', 'sale', closingId, t],
    );
    main.execute(
      "UPDATE paired_devices SET sign_public_key = ?, paired_at = ? "
      "WHERE id = 'dev-ksr'",
      ['a' * 64, t],
    );
    final ownerKey = await DeviceSigningKey.fromSeed(
      List<int>.generate(32, (index) => (index + 17) & 0xFF),
    );
    addTearDown(ownerKey.destroy);
    final packet = await sealCatalogPacketForDevice(
      main,
      closingId: closingId,
      deviceId: 'dev-ksr',
      ownerKey: ownerKey,
      appVersion: '1.2.0',
    );

    writeTemporarySetting(
      db,
      key: kCwDeviceIdSetting,
      value: 'dev-ksr',
      updatedAt: cwFixtureTime,
    );
    writeTemporarySetting(
      db,
      key: kCwPairingSecretSetting,
      value: 'a' * 64,
      updatedAt: cwFixtureTime,
    );
    writeTemporarySetting(
      db,
      key: kCwOwnerSignPublicKeySetting,
      value: ownerKey.publicKeyHex,
      updatedAt: cwFixtureTime,
    );
    final service = CwDeviceService(
      temp: tempOf(db),
      signingStore: _MemorySigningStore()..seedHex = bytesToHex(List<int>.filled(32, 7)),
      appVersion: '1.2.0',
      clock: day23,
    );

    expect(service.canImportCatalog, isTrue);
    expect(service.pendingCount(), 1);
    final applied = await service.importCatalogPacket(packet.bytes);
    expect(applied.businessDate, syncBusinessDate);
    expect(applied.eventCount, 1);
    expect(applied.purgedEvents, 1);
    expect(applied.productCount, 1);
    expect(service.pendingCount(), 0);
  });
}

/// Mengisi identitas perangkat terpasang tanpa alur undangan.
void _seedPairedDevice(Database db) {
  void put(String key, String value) => writeTemporarySetting(
    db,
    key: key,
    value: value,
    updatedAt: cwFixtureTime,
  );
  put(kCwDeviceIdSetting, 'dev-cw-1');
  put('warehouse_id', 'wh-01');
  put(kCwSignPublicKeySetting, 'a' * 64);
  put(kCwPairedAtSetting, cwFixtureTime);
  put(kCwPairingSecretSetting, 'b' * 64);
}
