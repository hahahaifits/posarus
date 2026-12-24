/// Staf lokal dan PIN ganti shift berkas temp `C&W`.
///
/// PIN bukan lapisan enkripsi: ia otorisasi UI + jejak audit. Berkas temp
/// memakai KDF cepat [kCwPinPbkdf2Iterations] (ADR `0006` §10) agar ganti shift
/// tidak menunggu 600.000 iterasi. Backoff `failed_attempts`/`locked_until`
/// diperbarui atomik dalam satu transaksi.
library;

import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../../core/crypto/kdf.dart';
import '../../core/crypto/pin_service.dart';
import '../../core/db/database.dart';
import '../../core/db/temp/temp_database.dart';
import '../../core/db/temp/temp_pairing_pin.dart';
import '../../core/utils/clock.dart';

/// Hasil satu percobaan PIN staf lokal.
enum CwPinOutcome {
  /// PIN benar dan backoff direset.
  verified,

  /// PIN salah, belum terkunci.
  rejected,

  /// Petugas masih terkunci; PIN tidak diperiksa.
  locked,

  /// Peran petugas tidak cocok dengan peran berkas temp aktif.
  roleViolation,

  /// Data PIN petugas belum diatur.
  notConfigured,
}

/// Hasil verifikasi PIN staf lokal.
final class CwPinCheck {
  const CwPinCheck({
    required this.outcome,
    required this.failedAttempts,
    this.lockedUntil,
  });

  final CwPinOutcome outcome;
  final int failedAttempts;
  final DateTime? lockedUntil;

  bool get isVerified => outcome == CwPinOutcome.verified;
  bool get isLocked => outcome == CwPinOutcome.locked;
}

/// Kesalahan data staf lokal berkas temp.
class CwLocalStaffException implements Exception {
  const CwLocalStaffException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Satu baris `local_staff` tanpa PIN mentah.
final class CwLocalStaff {
  const CwLocalStaff({
    required this.id,
    required this.name,
    required this.role,
    required this.isActive,
    required this.failedAttempts,
    required this.hasPin,
    this.lockedUntil,
  });

  final String id;
  final String name;
  final String role;
  final bool isActive;
  final int failedAttempts;

  /// True bila staf sudah membuat PIN pribadi di perangkat ini.
  final bool hasPin;
  final DateTime? lockedUntil;

  /// Alias baca: PIN pribadi belum dibuat (staf masih dari roster undangan).
  bool get needsPin => !hasPin;
}

/// Kebijakan sesi `C&W` dari `local_settings`.
final class CwSessionPolicy {
  const CwSessionPolicy({required this.timeoutMinutes});

  /// Durasi sesi perangkat; baku 15 menit (ADR `0006` §10).
  final int timeoutMinutes;

  /// True bila sesi yang mulai [startedAt] sudah lewat [nowUtc].
  bool isExpired({required DateTime startedAt, required DateTime nowUtc}) =>
      !nowUtc.isBefore(startedAt.add(Duration(minutes: timeoutMinutes)));
}

/// Layanan staf lokal + PIN cepat berkas temp.
class CwLocalStaffService {
  const CwLocalStaffService({this.pinService = const PinService()});

  final PinService pinService;

  /// Menambah/mengganti satu staf lokal dengan PIN baru.
  ///
  /// [role] wajib sama dengan `local_settings.allowed_role` berkas aktif agar
  /// berkas kasir tidak pernah menerima sesi Gudang (dan sebaliknya).
  Future<void> addStaff({
    required Database db,
    required String staffId,
    required String name,
    required String role,
    required String pin,
    DateTime? nowUtc,
  }) async {
    if (staffId.trim().isEmpty) {
      throw const CwLocalStaffException('ID staf wajib diisi.');
    }
    if (name.trim().isEmpty) {
      throw const CwLocalStaffException('Nama staf wajib diisi.');
    }
    final allowedRole = requireAllowedRole(db);
    if (role != allowedRole) {
      throw CwLocalStaffException(
        'Peran $role tidak boleh dipakai di berkas $allowedRole.',
      );
    }
    pinService.requireValidPinFormat(pin);
    final record = await pinService.createPin(
      pin,
      iterations: kCwPinPbkdf2Iterations,
    );
    final now = formatUtcIso8601((nowUtc ?? DateTime.now()).toUtc());
    try {
      db.execute(
        'INSERT INTO local_staff (id, name, role, pin_hash, pin_salt, '
        'kdf_iterations, failed_attempts, locked_until, is_active, '
        'created_at, updated_at) '
        'VALUES (?, ?, ?, ?, ?, ?, 0, NULL, 1, ?, ?) '
        'ON CONFLICT (id) DO UPDATE SET name = excluded.name, '
        'role = excluded.role, pin_hash = excluded.pin_hash, '
        'pin_salt = excluded.pin_salt, '
        'kdf_iterations = excluded.kdf_iterations, failed_attempts = 0, '
        'locked_until = NULL, is_active = 1, updated_at = excluded.updated_at',
        [
          staffId,
          name,
          role,
          base64Encode(record.hash),
          base64Encode(record.salt),
          kCwPinPbkdf2Iterations,
          now,
          now,
        ],
      );
    } finally {
      record.hash.fillRange(0, record.hash.length, 0);
    }
  }

