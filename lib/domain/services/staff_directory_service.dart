/// Direktori staf untuk layar kelola staf (khusus Pemilik).
///
/// Operasi tulis dijaga [Capability.manageStaff] / [Capability.resetStaffPin];
/// daftar staf boleh dibaca sesi terbuka agar pemilih "Ganti Staf" bisa
/// menampilkan nama. PIN, hash, dan salt tidak pernah dikembalikan ke UI.
library;

import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../../core/crypto/pin_service.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import 'app_bootstrap.dart';
import 'domain_errors.dart';
import 'session_guard.dart';
import 'service_support.dart';
import 'staff_pin_service.dart';
import 'staff_roles.dart';

/// Kesalahan direktori staf dengan pesan ramah untuk UI.
class StaffDirectoryException extends DomainException {
  const StaffDirectoryException(super.message);
}

/// Ringkasan satu staf tanpa data PIN mentah.
final class StaffSummary {
  const StaffSummary({
    required this.id,
    required this.name,
    required this.role,
    required this.isActive,
    required this.hasPin,
    required this.failedAttempts,
    this.lockedUntil,
  });

  final String id;
  final String name;
  final StaffRole role;
  final bool isActive;
  final bool hasPin;
  final int failedAttempts;
  final DateTime? lockedUntil;

  /// True bila PIN sedang terkunci pada [now].
  bool isLockedAt(DateTime now) {
    final until = lockedUntil;
    return until != null && now.toUtc().isBefore(until.toUtc());
  }
}

/// Layanan baca/tulis `staff_users` dengan penjagaan peran.
class StaffDirectoryService {
  StaffDirectoryService({
    required this.session,
    this.staffPinService = const StaffPinService(),
    Clock? clock,
    UuidV7Generator? ids,
  }) : _clock = clock ?? Clock() {
    _ids = ids ?? UuidV7Generator(clock: _clock);
  }

  final AppSession session;
  final StaffPinService staffPinService;
  final Clock _clock;
  late final UuidV7Generator _ids;

  Database get _db => session.database;

  /// Daftar staf. Aman dibaca sesi terbuka untuk pemilih staf.
  ///
  /// [includeInactive] false hanya menampilkan staf yang masih aktif. Staf yang
  /// sudah dihapus (`deleted_at` terisi) tidak pernah ikut: barisnya hanya untuk
  /// riwayat transaksi/audit.
  List<StaffSummary> listStaff({bool includeInactive = true}) {
    final rows = _db.select(
      'SELECT id, name, role, is_active, pin_hash, pin_salt, '
      'failed_attempts, locked_until FROM staff_users '
      'WHERE deleted_at IS NULL '
      '${includeInactive ? '' : 'AND is_active = 1 '}'
      'ORDER BY is_active DESC, name, id',
    );
    return [for (final row in rows) _summaryFromRow(row)];
  }

  /// Membuat staf baru. PIN opsional (4-6 angka).
  Future<StaffSummary> createStaff({
    required String name,
    required StaffRole role,
    String? pin,
  }) async {
    requireCapability(session, Capability.manageStaff);
    final normalizedName = _normalizeName(name);
    final normalizedPin = pin?.trim() ?? '';
    if (normalizedPin.isNotEmpty &&
        !staffPinService.pinService.isValidPinFormat(normalizedPin)) {
      throw const StaffDirectoryException('PIN staf harus 4-6 angka.');
    }
    final staffId = _ids.nextId();
    final now = _nowIso();
    PinRecord? pinRecord;
    try {
      if (normalizedPin.isNotEmpty) {
        pinRecord = await staffPinService.pinService.createPin(normalizedPin);
      }
      final pinHash = pinRecord == null ? '' : base64Encode(pinRecord.hash);
      final pinSalt = pinRecord == null ? '' : base64Encode(pinRecord.salt);
      _db.execute(
        'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
        'failed_attempts, locked_until, is_active, created_at, updated_at) '
        'VALUES (?, ?, ?, ?, ?, 0, NULL, 1, ?, ?)',
        [staffId, normalizedName, role.token, pinHash, pinSalt, now, now],
      );
    } on SqliteException catch (error) {
      throw _friendlySqlite(error);
    } finally {
      pinRecord?.hash.fillRange(0, pinRecord.hash.length, 0);
    }
    return _readSummary(staffId);
  }

