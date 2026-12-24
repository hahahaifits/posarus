import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/db/temp/temp_pairing_pin.dart';
import 'package:kasir_app/domain/services/cw_local_staff_service.dart';

import '../db/_support.dart';
import '_support.dart';
import 'cw_support.dart';

void main() {
  late Directory dir;
  late String dbPath;
  const service = CwLocalStaffService();

  setUp(() {
    dir = Directory.systemTemp.createTempSync('posarus_cw_staff_test_');
    dbPath = '${dir.path}${Platform.pathSeparator}cashier.db';
  });

  tearDown(() {
    deleteDbFiles(dbPath);
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });

  test('addStaff menulis PIN dengan KDF C&W 25.000 iterasi', () async {
    final db = openCwDb(dbPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');

    await service.addStaff(
      db: db,
      staffId: 'st-1',
      name: 'Budi',
      role: 'cashier',
      pin: '1234',
      nowUtc: DateTime.utc(2026, 12, 23, 4),
    );

    final row = db.select(
      'SELECT role, kdf_iterations, failed_attempts, is_active FROM local_staff',
    ).first;
    expect(row['role'], 'cashier');
    expect(row['kdf_iterations'], 25000);
    expect(row['failed_attempts'], 0);
    expect(row['is_active'], 1);
  });

  test('addStaff menolak peran di luar berkas temp aktif', () async {
    final db = openCwDb(dbPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');

    await expectLater(
      service.addStaff(
        db: db,
        staffId: 'st-1',
        name: 'Budi',
        role: 'warehouse',
        pin: '1234',
        nowUtc: DateTime.utc(2026, 12, 23, 4),
      ),
      throwsA(isA<CwLocalStaffException>()),
    );
  });

  test('verifyPin benar mengembalikan verified dan mereset backoff', () async {
    final db = openCwDb(dbPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');
    await service.addStaff(
      db: db,
      staffId: 'st-1',
      name: 'Budi',
      role: 'cashier',
      pin: '1234',
      nowUtc: DateTime.utc(2026, 12, 23, 4),
    );

    final check = await service.verifyPin(
      db: db,
      staffId: 'st-1',
      pin: '1234',
      nowUtc: DateTime.utc(2026, 12, 23, 4, 5),
    );
    expect(check.outcome, CwPinOutcome.verified);
    expect(check.failedAttempts, 0);
    expect(check.isVerified, isTrue);
  });

  test('verifyPin salah menaikkan failed_attempts lalu mengunci', () async {
    final db = openCwDb(dbPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');
    await service.addStaff(
      db: db,
      staffId: 'st-1',
      name: 'Budi',
      role: 'cashier',
      pin: '1234',
      nowUtc: DateTime.utc(2026, 12, 23, 4),
    );

    for (var attempt = 1; attempt <= 4; attempt++) {
      final check = await service.verifyPin(
        db: db,
        staffId: 'st-1',
        pin: '9999',
        nowUtc: DateTime.utc(2026, 12, 23, 4, attempt),
      );
      expect(check.outcome, CwPinOutcome.rejected);
      expect(check.failedAttempts, attempt);
    }
    final locked = await service.verifyPin(
      db: db,
      staffId: 'st-1',
      pin: '9999',
      nowUtc: DateTime.utc(2026, 12, 23, 4, 5),
    );
    expect(locked.outcome, CwPinOutcome.locked);
    expect(locked.failedAttempts, 5);
    expect(locked.lockedUntil, isNotNull);

    final whileLocked = await service.verifyPin(
      db: db,
      staffId: 'st-1',
      pin: '1234',
      nowUtc: DateTime.utc(2026, 12, 23, 4, 6),
    );
    expect(whileLocked.outcome, CwPinOutcome.locked);

    service.unlockPin(
      db: db,
      staffId: 'st-1',
      nowUtc: DateTime.utc(2026, 12, 23, 4, 7),
    );
    final afterUnlock = await service.verifyPin(
      db: db,
      staffId: 'st-1',
      pin: '1234',
      nowUtc: DateTime.utc(2026, 12, 23, 4, 8),
    );
    expect(afterUnlock.outcome, CwPinOutcome.verified);
  });

  test('verifyPin menolak peran staf yang tidak cocok dengan berkas', () async {
    final db = openCwDb(dbPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');
    final hash = base64Encode(List<int>.filled(32, 0));
    final salt = base64Encode(List<int>.filled(16, 0));
    db.execute(
      'INSERT INTO local_staff (id, name, role, pin_hash, pin_salt, '
      'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      ['st-2', 'Gudang', 'warehouse', hash, salt, cwFixtureTime, cwFixtureTime],
    );

    final check = await service.verifyPin(
      db: db,
      staffId: 'st-2',
      pin: '1234',
      nowUtc: DateTime.utc(2026, 12, 23, 4),
    );
    expect(check.outcome, CwPinOutcome.roleViolation);
  });

  test('setPersonalPin membuat PIN untuk staf roster undangan', () async {
    final db = openCwDb(dbPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');
    db.execute(
      'INSERT INTO local_staff (id, name, role, pin_hash, pin_salt, '
      'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      ['st-3', 'Siti', 'cashier', '', '', cwFixtureTime, cwFixtureTime],
    );

    const personal = CwLocalStaffService(pinService: TestPinService());
    await personal.setPersonalPin(
      db: db,
      staffId: 'st-3',
      pin: '2468',
      nowUtc: DateTime.utc(2026, 12, 23, 4),
    );

    final row = personal.listStaff(db).single;
    expect(row.hasPin, isTrue);
    expect(row.needsPin, isFalse);
    final check = await personal.verifyPin(
      db: db,
      staffId: 'st-3',
      pin: '2468',
      nowUtc: DateTime.utc(2026, 12, 23, 4, 1),
    );
    expect(check.outcome, CwPinOutcome.verified);
  });

  test('setPersonalPin menolak PIN yang sama dengan PIN pairing', () async {
    final db = openCwDb(dbPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');
    db.execute(
      'INSERT INTO local_staff (id, name, role, pin_hash, pin_salt, '
      'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      ['st-3', 'Siti', 'cashier', '', '', cwFixtureTime, cwFixtureTime],
    );
    const fast = TestPinService();
    final record = await fast.createPin('1357');
    writeCwPairingPin(
      db,
      salt: record.salt,
      hash: record.hash,
      iterations: 25000,
      updatedAt: cwFixtureTime,
    );

    const personal = CwLocalStaffService(pinService: TestPinService());
    await expectLater(
      personal.setPersonalPin(
        db: db,
        staffId: 'st-3',
        pin: '1357',
        nowUtc: DateTime.utc(2026, 12, 23, 4),
      ),
      throwsA(isA<CwLocalStaffException>()),
    );
    expect(personal.listStaff(db).single.hasPin, isFalse);
  });

  test('deleteStaff menghapus satu petugas lokal dan PIN-nya', () {
    final db = openCwDb(dbPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');
    db.execute(
      'INSERT INTO local_staff (id, name, role, pin_hash, pin_salt, '
      'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      ['st-4', 'Budi', 'cashier', '', '', cwFixtureTime, cwFixtureTime],
    );
    db.execute(
      'INSERT INTO local_staff (id, name, role, pin_hash, pin_salt, '
      'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      ['st-5', 'Siti', 'cashier', '', '', cwFixtureTime, cwFixtureTime],
    );

    final name = service.deleteStaff(db: db, staffId: 'st-4');

    expect(name, 'Budi');
    final ids = service
        .listStaff(db)
        .map((row) => row.id)
        .toList();
    expect(ids, ['st-5']);
  });

  test('deleteStaff menolak menghapus petugas lokal terakhir', () {
    final db = openCwDb(dbPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');
    db.execute(
      'INSERT INTO local_staff (id, name, role, pin_hash, pin_salt, '
      'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      ['st-6', 'Budi', 'cashier', '', '', cwFixtureTime, cwFixtureTime],
    );

    expect(
      () => service.deleteStaff(db: db, staffId: 'st-6'),
      throwsA(
        isA<CwLocalStaffException>().having(
          (error) => error.message,
          'message',
          contains('Minimal satu petugas'),
        ),
      ),
    );
    expect(service.listStaff(db), hasLength(1));
  });

  test('deleteStaff menolak id yang tidak ada di perangkat', () {
    final db = openCwDb(dbPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');

    expect(
      () => service.deleteStaff(db: db, staffId: 'st-asing'),
      throwsA(isA<CwLocalStaffException>()),
    );
  });

  test('kebijakan sesi baku 15 menit dan bisa diatur', () {
    final db = openCwDb(dbPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');

    final policy = service.readSessionPolicy(db);
    expect(policy.timeoutMinutes, 15);
    final started = DateTime.utc(2026, 12, 23, 4);
    expect(
      policy.isExpired(startedAt: started, nowUtc: DateTime.utc(2026, 12, 23, 4, 14)),
      isFalse,
    );
    expect(
      policy.isExpired(startedAt: started, nowUtc: DateTime.utc(2026, 12, 23, 4, 15)),
      isTrue,
    );
  });

  test('berkas temp tidak punya tabel laba/modal DB Utama', () {
    final db = openCwDb(dbPath);
    addTearDown(db.close);
    seedCwSettings(db, role: 'cashier');

    final tables = db
        .select('SELECT name FROM sqlite_master WHERE type = ?', ['table'])
        .map((row) => row['name'] as String)
        .toSet();
    expect(tables, isNot(contains('transactions')));
    expect(tables, isNot(contains('stock_movements')));
    expect(tables, isNot(contains('staff_users')));

    final productColumns = db
        .select('SELECT name FROM pragma_table_info(?)', ['catalog_products'])
        .map((row) => row['name'] as String)
        .toSet();
    expect(productColumns, isNot(contains('stock_value')));
    expect(productColumns, isNot(contains('last_cost')));
    expect(productColumns, isNot(contains('cost_known')));

    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    expect(
      db.select('SELECT COUNT(*) AS c FROM local_staff').first['c'] as int,
      0,
    );
  });
}
