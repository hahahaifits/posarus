import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/device_signing.dart';
import 'package:kasir_app/core/crypto/hex_codec.dart';
import 'package:kasir_app/core/crypto/pairing_envelope.dart';
import 'package:kasir_app/core/crypto/signing_key_store.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/queries/audit_queries.dart';
import 'package:kasir_app/domain/sync/cw_pairing.dart';
import 'package:kasir_app/domain/sync/pairing.dart';
import 'package:kasir_app/domain/sync/sync_errors.dart';

import '../_support.dart';
import '../cw_support.dart';
import 'sync_support.dart';

void main() {
  late Directory dir;
  final clock = Clock.fixed(DateTime.utc(2026, 12, 23, 5));

  setUp(() {
    dir = Directory.systemTemp.createTempSync('posarus_pairing_test_');
  });

  tearDown(() {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });

  test('undangan membuat baris paired_devices tanpa kunci', () async {
    final db = openDomainDb();
    addTearDown(db.close);
    seedSyncVector(db);

    final file = await createPairingInvitation(
      db,
      deviceCode: 'GDG2',
      allowedRole: 'warehouse',
      warehouseId: 'wh-01',
      pairingPin: '1357',
      pinService: const TestPinService(),
      deviceLabel: 'Gudang 2',
      clock: clock,
      ids: syncIds(401),
      random: _fixedRandom(),
    );
    final row = db
        .select(
          'SELECT device_code, allowed_role, sign_public_key, paired_at '
          'FROM paired_devices WHERE id = ?',
          [file.invitation.deviceId],
        )
        .single;
    expect(row['device_code'], 'GDG2');
    expect(row['allowed_role'], 'warehouse');
    expect(row['sign_public_key'], isNull);
    expect(row['paired_at'], isNull);
    expect(
      db.select(
        'SELECT event_type FROM audit_log WHERE event_type = ?',
        ['device_invited'],
      ),
      hasLength(1),
    );

    final decoded = decodePairingInvitation(file.fileBytes);
    expect(decoded.deviceId, file.invitation.deviceId);
    expect(decoded.deviceCode, 'GDG2');
    expect(decoded.deviceLabel, 'Gudang 2');
    expect(decoded.pairingSecret, file.invitation.pairingSecret);

    await expectLater(
      createPairingInvitation(
        db,
        deviceCode: 'GDG1',
        allowedRole: 'warehouse',
        warehouseId: 'wh-01',
        pairingPin: '1357',
        pinService: const TestPinService(),
        clock: clock,
      ),
      throwsA(isA<SyncValidationException>()),
    );
    await expectLater(
      createPairingInvitation(
        db,
        deviceCode: 'AB12',
        allowedRole: 'cashier',
        warehouseId: 'wh-01',
        pairingPin: '1357',
        pinService: const TestPinService(),
        clock: clock,
      ),
      throwsA(isA<SyncValidationException>()),
    );
    await expectLater(
      createPairingInvitation(
        db,
        deviceCode: 'ADM1',
        allowedRole: 'admin',
        warehouseId: 'wh-01',
        pairingPin: '1357',
        pinService: const TestPinService(),
        clock: clock,
      ),
      throwsA(isA<SyncValidationException>()),
    );
    await expectLater(
      createPairingInvitation(
        db,
        deviceCode: 'KSR9',
        allowedRole: 'cashier',
        warehouseId: 'wh-99',
        pairingPin: '1357',
        pinService: const TestPinService(),
        clock: clock,
      ),
      throwsA(isA<SyncValidationException>()),
    );
  });

  test('undangan membawa zona waktu toko dan ditulis saat pairing', () async {
    final db = openDomainDb();
    addTearDown(db.close);
    seedSyncVector(db);
    final temp = openCwDb('${dir.path}${Platform.pathSeparator}cashier_tz.db');
    addTearDown(temp.close);
    seedCwSettings(temp, role: 'cashier');
    temp.execute('DELETE FROM local_settings WHERE "key" = ?', [
      'store_timezone',
    ]);

    final file = await createPairingInvitation(
      db,
      deviceCode: 'KSR7',
      allowedRole: 'cashier',
      warehouseId: 'wh-01',
      pairingPin: '1357',
      pinService: const TestPinService(),
      clock: clock,
      ids: syncIds(426),
      random: _fixedRandom(),
    );
    expect(decodePairingInvitation(file.fileBytes).storeTimezone, 'Asia/Jakarta');

    await pairCwDevice(
      db: temp,
      pairingPin: '1357',
      pinService: const TestPinService(),
      invitationBytes: file.fileBytes,
      store: _MemorySigningStore(),
      appVersion: '0.13.0-alpha',
      clock: clock,
      ids: syncIds(427),
    );
    expect(
      temp
          .select(
            'SELECT value FROM local_settings WHERE "key" = ?',
            ['store_timezone'],
          )
          .single['value'],
      'Asia/Jakarta',
    );
  });

  test('balasan sah menyimpan kunci publik dan jejak audit', () async {
    final db = openDomainDb();
    addTearDown(db.close);
    seedSyncVector(db);
    final temp = openCwDb('${dir.path}${Platform.pathSeparator}warehouse.db');
    addTearDown(temp.close);
    seedCwSettings(temp, role: 'warehouse');
    final store = _MemorySigningStore();

    final file = await createPairingInvitation(
      db,
      deviceCode: 'GDG2',
      allowedRole: 'warehouse',
      warehouseId: 'wh-01',
      pairingPin: '1357',
      pinService: const TestPinService(),
      deviceLabel: 'Gudang 2',
      clock: clock,
      ids: syncIds(402),
      random: _fixedRandom(),
    );
    final paired = await pairCwDevice(
      db: temp,
      pairingPin: '1357',
      pinService: const TestPinService(),
      invitationBytes: file.fileBytes,
      store: store,
      appVersion: '0.13.0-alpha',
      clock: clock,
      ids: syncIds(403),
    );
    expect(store.seedHex, isNotNull);
    expect(paired.identity.deviceCode, 'GDG2');
    expect(paired.identity.signPublicKeyHex.length, 64);
    expect(paired.identity.isComplete, isTrue);

    final identity = readCwDeviceIdentity(temp);
    expect(identity, isNotNull);
    expect(identity!.deviceId, file.invitation.deviceId);
    expect(identity.warehouseId, 'wh-01');
    expect(readCwPairingSecretHex(temp), file.invitation.pairingSecretHex);

    final confirmed = await importPairingConfirmation(
      db,
      paired.responseBytes,
      clock: clock,
      ids: syncIds(404),
    );
    expect(confirmed.deviceId, file.invitation.deviceId);
    expect(confirmed.alreadyPaired, isFalse);
    expect(confirmed.signPublicKeyHex, identity.signPublicKeyHex);

    final row = db
        .select(
          'SELECT sign_public_key, paired_at FROM paired_devices WHERE id = ?',
          [file.invitation.deviceId],
        )
        .single;
    expect(row['sign_public_key'], identity.signPublicKeyHex);
    expect(row['paired_at'], isNotNull);
    expect(
      db.select(
        'SELECT event_type FROM audit_log WHERE event_type = ?',
        ['device_paired'],
      ),
      hasLength(1),
    );
  });

  test('impor ganda tidak menambah baris audit', () async {
    final db = openDomainDb();
    addTearDown(db.close);
    seedSyncVector(db);
    final temp = openCwDb('${dir.path}${Platform.pathSeparator}warehouse.db');
    addTearDown(temp.close);
    seedCwSettings(temp, role: 'warehouse');
    final store = _MemorySigningStore();

    final file = await createPairingInvitation(
      db,
      deviceCode: 'GDG3',
      allowedRole: 'warehouse',
      warehouseId: 'wh-01',
      pairingPin: '1357',
      pinService: const TestPinService(),
      clock: clock,
      ids: syncIds(405),
      random: _fixedRandom(),
    );
    final paired = await pairCwDevice(
      db: temp,
      pairingPin: '1357',
      pinService: const TestPinService(),
      invitationBytes: file.fileBytes,
      store: store,
      appVersion: '0.13.0-alpha',
      clock: clock,
      ids: syncIds(406),
    );
    await importPairingConfirmation(
      db,
      paired.responseBytes,
      clock: clock,
      ids: syncIds(407),
    );
    final again = await importPairingConfirmation(
      db,
      paired.responseBytes,
      clock: clock,
      ids: syncIds(408),
    );
    expect(again.alreadyPaired, isTrue);
    expect(
      db.select(
        'SELECT event_type FROM audit_log WHERE event_type = ?',
        ['device_paired'],
      ),
      hasLength(1),
    );
  });

  test('balasan cacat, perangkat asing, dan perangkat dicabut ditolak', () async {
    final db = openDomainDb();
    addTearDown(db.close);
    seedSyncVector(db);
    final temp = openCwDb('${dir.path}${Platform.pathSeparator}warehouse.db');
    addTearDown(temp.close);
    seedCwSettings(temp, role: 'warehouse');

    final file = await createPairingInvitation(
      db,
      deviceCode: 'GDG4',
      allowedRole: 'warehouse',
      warehouseId: 'wh-01',
      pairingPin: '1357',
      pinService: const TestPinService(),
      clock: clock,
      ids: syncIds(409),
      random: _fixedRandom(),
    );
    final paired = await pairCwDevice(
      db: temp,
      pairingPin: '1357',
      pinService: const TestPinService(),
      invitationBytes: file.fileBytes,
      store: _MemorySigningStore(),
      appVersion: '0.13.0-alpha',
      clock: clock,
      ids: syncIds(410),
    );

    // Ubah satu digit hex kunci publik: body tetap JSON sah, HMAC gagal.
    final tampered = Uint8List.fromList(paired.responseBytes);
    final marker = utf8.encode('"sign_public_key":"');
    final at = _indexOf(tampered, marker) + marker.length;
    expect(at, greaterThan(marker.length));
    tampered[at] = tampered[at] == 0x61 ? 0x62 : 0x61;
    await expectLater(
      importPairingConfirmation(db, tampered, clock: clock),
      throwsA(isA<PairingAuthenticationException>()),
    );

    // Perangkat asing: balasan dibuat untuk device_id yang tidak ada di DB.
    final strangerResponse = await encodePairingResponse(
      invitation: DevicePairingInvitation(
        deviceId: syncIds(411).nextId(),
        deviceCode: 'GDG5',
        allowedRole: 'warehouse',
        warehouseId: 'wh-01',
        deviceLabel: null,
        pairingSecret: List<int>.generate(32, (index) => index),
        createdAt: '2026-12-23T05:00:00.000Z',
        staff: const [
          PairingStaffMember(id: 'budi', name: 'Budi', role: 'warehouse'),
        ],
        sessionTimeoutMinutes: 15,
        pairingPinSalt: List<int>.generate(16, (index) => index),
        pairingPinHash: List<int>.generate(32, (index) => index),
      ),
      signPublicKeyHex: 'c' * 64,
      respondedAt: '2026-12-23T05:00:00.000Z',
      appVersion: '0.13.0-alpha',
    );
    await expectLater(
      importPairingConfirmation(db, strangerResponse, clock: clock),
      throwsA(isA<SyncValidationException>()),
    );

    // Perangkat dicabut: undangan lama ditolak saat balasan diimpor.
    db.execute('UPDATE paired_devices SET revoked_at = ? WHERE id = ?', [
      '2026-12-23T05:00:00.000Z',
      file.invitation.deviceId,
    ]);
    await expectLater(
      importPairingConfirmation(db, paired.responseBytes, clock: clock),
      throwsA(isA<SyncValidationException>()),
    );
  });

  test('berkas temp peran lain dan perangkat lain ditolak', () async {
    final db = openDomainDb();
    addTearDown(db.close);
    seedSyncVector(db);
    final invitation = await createPairingInvitation(
      db,
      deviceCode: 'KSR2',
      allowedRole: 'cashier',
      warehouseId: 'wh-01',
      pairingPin: '1357',
      pinService: const TestPinService(),
      clock: clock,
      ids: syncIds(413),
      random: _fixedRandom(),
    );

    final warehouse = openCwDb(
      '${dir.path}${Platform.pathSeparator}warehouse.db',
    );
    addTearDown(warehouse.close);
    seedCwSettings(warehouse, role: 'warehouse');
    await expectLater(
      pairCwDevice(
        db: warehouse,
        pairingPin: '1357',
      pinService: const TestPinService(),
      invitationBytes: invitation.fileBytes,
        store: _MemorySigningStore(),
        appVersion: '0.13.0-alpha',
        clock: clock,
      ),
      throwsA(isA<SyncValidationException>()),
    );

    final cashier = openCwDb('${dir.path}${Platform.pathSeparator}cashier.db');
    addTearDown(cashier.close);
    seedCwSettings(cashier, role: 'cashier');
    cashier.execute(
      'INSERT INTO local_settings (id, "key", value, updated_at) '
      "VALUES ('local-setting-device_id', 'device_id', 'other-device', ?)",
      [cwFixtureTime],
    );
    await expectLater(
      pairCwDevice(
        db: cashier,
        pairingPin: '1357',
      pinService: const TestPinService(),
      invitationBytes: invitation.fileBytes,
        store: _MemorySigningStore(),
        appVersion: '0.13.0-alpha',
        clock: clock,
      ),
      throwsA(isA<SyncValidationException>()),
    );
  });

  test('perangkat lama dicabut lalu diganti kode baru', () async {
    final db = openDomainDb();
    addTearDown(db.close);
    seedSyncVector(db);
    final store = _MemorySigningStore();

    final first = await createPairingInvitation(
      db,
      deviceCode: 'GDG6',
      allowedRole: 'warehouse',
      warehouseId: 'wh-01',
      pairingPin: '1357',
      pinService: const TestPinService(),
      clock: clock,
      ids: syncIds(414),
      random: _fixedRandom(),
    );
    final oldTemp = openCwDb(
      '${dir.path}${Platform.pathSeparator}warehouse_old.db',
    );
    addTearDown(oldTemp.close);
    seedCwSettings(oldTemp, role: 'warehouse');
    final firstPaired = await pairCwDevice(
      db: oldTemp,
      pairingPin: '1357',
      pinService: const TestPinService(),
      invitationBytes: first.fileBytes,
      store: store,
      appVersion: '0.13.0-alpha',
      clock: clock,
      ids: syncIds(415),
    );
    await importPairingConfirmation(
      db,
      firstPaired.responseBytes,
      clock: clock,
      ids: syncIds(416),
    );
    final firstKey = firstPaired.identity.signPublicKeyHex;

    // Hanya revoked_at/updated_at yang boleh berubah pada baris lama.
    db.execute(
      'UPDATE paired_devices SET revoked_at = ?, updated_at = ? WHERE id = ?',
      [
        '2026-12-23T05:30:00.000Z',
        '2026-12-23T05:30:00.000Z',
        first.invitation.deviceId,
      ],
    );
    expect(
      db.select(
        'SELECT revoked_at FROM paired_devices WHERE id = ?',
        [first.invitation.deviceId],
      ).single['revoked_at'],
      '2026-12-23T05:30:00.000Z',
    );

    // Pemasangan ulang = berkas temp baru + device_code baru.
    final second = await createPairingInvitation(
      db,
      deviceCode: 'GDG7',
      allowedRole: 'warehouse',
      warehouseId: 'wh-01',
      pairingPin: '1357',
      pinService: const TestPinService(),
      clock: clock,
      ids: syncIds(417),
      random: _fixedRandom(),
    );
    final newTemp = openCwDb(
      '${dir.path}${Platform.pathSeparator}warehouse_new.db',
    );
    addTearDown(newTemp.close);
    seedCwSettings(newTemp, role: 'warehouse');
    final secondPaired = await pairCwDevice(
      db: newTemp,
      pairingPin: '1357',
      pinService: const TestPinService(),
      invitationBytes: second.fileBytes,
      store: store,
      appVersion: '0.13.0-alpha',
      clock: clock,
      ids: syncIds(418),
    );
    expect(secondPaired.identity.signPublicKeyHex, isNot(firstKey));
    final confirmed = await importPairingConfirmation(
      db,
      secondPaired.responseBytes,
      clock: clock,
      ids: syncIds(419),
    );
    expect(confirmed.signPublicKeyHex, secondPaired.identity.signPublicKeyHex);
    expect(confirmed.alreadyPaired, isFalse);
  });

  test('undangan membawa satu staf resmi yang dipilih Admin', () async {
    final db = openDomainDb();
    addTearDown(db.close);
    seedSyncVector(db);

    final file = await createPairingInvitation(
      db,
      deviceCode: 'KSR3',
      allowedRole: 'cashier',
      warehouseId: 'wh-01',
      pairingPin: '1357',
      staffId: 'siti',
      pinService: const TestPinService(),
      clock: clock,
      ids: syncIds(420),
      random: _fixedRandom(),
    );
    final decoded = decodePairingInvitation(file.fileBytes);
    expect(decoded.staff, hasLength(1));
    expect(decoded.staff.single.id, 'siti');
    expect(decoded.staff.single.name, 'Siti');

    // Staf peran lain atau id tak dikenal ditolak, bukan diam-diam dibuang.
    await expectLater(
      createPairingInvitation(
        db,
        deviceCode: 'KSR4',
        allowedRole: 'cashier',
        warehouseId: 'wh-01',
        pairingPin: '1357',
        staffId: 'budi',
        pinService: const TestPinService(),
        clock: clock,
      ),
      throwsA(isA<SyncValidationException>()),
    );
    await expectLater(
      createPairingInvitation(
        db,
        deviceCode: 'KSR5',
        allowedRole: 'cashier',
        warehouseId: 'wh-01',
        pairingPin: '1357',
        staffId: 'tidak-ada',
        pinService: const TestPinService(),
        clock: clock,
      ),
      throwsA(isA<SyncValidationException>()),
    );
  });

  test('undangan ulang memperbarui roster dan batas sesi perangkat', () async {
    final db = openDomainDb();
    addTearDown(db.close);
    seedSyncVector(db);
    final temp = openCwDb('${dir.path}${Platform.pathSeparator}warehouse.db');
    addTearDown(temp.close);
    seedCwSettings(temp, role: 'warehouse');
    final store = _MemorySigningStore();

    final first = await createPairingInvitation(
      db,
      deviceCode: 'GDG8',
      allowedRole: 'warehouse',
      warehouseId: 'wh-01',
      pairingPin: '1357',
      staffId: 'budi',
      pinService: const TestPinService(),
      clock: clock,
      ids: syncIds(421),
      random: _fixedRandom(),
    );
    final paired = await pairCwDevice(
      db: temp,
      pairingPin: '1357',
      pinService: const TestPinService(),
      invitationBytes: first.fileBytes,
      store: store,
      appVersion: '0.13.0-alpha',
      clock: clock,
      ids: syncIds(422),
    );
    await importPairingConfirmation(
      db,
      paired.responseBytes,
      clock: clock,
      ids: syncIds(423),
    );
    expect(
      temp.select('SELECT name FROM local_staff ORDER BY name').map(
        (row) => row['name'],
      ),
      ['Budi'],
    );

    // Admin menambah staf gudang dan menaikkan batas sesi.
    db.execute(
      "INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, "
      'failed_attempts, locked_until, is_active, created_at, updated_at) '
      "VALUES ('tono', 'Tono', 'warehouse', 'h', 's', 0, NULL, 1, ?, ?)",
      ['2026-12-23T05:00:00.000Z', '2026-12-23T05:00:00.000Z'],
    );
    db.execute(
      "INSERT INTO settings (id, \"key\", value, updated_at) "
      "VALUES ('set-cw-session', 'cw_session_timeout_minutes', '30', ?)",
      ['2026-12-23T05:00:00.000Z'],
    );

    final updated = await exportPairingInvitation(
      db,
      deviceId: first.invitation.deviceId,
      pairingPin: '2468',
      staffId: 'tono',
      pinService: const TestPinService(),
      clock: clock,
      ids: syncIds(424),
    );
    final decoded = decodePairingInvitation(updated.fileBytes);
    expect(decoded.deviceId, first.invitation.deviceId);
    expect(decoded.deviceCode, 'GDG8');
    expect(decoded.staff.map((member) => member.id), ['tono']);
    expect(decoded.sessionTimeoutMinutes, 30);

    // Impor undangan terbaru di perangkat yang sama menambah staf baru.
    final reseeded = await pairCwDevice(
      db: temp,
      pairingPin: '2468',
      pinService: const TestPinService(),
      invitationBytes: updated.fileBytes,
      store: store,
      appVersion: '0.13.0-alpha',
      clock: clock,
      ids: syncIds(425),
    );
    expect(reseeded.identity.deviceId, first.invitation.deviceId);
    expect(
      temp.select('SELECT name FROM local_staff ORDER BY name').map(
        (row) => row['name'],
      ),
      ['Budi', 'Tono'],
    );
    expect(
      temp
          .select(
            'SELECT value FROM local_settings WHERE "key" = ?',
            ['cw_session_timeout_minutes'],
          )
          .single['value'],
      '30',
    );
  });

  test('pencabutan undangan mengisi revoked_at dan menulis audit', () async {
    final db = openDomainDb();
    addTearDown(db.close);
    seedSyncVector(db);
    final file = await createPairingInvitation(
      db,
      deviceCode: 'GDG8',
      allowedRole: 'warehouse',
      warehouseId: 'wh-01',
      pairingPin: '1357',
      pinService: const TestPinService(),
      clock: clock,
      ids: syncIds(430),
      random: _fixedRandom(),
    );

    final revoked = revokePairingDevice(
      db,
      deviceId: file.invitation.deviceId,
      clock: clock,
      ids: syncIds(431),
    );

    expect(revoked.deviceCode, 'GDG8');
    expect(revoked.revokedAt, '2026-12-23T05:00:00.000Z');
    final row = db
        .select(
          'SELECT revoked_at, updated_at FROM paired_devices WHERE id = ?',
          [file.invitation.deviceId],
        )
        .single;
    expect(row['revoked_at'], revoked.revokedAt);
    expect(row['updated_at'], revoked.revokedAt);
    final audit = db
        .select(
          'SELECT entity_type, entity_id, details FROM audit_log '
          'WHERE event_type = ?',
          ['device_revoked'],
        )
        .single;
    expect(audit['entity_type'], 'paired_device');
    expect(audit['entity_id'], file.invitation.deviceId);
    expect(audit['details'], 'device_code=GDG8');
  });

  test('pencabutan perangkat terpasang menyimpan kunci sebagai riwayat', () async {
    final db = openDomainDb();
    addTearDown(db.close);
    seedSyncVector(db);
    final invitation = await createPairingInvitation(
      db,
      deviceCode: 'GDG9',
      allowedRole: 'warehouse',
      warehouseId: 'wh-01',
      pairingPin: '1357',
      pinService: const TestPinService(),
      clock: clock,
      ids: syncIds(432),
      random: _fixedRandom(),
    );
    final temp = openCwDb(
      '${dir.path}${Platform.pathSeparator}warehouse_revoke.db',
    );
    addTearDown(temp.close);
    seedCwSettings(temp, role: 'warehouse');
    final paired = await pairCwDevice(
      db: temp,
      pairingPin: '1357',
      pinService: const TestPinService(),
      invitationBytes: invitation.fileBytes,
      store: _MemorySigningStore(),
      appVersion: '0.14.2-alpha',
      clock: clock,
      ids: syncIds(433),
    );
    await importPairingConfirmation(
      db,
      paired.responseBytes,
      clock: clock,
      ids: syncIds(434),
    );

    final revoked = revokePairingDevice(
      db,
      deviceId: invitation.invitation.deviceId,
      clock: clock,
      ids: syncIds(435),
    );

    final row = db
        .select(
          'SELECT sign_public_key, revoked_at FROM paired_devices WHERE id = ?',
          [invitation.invitation.deviceId],
        )
        .single;
    expect(row['sign_public_key'], paired.identity.signPublicKeyHex);
    expect(row['revoked_at'], revoked.revokedAt);
  });

  test('pencabutan ganda dan perangkat asing ditolak', () async {
    final db = openDomainDb();
    addTearDown(db.close);
    seedSyncVector(db);
    final file = await createPairingInvitation(
      db,
      deviceCode: 'GDG5',
      allowedRole: 'warehouse',
      warehouseId: 'wh-01',
      pairingPin: '1357',
      pinService: const TestPinService(),
      clock: clock,
      ids: syncIds(436),
      random: _fixedRandom(),
    );
    revokePairingDevice(
      db,
      deviceId: file.invitation.deviceId,
      clock: clock,
      ids: syncIds(437),
    );

    expect(
      () => revokePairingDevice(
        db,
        deviceId: file.invitation.deviceId,
        clock: clock,
        ids: syncIds(438),
      ),
      throwsA(isA<SyncValidationException>()),
    );
    expect(
      () => revokePairingDevice(
        db,
        deviceId: 'tidak-ada',
        clock: clock,
        ids: syncIds(439),
      ),
      throwsA(isA<SyncValidationException>()),
    );
    expect(
      db.select(
        'SELECT COUNT(*) AS c FROM audit_log WHERE event_type = ?',
        ['device_revoked'],
      ).first['c'],
      1,
    );
  });

  test('hapus perangkat hanya setelah dicabut dan kode tetap terpakai', () async {
    final db = openDomainDb();
    addTearDown(db.close);
    seedSyncVector(db);
    final file = await createPairingInvitation(
      db,
      deviceCode: 'GDG6',
      allowedRole: 'warehouse',
      warehouseId: 'wh-01',
      pairingPin: '1357',
      pinService: const TestPinService(),
      clock: clock,
      ids: syncIds(440),
      random: _fixedRandom(),
    );
    final deviceId = file.invitation.deviceId;

    // Undangan yang belum pernah dipasangkan boleh langsung dihapus.
    final deleted = deletePairingDevice(
      db,
      deviceId: deviceId,
      clock: clock,
      ids: syncIds(441),
    );

    expect(deleted.deviceCode, 'GDG6');
    expect(deleted.deletedAt, '2026-12-23T05:00:00.000Z');
    final row = db
        .select(
          'SELECT deleted_at, revoked_at FROM paired_devices WHERE id = ?',
          [deviceId],
        )
        .single;
    expect(row['deleted_at'], deleted.deletedAt);
    expect(row['revoked_at'], isNull);
    final audit = db
        .select(
          'SELECT entity_type, entity_id, details FROM audit_log '
          'WHERE event_type = ?',
          ['device_deleted'],
        )
        .single;
    expect(audit['entity_type'], 'paired_device');
    expect(audit['entity_id'], deviceId);
    expect(audit['details'], 'device_code=GDG6');

    // Perangkat terpasang wajib dicabut dulu sebelum dihapus.
    final pairedInvite = await createPairingInvitation(
      db,
      deviceCode: 'GDG7',
      allowedRole: 'warehouse',
      warehouseId: 'wh-01',
      pairingPin: '1357',
      pinService: const TestPinService(),
      clock: clock,
      ids: syncIds(442),
      random: _fixedRandom(),
    );
    final pairedId = pairedInvite.invitation.deviceId;
    db.execute(
      'UPDATE paired_devices SET sign_public_key = ?, paired_at = ? '
      'WHERE id = ?',
      ['a' * 64, '2026-12-23T05:00:00.000Z', pairedId],
    );
    expect(
      () => deletePairingDevice(db, deviceId: pairedId, clock: clock),
      throwsA(isA<SyncValidationException>()),
    );
    revokePairingDevice(
      db,
      deviceId: pairedId,
      clock: clock,
      ids: syncIds(443),
    );
    expect(
      deletePairingDevice(db, deviceId: pairedId, clock: clock).deviceCode,
      'GDG7',
    );

    // Hilang dari daftar Menu Audit dan tidak bisa dihapus/diputuskan lagi.
    expect(
      listAuditDevices(db).where((d) => d.id == deviceId),
      isEmpty,
    );
    expect(
      () => deletePairingDevice(db, deviceId: deviceId, clock: clock),
      throwsA(isA<SyncValidationException>()),
    );
    expect(
      () => revokePairingDevice(db, deviceId: deviceId, clock: clock),
      throwsA(isA<SyncValidationException>()),
    );
    // Kode perangkat tetap dipesan untuk riwayat.
    expect(
      () => createPairingInvitation(
        db,
        deviceCode: 'GDG6',
        allowedRole: 'warehouse',
        warehouseId: 'wh-01',
        pairingPin: '1357',
        pinService: const TestPinService(),
        clock: clock,
        ids: syncIds(443),
        random: _fixedRandom(),
      ),
      throwsA(isA<SyncValidationException>()),
    );
  });

  test('store kosong menghasilkan kunci baru saat dipasangkan', () async {
    final store = _MemorySigningStore();
    expect(await readDeviceSigningKey(store), isNull);
    final key = await DeviceSigningKey.generate();
    addTearDown(key.destroy);
    await writeDeviceSigningKey(store, key);
    final loaded = await readDeviceSigningKey(store);
    expect(loaded, isNotNull);
    expect(loaded!.publicKeyHex, key.publicKeyHex);
    loaded.destroy();
    await store.clear();
    expect(await readDeviceSigningKey(store), isNull);
  });
}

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

/// Sumber acak deterministik untuk `pairing_secret` di tes.
Random _fixedRandom() => Random(4242);

int _indexOf(List<int> haystack, List<int> needle) {
  for (var index = 0; index <= haystack.length - needle.length; index++) {
    var found = true;
    for (var offset = 0; offset < needle.length; offset++) {
      if (haystack[index + offset] != needle[offset]) {
        found = false;
        break;
      }
    }
    if (found) {
      return index;
    }
  }
  return -1;
}