  /// Mengubah nama staf. Nama wajib unik.
  StaffSummary renameStaff(String staffId, String name) {
    requireCapability(session, Capability.manageStaff);
    _readStaff(staffId);
    final normalizedName = _normalizeName(name);
    try {
      _db.execute(
        'UPDATE staff_users SET name = ?, updated_at = ? WHERE id = ?',
        [normalizedName, _nowIso(), staffId],
      );
    } on SqliteException catch (error) {
      throw _friendlySqlite(error);
    }
    _refreshActiveIfNeeded(staffId);
    return _readSummary(staffId);
  }

  /// Mengubah peran staf tanpa menyisakan nol Pemilik aktif.
  StaffSummary changeRole(String staffId, StaffRole role) {
    requireCapability(session, Capability.manageStaff);
    final staff = _readStaff(staffId);
    if (staff.role == StaffRole.owner &&
        role != StaffRole.owner &&
        staff.isActive) {
      _ensureAnotherActiveOwner(staffId);
    }
    _db.execute(
      'UPDATE staff_users SET role = ?, updated_at = ? WHERE id = ?',
      [role.token, _nowIso(), staffId],
    );
    _refreshActiveIfNeeded(staffId);
    return _readSummary(staffId);
  }

  /// Mengaktifkan/menonaktifkan staf.
  ///
  /// Staf yang sedang bertugas tidak bisa menonaktifkan dirinya sendiri, dan
  /// Pemilik aktif terakhir tidak bisa dinonaktifkan.
  StaffSummary setActive(String staffId, bool active) {
    requireCapability(session, Capability.manageStaff);
    final staff = _readStaff(staffId);
    if (!active && staff.isActive) {
      if (session.activeStaffId == staffId) {
        throw const StaffDirectoryException(
          'Staf yang sedang bertugas tidak bisa dinonaktifkan. Ganti staf '
          'lebih dulu.',
        );
      }
      if (staff.role == StaffRole.owner) {
        _ensureAnotherActiveOwner(staffId);
      }
    }
    _db.execute(
      'UPDATE staff_users SET is_active = ?, updated_at = ? WHERE id = ?',
      [active ? 1 : 0, _nowIso(), staffId],
    );
    return _readSummary(staffId);
  }

  /// Mengatur ulang PIN staf lain (khusus Pemilik).
  Future<void> resetPin(String staffId, String pin) async {
    requireCapability(session, Capability.resetStaffPin);
    _readStaff(staffId);
    if (!staffPinService.pinService.isValidPinFormat(pin)) {
      throw const StaffDirectoryException('PIN staf harus 4-6 angka.');
    }
    try {
      await staffPinService.setPin(db: _db, staffId: staffId, pin: pin);
    } on PinFormatException {
      throw const StaffDirectoryException('PIN staf harus 4-6 angka.');
    } on StaffPinDataException catch (error) {
      throw StaffDirectoryException(error.message);
    }
  }

  /// Membuka kunci PIN staf lain (khusus Pemilik).
  Future<void> unlockPin(String staffId) async {
    requireCapability(session, Capability.resetStaffPin);
    _readStaff(staffId);
    try {
      await staffPinService.unlockPin(db: _db, staffId: staffId);
    } on StaffPinDataException catch (error) {
      throw StaffDirectoryException(error.message);
    }
  }

  /// Menghapus staf dari daftar hidup (soft delete, satu arah).
  ///
  /// Baris `staff_users` **tidak** dibuang: transaksi, audit, dan struk lama
  /// tetap menunjuk UUID yang sama, sedangkan `deleted_at` membuat staf tidak
  /// bisa login, tidak muncul di Kelola Staf/pemilih staf, dan namanya boleh
  /// dipakai staf baru. UUID yang sudah dihapus tidak pernah diaktifkan lagi.
  ///
  /// Aturan: staf yang sedang bertugas dan Pemilik aktif terakhir tidak boleh
  /// dihapus. PIN ikut dinonaktifkan lewat `is_active = 0`.
  Future<void> deleteStaff(String staffId) async {
    requireCapability(session, Capability.manageStaff);
    final staff = _readStaff(staffId);
    if (session.activeStaffId == staffId) {
      throw const StaffDirectoryException(
        'Staf yang sedang bertugas tidak bisa dihapus. Ganti staf lebih dulu.',
      );
    }
    if (staff.role == StaffRole.owner && staff.isActive) {
      _ensureAnotherActiveOwner(staffId);
    }
    final now = _nowIso();
    _db.execute('BEGIN IMMEDIATE');
    try {
      final live = _db.select(
        'SELECT 1 FROM staff_users WHERE id = ? AND deleted_at IS NULL',
        [staffId],
      );
      if (live.isEmpty) {
        throw const StaffDirectoryException(
          'Staf sudah dihapus. Muat ulang daftar staf.',
        );
      }
      _db.execute(
        'UPDATE staff_users SET is_active = 0, deleted_at = ?, updated_at = ? '
        'WHERE id = ?',
        [now, now, staffId],
      );
      insertAuditLog(
        _db,
        ids: _ids,
        eventType: 'staff_deleted',
        entityType: 'staff_user',
        entityId: staffId,
        actorId: session.activeStaffId,
        approvedBy: null,
        details: 'name=${staff.name} role=${staff.role.token}',
        createdAt: now,
      );
      _db.execute('COMMIT');
    } catch (_) {
      if (_db.autocommit == false) {
        _db.execute('ROLLBACK');
      }
      rethrow;
    }
  }

