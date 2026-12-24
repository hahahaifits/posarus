/// Verifikasi PIN staf untuk otorisasi UI (mis. void oleh admin).
///
/// PIN adalah otorisasi UI + jejak audit, bukan lapisan enkripsi. Backoff
/// `failed_attempts`/`locked_until` diperbarui secara atomik dalam satu DB
/// transaction agar dua percobaan paralel tidak saling menimpa.
library;

import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../../core/crypto/pin_service.dart';
import '../../core/db/database.dart';
import '../../core/utils/clock.dart';
import '../queries/query_support.dart';

/// Hasil satu percobaan PIN.
enum StaffPinOutcome {
  /// PIN benar dan state backoff direset.
  verified,

  /// PIN salah, belum terkunci.
  rejected,

  /// Petugas masih terkunci; PIN tidak diperiksa.
  locked,

  /// PIN petugas belum diatur (kolom hash/salt kosong).
  notConfigured,
}

/// Hasil verifikasi PIN staf.
final class StaffPinCheck {
  const StaffPinCheck({
    required this.outcome,
    required this.failedAttempts,
    this.lockedUntil,
  });

  final StaffPinOutcome outcome;
  final int failedAttempts;
  final DateTime? lockedUntil;

  bool get isVerified => outcome == StaffPinOutcome.verified;
  bool get isLocked => outcome == StaffPinOutcome.locked;
}

/// Kesalahan data PIN staf yang rusak.
class StaffPinDataException implements Exception {
  const StaffPinDataException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Status PIN staf tanpa membocorkan PIN mentah.
final class StaffPinStatus {
  const StaffPinStatus({
    required this.hasPin,
    required this.failedAttempts,
    this.lockedUntil,
  });

  /// True bila hash + salt PIN sudah diatur.
  final bool hasPin;

  /// Jumlah percobaan gagal beruntun.
  final int failedAttempts;

  /// Waktu kunci berakhir, atau null bila tidak terkunci.
  final DateTime? lockedUntil;

  /// True bila masih terkunci pada [now].
  bool isLockedAt(DateTime now) {
    final until = lockedUntil;
    return until != null && now.toUtc().isBefore(until.toUtc());
  }
}

/// Layanan PIN staf berbasis database.
class StaffPinService {
  const StaffPinService({this.pinService = const PinService()});

  final PinService pinService;

  /// Memverifikasi [pin] untuk [staffId] dan memperbarui backoff secara atomik.
  ///
  /// [nowUtc] dapat diinjeksi untuk tes. Verifikasi hash tetap memakai PBKDF2
  /// 600.000 iterasi di background isolate (`PinService`).
  Future<StaffPinCheck> verifyPin({
    required Database db,
    required String staffId,
    required String pin,
    DateTime? nowUtc,
  }) async {
    final now = (nowUtc ?? DateTime.now()).toUtc();
    final snapshot = _readStaff(db, staffId);
    final record = snapshot.pinRecord;
    if (record == null) {
      return StaffPinCheck(
        outcome: StaffPinOutcome.notConfigured,
        failedAttempts: snapshot.failedAttempts,
        lockedUntil: snapshot.lockedUntil,
      );
    }
    if (pinService.isLocked(record.backoff, now: now)) {
      return StaffPinCheck(
        outcome: StaffPinOutcome.locked,
        failedAttempts: snapshot.failedAttempts,
        lockedUntil: snapshot.lockedUntil,
      );
    }

    final matches = await pinService.verifyPin(
      pin: pin,
      record: record,
      now: now,
    );
    return db.inTransaction(() {
      final fresh = _readStaff(db, staffId);
      if (pinService.isLocked(fresh.backoff, now: now)) {
        return StaffPinCheck(
          outcome: StaffPinOutcome.locked,
          failedAttempts: fresh.failedAttempts,
          lockedUntil: fresh.lockedUntil,
        );
      }
      if (matches) {
        db.execute(
          'UPDATE staff_users SET failed_attempts = 0, locked_until = NULL, '
          'updated_at = ? WHERE id = ?',
          [formatUtcIso8601(now), staffId],
        );
        return const StaffPinCheck(
          outcome: StaffPinOutcome.verified,
          failedAttempts: 0,
        );
      }

      final next = pinService.nextStateOnFailure(fresh.backoff, now: now);
      db.execute(
        'UPDATE staff_users SET failed_attempts = ?, locked_until = ?, '
        'updated_at = ? WHERE id = ?',
        [
          next.failedAttempts,
          next.lockedUntil == null ? null : formatUtcIso8601(next.lockedUntil!),
          formatUtcIso8601(now),
          staffId,
        ],
      );
      return StaffPinCheck(
        outcome: next.lockedUntil == null
            ? StaffPinOutcome.rejected
            : StaffPinOutcome.locked,
        failedAttempts: next.failedAttempts,
        lockedUntil: next.lockedUntil,
      );
    });
  }

