import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/kdf.dart';
import 'package:kasir_app/core/crypto/pin_service.dart';
import 'package:kasir_app/core/db/migrations/migrator.dart';
import 'package:kasir_app/domain/services/staff_pin_service.dart';
import 'package:sqlite3/sqlite3.dart';

const String _at = '2026-12-19T03:04:05.000Z';

/// Varian cepat untuk tes: PBKDF2 20 iterasi, bukan 600.000.
///
/// Backoff, transaksi, dan pembacaan DB tetap memakai kode produksi.
class _FastPinService extends PinService {
  const _FastPinService();

  static const int _iterations = 20;

  @override
  Future<PinRecord> createPin(
    String pin, {
    int iterations = kPbkdf2DefaultIterations,
  }) async {
    requireValidPinFormat(pin);
    final salt = generateKdfSalt(length: kPinSaltLengthBytes);
    final hash = await deriveKeyFromPasswordInBackground(
      password: pin,
      salt: salt,
      iterations: _iterations,
      outputLength: kPinHashLengthBytes,
    );
    return PinRecord(salt: salt, hash: hash);
  }

  @override
  Future<bool> verifyPin({
    required String pin,
    required PinRecord record,
    DateTime? now,
    int iterations = kPbkdf2DefaultIterations,
  }) async {
    if (!isValidPinFormat(pin)) {
      return false;
    }
    if (isLocked(record.backoff, now: now)) {
      return false;
    }
    final candidate = await deriveKeyFromPasswordInBackground(
      password: pin,
      salt: record.salt,
      iterations: _iterations,
      outputLength: kPinHashLengthBytes,
    );
    try {
      return constantTimeEquals(candidate, record.hash);
    } finally {
      candidate.fillRange(0, candidate.length, 0);
    }
  }
}

Database _openDb() {
  final db = sqlite3.openInMemory();
  db.execute('PRAGMA foreign_keys = ON');
  migrate(db);
  return db;
}

void _insertStaff(
  Database db, {
  required String pinHash,
  required String pinSalt,
  int failedAttempts = 0,
  String? lockedUntil,
}) {
  db.execute(
    'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
    'failed_attempts, locked_until, is_active, created_at, updated_at) '
    "VALUES ('s1', 'Admin', 'owner', ?, ?, ?, ?, 1, ?, ?)",
    [pinHash, pinSalt, failedAttempts, lockedUntil, _at, _at],
  );
}

Map<String, Object?> _staffRow(Database db) {
  final row = db.select(
    'SELECT failed_attempts, locked_until FROM staff_users WHERE id = ?',
    ['s1'],
  ).first;
  return {for (final key in row.keys) key: row[key]};
}

void main() {
  const pins = _FastPinService();
  const service = StaffPinService(pinService: pins);
  late PinRecord record;

  setUpAll(() async {
    record = await pins.createPin('1234');
  });

  test('PIN yang belum diatur dilaporkan tanpa memanggil KDF', () async {
    final db = _openDb();
    addTearDown(db.close);
    _insertStaff(db, pinHash: '', pinSalt: '');

    final check = await service.verifyPin(db: db, staffId: 's1', pin: '1234');
    expect(check.outcome, StaffPinOutcome.notConfigured);
    expect(check.failedAttempts, 0);
  });

  test(
    'PIN terkunci menolak sebelum hashing dan tidak menambah attempt',
    () async {
      final db = _openDb();
      addTearDown(db.close);
      final until = DateTime.utc(2026, 12, 19, 4);
      _insertStaff(
        db,
        pinHash: base64Encode(record.hash),
        pinSalt: base64Encode(record.salt),
        failedAttempts: kPinLockThreshold,
        lockedUntil: until.toIso8601String(),
      );

      final check = await service.verifyPin(
        db: db,
        staffId: 's1',
        pin: '1234',
        nowUtc: DateTime.utc(2026, 12, 19, 3, 30),
      );
      expect(check.outcome, StaffPinOutcome.locked);
      expect(check.failedAttempts, kPinLockThreshold);
      expect(check.lockedUntil, until);
      expect(_staffRow(db)['failed_attempts'], kPinLockThreshold);
    },
  );

  test('PIN salah menambah failed_attempts tepat satu per percobaan', () async {
    final db = _openDb();
    addTearDown(db.close);
    _insertStaff(
      db,
      pinHash: base64Encode(record.hash),
      pinSalt: base64Encode(record.salt),
    );
    final now = DateTime.utc(2026, 12, 19, 4);

    final first = await service.verifyPin(
      db: db,
      staffId: 's1',
      pin: '9999',
      nowUtc: now,
    );
    expect(first.outcome, StaffPinOutcome.rejected);
    expect(first.failedAttempts, 1);

    final second = await service.verifyPin(
      db: db,
      staffId: 's1',
      pin: '9999',
      nowUtc: now,
    );
    expect(second.outcome, StaffPinOutcome.rejected);
    expect(second.failedAttempts, 2);
    expect(_staffRow(db)['failed_attempts'], 2);
  });

  test('PIN benar mereset backoff', () async {
    final db = _openDb();
    addTearDown(db.close);
    _insertStaff(
      db,
      pinHash: base64Encode(record.hash),
      pinSalt: base64Encode(record.salt),
      failedAttempts: 3,
    );

    final check = await service.verifyPin(
      db: db,
      staffId: 's1',
      pin: '1234',
      nowUtc: DateTime.utc(2026, 12, 19, 4),
    );
    expect(check.outcome, StaffPinOutcome.verified);
    expect(check.failedAttempts, 0);
    expect(_staffRow(db)['failed_attempts'], 0);
    expect(_staffRow(db)['locked_until'], isNull);
  });

  test('PIN salah kelima mengunci dan menulis locked_until UTC', () async {
    final db = _openDb();
    addTearDown(db.close);
    final now = DateTime.utc(2026, 12, 19, 4);
    _insertStaff(
      db,
      pinHash: base64Encode(record.hash),
      pinSalt: base64Encode(record.salt),
      failedAttempts: 4,
    );

    final check = await service.verifyPin(
      db: db,
      staffId: 's1',
      pin: '9999',
      nowUtc: now,
    );
    expect(check.outcome, StaffPinOutcome.locked);
    expect(check.failedAttempts, kPinLockThreshold);
    expect(check.lockedUntil, now.add(const Duration(minutes: 5)));
    expect(_staffRow(db)['failed_attempts'], kPinLockThreshold);
    expect(_staffRow(db)['locked_until'], isNotNull);
  });
}