  /// Membuat PIN pribadi untuk staf roster hasil undangan.
  ///
  /// PIN pribadi wajib **berbeda** dari PIN pairing undangan (verifier-nya
  /// tersimpan di `local_settings`), agar PIN sekali pakai Admin tidak menjadi
  /// PIN login harian staf.
  Future<void> setPersonalPin({
    required Database db,
    required String staffId,
    required String pin,
    DateTime? nowUtc,
  }) async {
    pinService.requireValidPinFormat(pin);
    final rows = db.select(
      'SELECT name, role FROM local_staff WHERE id = ?',
      [staffId],
    );
    if (rows.isEmpty) {
      throw const CwLocalStaffException(
        'Petugas tidak ada di roster undangan. Pilih staf resmi dari daftar.',
      );
    }
    final sameAsPairing = await verifyCwPairingPin(
      db,
      pin: pin,
      pinService: pinService,
      nowUtc: nowUtc,
    );
    if (sameAsPairing == true) {
      throw const CwLocalStaffException(
        'PIN pribadi harus berbeda dari PIN pairing undangan.',
      );
    }
    await addStaff(
      db: db,
      staffId: staffId,
      name: rows.first['name'] as String,
      role: rows.first['role'] as String,
      pin: pin,
      nowUtc: nowUtc,
    );
  }

  /// Daftar staf lokal aktif/nonaktif untuk pemilih shift.
  List<CwLocalStaff> listStaff(Database db) {
    final rows = db.select(
      'SELECT id, name, role, pin_hash, is_active, failed_attempts, '
      'locked_until FROM local_staff ORDER BY name',
    );
    return [
      for (final row in rows)
        CwLocalStaff(
          id: row['id'] as String,
          name: row['name'] as String,
          role: row['role'] as String,
          isActive: (row['is_active'] as int) == 1,
          failedAttempts: row['failed_attempts'] as int,
          hasPin: (row['pin_hash'] as String).isNotEmpty,
          lockedUntil: _parseLockedUntil(row['locked_until'] as String?),
        ),
    ];
  }

  /// Menghapus satu staf lokal dari berkas temp ini.
  ///
  /// Hanya menyentuh `local_staff` perangkat: staf resmi di Kelola Staf `O&A`
  /// tidak berubah dan bisa muncul lagi lewat undangan berikutnya. Minimal satu
  /// staf harus tetap ada agar perangkat masih bisa dipakai masuk.
  String deleteStaff({required Database db, required String staffId}) {
    final rows = db.select(
      'SELECT name FROM local_staff WHERE id = ?',
      [staffId],
    );
    if (rows.isEmpty) {
      throw const CwLocalStaffException(
        'Petugas tidak ada di daftar staf perangkat.',
      );
    }
    final total =
        db.select('SELECT COUNT(*) AS jumlah FROM local_staff').first['jumlah']
            as int;
    if (total <= 1) {
      throw const CwLocalStaffException(
        'Minimal satu petugas harus tetap ada di perangkat ini. Pakai '
        '"Putuskan pairing" bila perangkat ingin dikeluarkan.',
      );
    }
    final name = rows.first['name'] as String;
    db.execute('DELETE FROM local_staff WHERE id = ?', [staffId]);
    return name;
  }

  /// Memverifikasi PIN [staffId] untuk berkas temp aktif.
  Future<CwPinCheck> verifyPin({
    required Database db,
    required String staffId,
    required String pin,
    DateTime? nowUtc,
  }) async {
    final now = (nowUtc ?? DateTime.now()).toUtc();
    final allowedRole = requireAllowedRole(db);
    final snapshot = _readStaff(db, staffId);
    if (!snapshot.isActive) {
      throw const CwLocalStaffException('Petugas tidak aktif.');
    }
    if (snapshot.role != allowedRole) {
      return CwPinCheck(
        outcome: CwPinOutcome.roleViolation,
        failedAttempts: snapshot.failedAttempts,
        lockedUntil: snapshot.lockedUntil,
      );
    }
    final record = snapshot.pinRecord;
    if (record == null) {
      return CwPinCheck(
        outcome: CwPinOutcome.notConfigured,
        failedAttempts: snapshot.failedAttempts,
        lockedUntil: snapshot.lockedUntil,
      );
    }
    if (pinService.isLocked(record.backoff, now: now)) {
      return CwPinCheck(
        outcome: CwPinOutcome.locked,
        failedAttempts: snapshot.failedAttempts,
        lockedUntil: snapshot.lockedUntil,
      );
    }

    final matches = await pinService.verifyPin(
      pin: pin,
      record: record,
      now: now,
      iterations: snapshot.kdfIterations,
    );
    return db.inTransaction(() {
      final fresh = _readStaff(db, staffId);
      if (fresh.role != allowedRole) {
        return CwPinCheck(
          outcome: CwPinOutcome.roleViolation,
          failedAttempts: fresh.failedAttempts,
          lockedUntil: fresh.lockedUntil,
        );
      }
      if (pinService.isLocked(fresh.backoff, now: now)) {
        return CwPinCheck(
          outcome: CwPinOutcome.locked,
          failedAttempts: fresh.failedAttempts,
          lockedUntil: fresh.lockedUntil,
        );
      }
      if (matches) {
        db.execute(
          'UPDATE local_staff SET failed_attempts = 0, locked_until = NULL, '
          'updated_at = ? WHERE id = ?',
          [formatUtcIso8601(now), staffId],
        );
        return const CwPinCheck(
          outcome: CwPinOutcome.verified,
          failedAttempts: 0,
        );
      }
      final next = pinService.nextStateOnFailure(fresh.backoff, now: now);
      db.execute(
        'UPDATE local_staff SET failed_attempts = ?, locked_until = ?, '
        'updated_at = ? WHERE id = ?',
        [
          next.failedAttempts,
          next.lockedUntil == null ? null : formatUtcIso8601(next.lockedUntil!),
          formatUtcIso8601(now),
          staffId,
        ],
      );
      return CwPinCheck(
        outcome: next.lockedUntil == null
            ? CwPinOutcome.rejected
            : CwPinOutcome.locked,
        failedAttempts: next.failedAttempts,
        lockedUntil: next.lockedUntil,
      );
    });
  }

