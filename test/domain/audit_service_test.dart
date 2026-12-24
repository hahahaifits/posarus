import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/device_signing.dart';
import 'package:kasir_app/core/crypto/hex_codec.dart';
import 'package:kasir_app/core/crypto/signing_key_store.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/audit_service.dart';
import 'package:kasir_app/domain/services/cw_pos_service.dart';
import 'package:kasir_app/domain/services/domain_errors.dart';
import 'package:kasir_app/domain/services/owner_signing_service.dart';
import 'package:kasir_app/domain/sync/batch_closing.dart';
import 'package:kasir_app/domain/sync/pairing.dart';
import 'package:kasir_app/domain/sync/sync_export.dart';

import '_support.dart';
import 'cw_support.dart';
import '../features/_support.dart';

/// Penyimpanan seed tanda tangan di memori (tanpa plugin penyimpanan aman).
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
  late Directory directory;
  late AppDataPaths paths;
  late SetupResult setup;
  late AppSession session;
  late AuditService service;
  final clock = Clock.fixed(DateTime.utc(2026, 12, 23, 4, 5));

  setUp(() async {
    directory = createTestDirectory('posarus_audit_service');
    paths = testPaths(directory);
    setup = await fastSetup(paths);
    session = setup.session;
    service = AuditService(
      session: session,
      clock: clock,
      ownerSigning: OwnerSigningService(store: _MemorySigningStore()),
    );
  });

  tearDown(() {
    if (session.isOpen) {
      session.lock();
    }
    deleteTestDirectory(directory);
  });

  test('AuditService membaca hari kerja + perangkat hasil impor paket', () async {
    final db = session.database;
    final warehouseId = db
        .select('SELECT id FROM warehouses LIMIT 1')
        .first['id'] as String;
    final deviceKey = await DeviceSigningKey.fromSeed(
      List<int>.generate(32, (index) => (index + 3) & 0xFF),
    );
    addTearDown(deviceKey.destroy);
    const pairedAt = '2026-12-22T00:00:00.000Z';
    db.execute(
      'INSERT INTO paired_devices (id, device_code, label, allowed_role, '
      'warehouse_id, sign_algo, sign_public_key, pairing_secret, paired_at, '
      'revoked_at, last_event_at, created_at, updated_at) '
      "VALUES ('dev-ksr', 'KSR1', 'Kasir', 'cashier', ?, 'ed25519', ?, ?, ?, "
      'NULL, NULL, ?, ?)',
      [
        warehouseId,
        deviceKey.publicKeyHex,
        'a' * 64,
        pairedAt,
        pairedAt,
        pairedAt,
      ],
    );

    db.execute(
      'INSERT INTO products (id, name, is_active, cost_known, stock_qty, '
      'stock_value, last_cost, created_at, updated_at) '
      "VALUES ('p-indomie', 'Indomie Goreng', 1, 0, 0, 0, 0, ?, ?)",
      [pairedAt, pairedAt],
    );
    db.execute(
      'INSERT INTO product_units (id, product_id, name, conversion_factor, '
      'is_base_unit, sell_price, created_at, updated_at) '
      "VALUES ('u-indomie-pcs', 'p-indomie', 'pcs', 1, 1, 3500, ?, ?)",
      [pairedAt, pairedAt],
    );

    final cashierPath =
        '${directory.path}${Platform.pathSeparator}cashier.db';
    final temp = openCwDb(cashierPath);    addTearDown(temp.close);
    seedCwSettings(temp, role: 'cashier');
    final staffId = setup.session.adminStaffId!;
    temp.execute(
      'INSERT INTO local_staff (id, name, role, pin_hash, pin_salt, '
      'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [
        staffId,
        'Kasir',
        'cashier',
        base64Encode(Uint8List(32)),
        base64Encode(Uint8List(16)),
        cwFixtureTime,
        cwFixtureTime,
      ],
    );
    seedCwCatalog(
      temp,
      productId: 'p-indomie',
      unitId: 'u-indomie-pcs',
      name: 'Indomie Goreng',
      sellPrice: 3500,
    );
    await postCwSale(
      temp,
      CwSaleRequest(
        deviceId: 'dev-ksr',
        staffId: staffId,
        warehouseId: warehouseId,
        paymentMethod: 'cash',
        paidAmount: 3500,
        businessDate: '2026-12-23',
        createdAt: '2026-12-23T04:00:00.000Z',
        lines: const [
          CwSaleLineInput(
            productId: 'p-indomie',
            unitId: 'u-indomie-pcs',
            qty: 1,
          ),
        ],
      ),
      clock: clock,
      ids: fixtureIds(clock: clock, seed: 21),
    );
    final packet = await sealPendingDevicePacket(
      temp,
      deviceKey: deviceKey,
      pairingSecret: hexToBytes('a' * 64),
      appVersion: '0.14.1-alpha',
      businessDate: '2026-12-23',
      clock: clock,
    );

    final imported = await service.importPacket(packet.bytes);
    expect(imported.staged, 1);
    expect(imported.deviceCode, 'KSR1');

    final days = service.days();
    expect(days, hasLength(1));
    expect(days.first.businessDate, '2026-12-23');
    expect(days.first.staged, 1);
    expect(days.first.deviceCount, 1);
    expect(days.first.hasPendingWork, isTrue);

    final events = service.events('2026-12-23');
    expect(events, hasLength(1));
    expect(events.first.eventType, 'sale');
    expect(events.first.status, 'staged');
    expect(events.first.needsDecision, isTrue);
    expect(events.first.totalAmount, 3500);
    expect(events.first.lines.single.qty, 1);

    final devices = service.devices();
    expect(devices, hasLength(1));
    expect(devices.first.deviceCode, 'KSR1');
    expect(devices.first.paired, isTrue);
  });

  test('impor sinkron menolak berkas undangan pairing', () async {
    final db = session.database;
    final warehouseId = db
        .select('SELECT id FROM warehouses LIMIT 1')
        .first['id'] as String;
    const t = '2026-12-22T00:00:00.000Z';
    db.execute(
      'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
      'failed_attempts, locked_until, is_active, created_at, updated_at) '
      "VALUES ('st-ksr', 'Kasir Sore', 'cashier', 'h', 's', 0, NULL, 1, ?, ?)",
      [t, t],
    );
    final invitation = await createPairingInvitation(
      db,
      deviceCode: 'KSR7',
      allowedRole: 'cashier',
      warehouseId: warehouseId,
      pairingPin: '1357',
      staffId: 'st-ksr',
      pinService: const TestPinService(),
      clock: clock,
    );

    await expectLater(
      service.importPacket(invitation.fileBytes),
      throwsA(
        isA<PairingFileImportException>()
            .having((error) => error.alreadyRegistered, 'alreadyRegistered', true)
            .having(
              (error) => error.message,
              'message',
              allOf(contains('pairing'), contains('sudah terdaftar')),
            ),
      ),
    );
  });

  test('peran tanpa kapabilitas Audit ditolak', () async {
    final db = session.database;
    db.execute(
      'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
      'failed_attempts, locked_until, is_active, created_at, updated_at) '
      "VALUES ('st-ksr', 'Kasir', 'cashier', 'h', 's', 0, NULL, 1, ?, ?)",
      ['2026-12-22T00:00:00.000Z', '2026-12-22T00:00:00.000Z'],
    );
    session.activateStaff(staffId: 'st-ksr');
    expect(session.activeStaffRole?.token, 'cashier');

    expect(
      () => service.days(),
      throwsA(isA<DomainAuthorizationException>()),
    );
    await expectLater(
      service.importPacket(Uint8List(0)),
      throwsA(isA<DomainAuthorizationException>()),
    );
  });

  test('keputusan UI dipetakan ke keputusan domain', () {
    final confirm = AuditProductDecision.confirm(
      name: 'Kopi',
      category: 'Minuman',
    ).toStagingDecision();
    expect(confirm.action, StagingProductAction.confirm);
    expect(confirm.name, 'Kopi');

    final merge = AuditProductDecision.merge(
      officialProductId: 'p-indomie',
      unitAliases: const {'u-temp': 'u-indomie-pcs'},
    ).toStagingDecision();
    expect(merge.action, StagingProductAction.merge);
    expect(merge.officialProductId, 'p-indomie');
    expect(merge.unitAliases, {'u-temp': 'u-indomie-pcs'});

    final reject = AuditProductDecision.reject(
      rejectReason: 'Duplikat barang resmi',
    ).toStagingDecision();
    expect(reject.action, StagingProductAction.reject);
    expect(reject.rejectReason, 'Duplikat barang resmi');
  });
}