  StaffSummary _readSummary(String staffId) {
    final rows = _db.select(
      'SELECT id, name, role, is_active, pin_hash, pin_salt, '
      'failed_attempts, locked_until FROM staff_users '
      'WHERE id = ? AND deleted_at IS NULL',
      [staffId],
    );
    if (rows.isEmpty) {
      throw const StaffDirectoryException(
        'Staf tidak ditemukan. Muat ulang daftar staf.',
      );
    }
    return _summaryFromRow(rows.first);
  }

  _StaffRow _readStaff(String staffId) {
    final rows = _db.select(
      'SELECT id, name, role, is_active FROM staff_users '
      'WHERE id = ? AND deleted_at IS NULL',
      [staffId],
    );
    if (rows.isEmpty) {
      throw const StaffDirectoryException(
        'Staf tidak ditemukan. Muat ulang daftar staf.',
      );
    }
    final row = rows.first;
    final role = StaffRole.tryParse(row['role'] as String?);
    if (role == null) {
      throw const StaffDirectoryException(
        'Peran staf rusak. Perbarui aplikasi lalu coba lagi.',
      );
    }
    return _StaffRow(
      id: row['id'] as String,
      name: row['name'] as String,
      role: role,
      isActive: (row['is_active'] as int) == 1,
    );
  }

  void _ensureAnotherActiveOwner(String excludedStaffId) {
    final rows = _db.select(
      "SELECT COUNT(*) AS total FROM staff_users WHERE role = 'owner' "
      'AND is_active = 1 AND deleted_at IS NULL AND id <> ?',
      [excludedStaffId],
    );
    final total = rows.first['total'] as int;
    if (total < 1) {
      throw const StaffDirectoryException(
        'Minimal satu Pemilik aktif harus tersisa. Tambahkan atau aktifkan '
        'Pemilik lain lebih dulu.',
      );
    }
  }

  /// Menyegarkan cache peran/nama sesi bila staf yang diubah sedang bertugas.
  void _refreshActiveIfNeeded(String staffId) {
    if (session.activeStaffId == staffId) {
      session.activateStaff(staffId: staffId);
    }
  }

  StaffSummary _summaryFromRow(Row row) {
    final role = StaffRole.tryParse(row['role'] as String?);
    if (role == null) {
      throw const StaffDirectoryException(
        'Peran staf rusak. Perbarui aplikasi lalu coba lagi.',
      );
    }
    final hash = row['pin_hash'] as String;
    final salt = row['pin_salt'] as String;
    final lockedText = row['locked_until'] as String?;
    return StaffSummary(
      id: row['id'] as String,
      name: row['name'] as String,
      role: role,
      isActive: (row['is_active'] as int) == 1,
      hasPin: hash.isNotEmpty && salt.isNotEmpty,
      failedAttempts: row['failed_attempts'] as int,
      lockedUntil: lockedText == null ? null : DateTime.tryParse(lockedText),
    );
  }

  String _normalizeName(String value) {
    final name = value.trim();
    if (name.isEmpty) {
      throw const StaffDirectoryException('Nama staf wajib diisi.');
    }
    if (name.length > 80) {
      throw const StaffDirectoryException('Nama staf maksimal 80 karakter.');
    }
    return name;
  }

  StaffDirectoryException _friendlySqlite(SqliteException error) {
    final message = error.message.toLowerCase();
    if (message.contains('unique constraint failed') &&
        message.contains('staff_users.name')) {
      return const StaffDirectoryException(
        'Nama staf sudah dipakai. Pilih nama lain.',
      );
    }
    return const StaffDirectoryException(
      'Data staf gagal disimpan. Periksa isian lalu coba lagi.',
    );
  }

  String _nowIso() => formatUtcIso8601(_clock.nowUtc());
}

final class _StaffRow {
  const _StaffRow({
    required this.id,
    required this.name,
    required this.role,
    required this.isActive,
  });

  final String id;
  final String name;
  final StaffRole role;
  final bool isActive;
}