  /// Membuka kunci PIN tanpa mengubah PIN.
  void unlockPin({
    required Database db,
    required String staffId,
    DateTime? nowUtc,
  }) {
    _readStaff(db, staffId);
    db.execute(
      'UPDATE local_staff SET failed_attempts = 0, locked_until = NULL, '
      'updated_at = ? WHERE id = ?',
      [formatUtcIso8601((nowUtc ?? DateTime.now()).toUtc()), staffId],
    );
  }

  /// Membaca kebijakan sesi lokal, baku 15 menit bila belum diatur.
  CwSessionPolicy readSessionPolicy(Database db) {
    final raw = readTemporarySetting(db, 'cw_session_timeout_minutes');
    final minutes = raw == null ? 15 : int.tryParse(raw);
    if (minutes == null || minutes < 1 || minutes > 720) {
      throw const CwLocalStaffException(
        'cw_session_timeout_minutes harus 1-720 menit.',
      );
    }
    return CwSessionPolicy(timeoutMinutes: minutes);
  }

  _CwStaffSnapshot _readStaff(Database db, String staffId) {
    final rows = db.select(
      'SELECT id, name, role, pin_hash, pin_salt, kdf_iterations, '
      'failed_attempts, locked_until, is_active FROM local_staff WHERE id = ?',
      [staffId],
    );
    if (rows.isEmpty) {
      throw const CwLocalStaffException('Petugas tidak ditemukan di perangkat.');
    }
    final row = rows.first;
    final attempts = row['failed_attempts'] as int;
    final lockedUntil = _parseLockedUntil(row['locked_until'] as String?);
    final hashText = row['pin_hash'] as String;
    final saltText = row['pin_salt'] as String;
    PinRecord? record;
    if (hashText.isNotEmpty && saltText.isNotEmpty) {
      try {
        record = PinRecord(
          salt: base64Decode(saltText),
          hash: base64Decode(hashText),
          failedAttempts: attempts,
          lockedUntil: lockedUntil,
        );
      } on FormatException {
        throw const CwLocalStaffException('Data PIN petugas rusak.');
      } on PinFormatException {
        throw const CwLocalStaffException('Data PIN petugas rusak.');
      }
    }
    return _CwStaffSnapshot(
      role: row['role'] as String,
      isActive: (row['is_active'] as int) == 1,
      kdfIterations: row['kdf_iterations'] as int,
      failedAttempts: attempts,
      lockedUntil: lockedUntil,
      pinRecord: record,
    );
  }

  /// Peran berkas temp aktif; wajib diisi saat berkas dibuat.
  String requireAllowedRole(Database db) {
    final role = readTemporarySetting(db, 'allowed_role');
    if (role == null || role.isEmpty) {
      throw const CwLocalStaffException(
        'local_settings.allowed_role belum diatur.',
      );
    }
    if (role != 'cashier' && role != 'warehouse') {
      throw CwLocalStaffException('Peran berkas temp tidak dikenal: $role.');
    }
    return role;
  }
}

DateTime? _parseLockedUntil(String? text) {
  if (text == null) return null;
  final parsed = DateTime.tryParse(text);
  if (parsed == null) {
    throw const CwLocalStaffException('Data locked_until rusak.');
  }
  return parsed;
}

final class _CwStaffSnapshot {
  const _CwStaffSnapshot({
    required this.role,
    required this.isActive,
    required this.kdfIterations,
    required this.failedAttempts,
    required this.lockedUntil,
    required this.pinRecord,
  });

  final String role;
  final bool isActive;
  final int kdfIterations;
  final int failedAttempts;
  final DateTime? lockedUntil;
  final PinRecord? pinRecord;

  PinBackoffState get backoff =>
      PinBackoffState(failedAttempts: failedAttempts, lockedUntil: lockedUntil);
}