  /// Membaca status PIN tanpa memverifikasi atau menampilkan PIN.
  Future<StaffPinStatus> readStatus({
    required Database db,
    required String staffId,
  }) async {
    final rows = selectQuery(
      db,
      'SELECT pin_hash, pin_salt, failed_attempts, locked_until '
      'FROM staff_users WHERE id = ? AND deleted_at IS NULL',
      [staffId],
    );
    if (rows.isEmpty) {
      throw const StaffPinDataException(
        'Petugas tidak ditemukan. Pilih petugas lain.',
      );
    }
    final row = rows.first;
    final lockedText = row['locked_until'] as String?;
    DateTime? lockedUntil;
    if (lockedText != null) {
      lockedUntil = DateTime.tryParse(lockedText);
      if (lockedUntil == null) {
        throw const StaffPinDataException(
          'Data PIN petugas rusak. Atur ulang PIN di pengaturan.',
        );
      }
    }
    final hash = row['pin_hash'] as String;
    final salt = row['pin_salt'] as String;
    return StaffPinStatus(
      hasPin: hash.isNotEmpty && salt.isNotEmpty,
      failedAttempts: row['failed_attempts'] as int,
      lockedUntil: lockedUntil,
    );
  }

  /// Mengatur atau mengganti PIN staf.
  ///
  /// PIN mentah hanya dipakai untuk menurunkan hash di background isolate dan
  /// tidak pernah disimpan/ditampilkan.
  Future<void> setPin({
    required Database db,
    required String staffId,
    required String pin,
    DateTime? nowUtc,
  }) async {
    pinService.requireValidPinFormat(pin);
    _readStaff(db, staffId);
    final record = await pinService.createPin(pin);
    try {
      final now = (nowUtc ?? DateTime.now()).toUtc();
      db.execute(
        'UPDATE staff_users SET pin_hash = ?, pin_salt = ?, '
        'failed_attempts = 0, locked_until = NULL, updated_at = ? '
        'WHERE id = ?',
        [
          base64Encode(record.hash),
          base64Encode(record.salt),
          formatUtcIso8601(now),
          staffId,
        ],
      );
    } finally {
      record.hash.fillRange(0, record.hash.length, 0);
    }
  }

  /// Membuka kunci PIN staf tanpa mengubah PIN.
  ///
  /// Dipakai hanya setelah admin terautentikasi membuka aplikasi, sehingga
  /// kebutuhan pemulihan backoff tidak memerlukan jalur rahasia tambahan.
  Future<void> unlockPin({
    required Database db,
    required String staffId,
    DateTime? nowUtc,
  }) async {
    _readStaff(db, staffId);
    final now = (nowUtc ?? DateTime.now()).toUtc();
    db.execute(
      'UPDATE staff_users SET failed_attempts = 0, locked_until = NULL, '
      'updated_at = ? WHERE id = ?',
      [formatUtcIso8601(now), staffId],
    );
  }

  _StaffPinSnapshot _readStaff(Database db, String staffId) {
    final rows = db.select(
      'SELECT id, name, role, pin_hash, pin_salt, failed_attempts, locked_until '
      'FROM staff_users WHERE id = ? AND deleted_at IS NULL',
      [staffId],
    );
    if (rows.isEmpty) {
      throw const StaffPinDataException(
        'Petugas tidak ditemukan. Pilih petugas lain.',
      );
    }
    final row = rows.first;
    final attempts = row['failed_attempts'] as int;
    final lockedText = row['locked_until'] as String?;
    final lockedUntil = lockedText == null
        ? null
        : DateTime.tryParse(lockedText);
    final hashText = row['pin_hash'] as String;
    final saltText = row['pin_salt'] as String;
    PinRecord? record;
    if (hashText.isNotEmpty && saltText.isNotEmpty) {
      try {
        final salt = base64Decode(saltText);
        final hash = base64Decode(hashText);
        record = PinRecord(
          salt: salt,
          hash: hash,
          failedAttempts: attempts,
          lockedUntil: lockedUntil,
        );
      } on FormatException {
        throw const StaffPinDataException(
          'Data PIN petugas rusak. Atur ulang PIN di pengaturan.',
        );
      } on PinFormatException {
        throw const StaffPinDataException(
          'Data PIN petugas rusak. Atur ulang PIN di pengaturan.',
        );
      }
    }
    return _StaffPinSnapshot(
      name: row['name'] as String,
      role: row['role'] as String,
      failedAttempts: attempts,
      lockedUntil: lockedUntil,
      pinRecord: record,
    );
  }
}

final class _StaffPinSnapshot {
  const _StaffPinSnapshot({
    required this.name,
    required this.role,
    required this.failedAttempts,
    required this.lockedUntil,
    required this.pinRecord,
  });

  final String name;
  final String role;
  final int failedAttempts;
  final DateTime? lockedUntil;
  final PinRecord? pinRecord;

  PinBackoffState get backoff =>
      PinBackoffState(failedAttempts: failedAttempts, lockedUntil: lockedUntil);
}
