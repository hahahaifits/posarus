/// Pairing perangkat `C&W` ke DB Utama lewat berkas `PSRPAIR1`/`PSRPAIR2`
/// (ADR `0006` §2). Sisi `O&A`: membuat undangan, menyimpan `paired_devices`,
/// lalu menerima balasan perangkat.
///
/// Modul ini tidak pernah menulis kunci privat: berkas `PSRPAIR2` hanya memuat
/// kunci publik Ed25519 yang sudah diikat HMAC `pairing_secret`.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import '../../core/crypto/hex_codec.dart';
import '../../core/crypto/kdf.dart';
import '../../core/crypto/pairing_envelope.dart';
import '../../core/crypto/pin_service.dart';
import '../../core/db/database.dart';
import '../../core/errors.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import '../services/app_bootstrap.dart';
import '../services/service_support.dart';
import 'sync_errors.dart';

/// Hasil pembuatan undangan pairing: baris `paired_devices` + berkas.
final class PairingInvitationFile {
  const PairingInvitationFile({
    required this.invitation,
    required this.fileBytes,
  });

  final DevicePairingInvitation invitation;

  /// Berkas `PSRPAIR1` siap disalin ke perangkat `C&W`.
  final Uint8List fileBytes;
}

/// Hasil impor berkas `PSRPAIR2`.
final class PairingConfirmationResult {
  const PairingConfirmationResult({
    required this.deviceId,
    required this.deviceCode,
    required this.allowedRole,
    required this.signPublicKeyHex,
    required this.pairedAt,
    required this.alreadyPaired,
  });

  final String deviceId;
  final String deviceCode;
  final String allowedRole;
  final String signPublicKeyHex;
  final String pairedAt;

  /// True bila perangkat sudah punya kunci publik yang sama (impor ganda).
  final bool alreadyPaired;
}

/// Hasil pencabutan perangkat (`revoked_at`).
///
/// Baris `paired_devices` **tidak** dihapus: riwayat `staging_*`/`applied_*`
/// merujuknya dengan `ON DELETE RESTRICT`. Paket dengan
/// `created_at <= revokedAt` tetap diterima; paket setelahnya dikarantina
/// `device_revoked` (ADR `0006` §2).
final class PairingRevocation {
  const PairingRevocation({
    required this.deviceId,
    required this.deviceCode,
    required this.revokedAt,
  });

  final String deviceId;
  final String deviceCode;
  final String revokedAt;
}

final RegExp _deviceCodePattern = RegExp(r'^[0-9A-Za-z]{4}$');

/// Membuat undangan `PSRPAIR1` + baris `paired_devices` yang belum punya kunci.
///
/// Staf yang diundang diambil dari `staff_users` Kelola Staf `O&A` (aktif dan
/// perannya sama dengan perangkat). Bila [staffId] diisi, undangan hanya
/// membawa staf resmi itu sehingga perangkat dipasangkan atas nama identitas
/// yang dipilih Admin. [pairingPin] adalah PIN sekali pakai untuk impor di
/// perangkat `C&W`; ia berbeda dari PIN pribadi login staf.
///
/// Baris baru selalu dibuat: trigger `trg_paired_devices_restrict_update`
/// mengunci identitas (`device_code`, `pairing_secret`, peran, gudang), jadi
/// pemasangan ulang perangkat yang kehilangan kunci memakai `device_code` baru
/// dan baris lama dicabut (`revoked_at`).
Future<PairingInvitationFile> createPairingInvitation(
  Database db, {
  required String deviceCode,
  required String allowedRole,
  required String warehouseId,
  required String pairingPin,
  String? staffId,
  String? deviceLabel,
  String? ownerSignPublicKeyHex,
  Clock? clock,
  UuidV7Generator? ids,
  Random? random,
  PinService pinService = const PinService(),
}) async {
  final effectiveClock = clock ?? Clock();
  final createdAt = formatUtcIso8601(effectiveClock.nowUtc());
  final idGen = ids ?? UuidV7Generator(clock: effectiveClock);

  final code = deviceCode.trim();
  if (!_deviceCodePattern.hasMatch(code)) {
    throw const SyncValidationException(
      'device_code harus 4 karakter alfanumerik.',
    );
  }
  if (!kPairingAllowedRoles.contains(allowedRole)) {
    throw const SyncValidationException(
      'allowed_role harus cashier atau warehouse.',
    );
  }
  final warehouse = requireNonEmpty(warehouseId, 'warehouseId');
  _requireWarehouse(db, warehouse);

  final staff = _selectPairingStaff(
    db,
    role: allowedRole,
    staffId: staffId,
  );
  final sessionMinutes = readCwSessionTimeoutMinutes(db);
  final storeTimezone = _currentStoreTimezone(db);
  final pinRecord = await _createPairingPin(pairingPin, pinService: pinService);

  final id = idGen.nextId();
  _requireUniqueDeviceCode(db, code);

  final label = deviceLabel?.trim();
  final secret = Uint8List.fromList(
    List<int>.generate(
      kPairingSecretLengthBytes,
      (_) => (random ?? Random.secure()).nextInt(256),
    ),
  );
  final secretHex = bytesToHex(secret);
  secret.fillRange(0, secret.length, 0);

  try {
    db.inTransaction(() {
      db.execute(
        'INSERT INTO paired_devices (id, device_code, label, allowed_role, '
        'warehouse_id, sign_algo, sign_public_key, pairing_secret, paired_at, '
        'revoked_at, last_event_at, created_at, updated_at) '
        "VALUES (?, ?, ?, ?, ?, 'ed25519', NULL, ?, NULL, NULL, NULL, ?, ?)",
        [
          id,
          code,
          label,
          allowedRole,
          warehouse,
          secretHex,
          createdAt,
          createdAt,
        ],
      );
      insertAuditLog(
        db,
        ids: idGen,
        eventType: 'device_invited',
        entityType: 'paired_device',
        entityId: id,
        actorId: null,
        approvedBy: null,
        details: 'device_code=$code role=$allowedRole '
            'staff=${staff.length}',
        createdAt: createdAt,
      );
    });
    // Hash wajib disalin undangan sebelum buffer PIN dikosongkan.
    final invitation = DevicePairingInvitation(
      deviceId: id,
      deviceCode: code,
      allowedRole: allowedRole,
      warehouseId: warehouse,
      deviceLabel: label,
      pairingSecret: hexToBytes(secretHex),
      createdAt: createdAt,
      staff: staff,
      sessionTimeoutMinutes: sessionMinutes,
      pairingPinSalt: pinRecord.salt,
      pairingPinHash: pinRecord.hash,
      pairingPinIterations: kCwPinPbkdf2Iterations,
      ownerSignPublicKeyHex: ownerSignPublicKeyHex,
      storeTimezone: storeTimezone,
    );
    final fileBytes = encodePairingInvitation(invitation);
    return PairingInvitationFile(invitation: invitation, fileBytes: fileBytes);
  } finally {
    pinRecord.hash.fillRange(0, pinRecord.hash.length, 0);
  }
}

/// Mengekspor ulang undangan untuk perangkat terdaftar.
///
/// Dipakai dua alur: melanjutkan pairing yang balasannya belum diimpor, dan
/// memperbarui roster/batas sesi perangkat yang sudah terpasang. Admin
/// menetapkan PIN pairing baru saat ekspor; `pairing_secret` dan identitas
/// perangkat tidak berubah (dikunci trigger DB). Bila [staffId] diisi,
/// undangan hanya membawa staf resmi itu; bila `null`, seluruh staf aktif
/// peran perangkat ikut agar staf baru bisa ditambahkan ke perangkat.
Future<PairingInvitationFile> exportPairingInvitation(
  Database db, {
  required String deviceId,
  required String pairingPin,
  String? staffId,
  String? ownerSignPublicKeyHex,
  Clock? clock,
  UuidV7Generator? ids,
  PinService pinService = const PinService(),
}) async {
  final effectiveClock = clock ?? Clock();
  final idGen = ids ?? UuidV7Generator(clock: effectiveClock);
  final exportedAt = formatUtcIso8601(effectiveClock.nowUtc());

  final rows = db.select(
    'SELECT device_code, label, allowed_role, warehouse_id, pairing_secret, '
    'sign_public_key, revoked_at, created_at FROM paired_devices '
    'WHERE id = ? AND deleted_at IS NULL',
    [deviceId],
  );
  if (rows.isEmpty) {
    throw const SyncValidationException(
      'Perangkat tidak ditemukan. Muat ulang Menu Audit.',
    );
  }
  final row = rows.first;
  if (row['revoked_at'] != null) {
    throw const SyncValidationException(
      'Perangkat sudah dicabut. Buat undangan baru dengan kode lain.',
    );
  }
  final allowedRole = row['allowed_role'] as String;
  final staff = _selectPairingStaff(
    db,
    role: allowedRole,
    staffId: staffId,
  );
  final sessionMinutes = readCwSessionTimeoutMinutes(db);
  final storeTimezone = _currentStoreTimezone(db);
  final pinRecord = await _createPairingPin(pairingPin, pinService: pinService);
  try {
    final invitation = DevicePairingInvitation(
      deviceId: deviceId,
      deviceCode: row['device_code'] as String,
      allowedRole: allowedRole,
      warehouseId: row['warehouse_id'] as String,
      deviceLabel: row['label'] as String?,
      pairingSecret: hexToBytes(row['pairing_secret'] as String),
      createdAt: row['created_at'] as String,
      staff: staff,
      sessionTimeoutMinutes: sessionMinutes,
      pairingPinSalt: pinRecord.salt,
      pairingPinHash: pinRecord.hash,
      pairingPinIterations: kCwPinPbkdf2Iterations,
      ownerSignPublicKeyHex: ownerSignPublicKeyHex,
      storeTimezone: storeTimezone,
    );
    final fileBytes = encodePairingInvitation(invitation);
    insertAuditLog(
      db,
      ids: idGen,
      eventType: 'device_invitation_exported',
      entityType: 'paired_device',
      entityId: deviceId,
      actorId: null,
      approvedBy: null,
      details: 'device_code=${invitation.deviceCode} '
          'role=$allowedRole staff=${staff.length}',
      createdAt: exportedAt,
    );
    return PairingInvitationFile(invitation: invitation, fileBytes: fileBytes);
  } finally {
    pinRecord.hash.fillRange(0, pinRecord.hash.length, 0);
  }
}

/// Staf aktif Kelola Staf yang boleh memakai perangkat [role].
List<PairingStaffMember> listPairingStaff(
  Database db, {
  required String role,
}) {
  if (!kPairingAllowedRoles.contains(role)) {
    throw const SyncValidationException(
      'allowed_role harus cashier atau warehouse.',
    );
  }
  final rows = db.select(
    'SELECT id, name FROM staff_users '
    'WHERE role = ? AND is_active = 1 AND deleted_at IS NULL '
    'ORDER BY name, id',
    [role],
  );
  if (rows.isEmpty) {
    throw SyncValidationException(
      'Belum ada staf ${role == 'warehouse' ? 'Gudang' : 'Kasir'} aktif. '
      'Buat stafnya dulu di Pengaturan > Kelola Staf.',
    );
  }
  return [
    for (final row in rows)
      PairingStaffMember(
        id: row['id'] as String,
        name: row['name'] as String,
        role: role,
      ),
  ];
}

/// Batas sesi `C&W` dari `settings` DB Utama; baku 15 menit.
/// Zona waktu toko yang ikut di undangan perangkat.
///
/// `C&W` memakainya menghitung tanggal kerja lokal sebelum paket katalog
/// pertama tiba; nilai baku dipakai bila `settings` belum memuatnya.
String _currentStoreTimezone(Database db) =>
    readSetting(db, 'store_timezone') ?? kDefaultStoreTimezone;

int readCwSessionTimeoutMinutes(Database db) {
  final rows = db.select(
    'SELECT value FROM settings WHERE "key" = ?',
    ['cw_session_timeout_minutes'],
  );
  if (rows.isEmpty) {
    return 15;
  }
  final minutes = int.tryParse(rows.first['value'] as String);
  if (minutes == null ||
      minutes < kPairingMinSessionMinutes ||
      minutes > kPairingMaxSessionMinutes) {
    throw const SyncValidationException(
      'Pengaturan batas sesi C&W harus 1-720 menit.',
    );
  }
  return minutes;
}

Future<PinRecord> _createPairingPin(
  String pairingPin, {
  required PinService pinService,
}) async {
  if (!pinService.isValidPinFormat(pairingPin)) {
    throw const SyncValidationException('PIN pairing harus 4-6 digit angka.');
  }
  try {
    return await pinService.createPin(
      pairingPin,
      iterations: kCwPinPbkdf2Iterations,
    );
  } on CoreException catch (error) {
    throw SyncValidationException(error.message);
  }
}

/// Membaca berkas `PSRPAIR2` dan menyimpan kunci publik perangkat.
///
/// Berhenti pada kegagalan pertama: bentuk berkas -> perangkat dikenal ->
/// belum dicabut -> HMAC `pairing_secret` -> identitas cocok dengan undangan.
Future<PairingConfirmationResult> importPairingConfirmation(
  Database db,
  List<int> fileBytes, {
  Clock? clock,
  UuidV7Generator? ids,
}) async {
  final body = readPairingFileBody(fileBytes);
  if (body['format'] != kPairingResponseFormat) {
    throw const SyncValidationException('Berkas bukan balasan PSRPAIR2.');
  }
  final deviceId = body['device_id'];
  if (deviceId is! String || deviceId.isEmpty) {
    throw const SyncValidationException('device_id wajib diisi.');
  }

  final rows = db.select(
    'SELECT device_code, allowed_role, pairing_secret, sign_public_key, '
    'paired_at, revoked_at FROM paired_devices '
    'WHERE id = ? AND deleted_at IS NULL',
    [deviceId],
  );
  if (rows.isEmpty) {
    throw const SyncValidationException(
      'Perangkat tidak dikenal DB Utama. Buat undangan baru di Menu Audit.',
    );
  }
  final row = rows.first;
  if (row['revoked_at'] != null) {
    throw const SyncValidationException(
      'Perangkat sudah dicabut. Buat undangan baru sebelum memasangkan lagi.',
    );
  }

  final secret = hexToBytes(row['pairing_secret'] as String);
  final DevicePairingConfirmation confirmed;
  try {
    confirmed = await decodePairingResponse(
      fileBytes: fileBytes,
      pairingSecret: secret,
    );
  } finally {
    secret.fillRange(0, secret.length, 0);
  }

  if (confirmed.deviceId != deviceId) {
    throw const SyncValidationException('device_id berubah di berkas balasan.');
  }
  if (confirmed.deviceCode != row['device_code']) {
    throw const SyncValidationException(
      'device_code tidak cocok dengan undangan DB Utama.',
    );
  }
  if (confirmed.allowedRole != row['allowed_role']) {
    throw const SyncValidationException(
      'allowed_role tidak cocok dengan undangan DB Utama.',
    );
  }

  final effectiveClock = clock ?? Clock();
  final pairedAt = formatUtcIso8601(effectiveClock.nowUtc());
  final idGen = ids ?? UuidV7Generator(clock: effectiveClock);
  final existing = row['sign_public_key'] as String?;
  if (existing == confirmed.signPublicKeyHex) {
    return PairingConfirmationResult(
      deviceId: deviceId,
      deviceCode: confirmed.deviceCode,
      allowedRole: confirmed.allowedRole,
      signPublicKeyHex: confirmed.signPublicKeyHex,
      pairedAt: row['paired_at'] as String? ?? pairedAt,
      alreadyPaired: true,
    );
  }
  if (existing != null) {
    throw const SyncValidationException(
      'Perangkat sudah dipasangkan dengan kunci lain. Cabut dulu di Menu Audit.',
    );
  }

  db.inTransaction(() {
    db.execute(
      'UPDATE paired_devices SET sign_public_key = ?, paired_at = ?, '
      'updated_at = ? WHERE id = ?',
      [confirmed.signPublicKeyHex, pairedAt, pairedAt, deviceId],
    );
    insertAuditLog(
      db,
      ids: idGen,
      eventType: 'device_paired',
      entityType: 'paired_device',
      entityId: deviceId,
      actorId: null,
      approvedBy: null,
      details: 'device_code=${confirmed.deviceCode} '
          'role=${confirmed.allowedRole}',
      createdAt: pairedAt,
    );
  });

  return PairingConfirmationResult(
    deviceId: deviceId,
    deviceCode: confirmed.deviceCode,
    allowedRole: confirmed.allowedRole,
    signPublicKeyHex: confirmed.signPublicKeyHex,
    pairedAt: pairedAt,
    alreadyPaired: false,
  );
}

/// Mencabut perangkat: `revoked_at` diisi sekali dan tidak bisa diubah lagi.
///
/// Berlaku untuk undangan yang belum dijawab (membatalkan undangan) maupun
/// perangkat terpasang. Baris tetap ada sebagai riwayat; paket berikutnya
/// dikarantina dengan alasan `device_revoked`.
PairingRevocation revokePairingDevice(
  Database db, {
  required String deviceId,
  Clock? clock,
  UuidV7Generator? ids,
}) {
  final effectiveClock = clock ?? Clock();
  final revokedAt = formatUtcIso8601(effectiveClock.nowUtc());
  final idGen = ids ?? UuidV7Generator(clock: effectiveClock);
  final rows = db.select(
    'SELECT device_code, revoked_at FROM paired_devices '
    'WHERE id = ? AND deleted_at IS NULL',
    [deviceId],
  );
  if (rows.isEmpty) {
    throw const SyncValidationException(
      'Perangkat tidak ditemukan. Muat ulang Menu Audit.',
    );
  }
  final code = rows.first['device_code'] as String;
  if (rows.first['revoked_at'] != null) {
    throw const SyncValidationException(
      'Perangkat sudah dicabut. Buat undangan baru dengan kode lain.',
    );
  }
  db.inTransaction(() {
    db.execute(
      'UPDATE paired_devices SET revoked_at = ?, updated_at = ? WHERE id = ?',
      [revokedAt, revokedAt, deviceId],
    );
    insertAuditLog(
      db,
      ids: idGen,
      eventType: 'device_revoked',
      entityType: 'paired_device',
      entityId: deviceId,
      actorId: null,
      approvedBy: null,
      details: 'device_code=$code',
      createdAt: revokedAt,
    );
  });
  return PairingRevocation(
    deviceId: deviceId,
    deviceCode: code,
    revokedAt: revokedAt,
  );
}

/// Hasil hapus permanen satu baris perangkat.
final class PairingDeletion {
  const PairingDeletion({
    required this.deviceId,
    required this.deviceCode,
    required this.deletedAt,
  });

  final String deviceId;
  final String deviceCode;
  final String deletedAt;
}

/// Menghapus perangkat dari daftar (soft delete, satu arah).
///
/// Baris `paired_devices` tidak dibuang karena `staging_*`, `applied_events`,
/// dan `temp_entity_aliases` merujuknya (`ON DELETE RESTRICT`). Setelah
/// `deleted_at` terisi, perangkat hilang dari Menu Audit/Sinkronisasi, paket
/// berikutnya ditolak sebagai "Perangkat tidak dikenal", dan kode perangkat
/// tetap unik di riwayat.
///
/// Syarat: perangkat sudah dicabut (`revoked_at`) atau belum pernah terpasang
/// (`sign_public_key IS NULL`), supaya transaksi yang belum dikirim tidak
/// hilang diam-diam.
PairingDeletion deletePairingDevice(
  Database db, {
  required String deviceId,
  Clock? clock,
  UuidV7Generator? ids,
}) {
  final effectiveClock = clock ?? Clock();
  final deletedAt = formatUtcIso8601(effectiveClock.nowUtc());
  final idGen = ids ?? UuidV7Generator(clock: effectiveClock);
  final rows = db.select(
    'SELECT device_code, sign_public_key, revoked_at, deleted_at '
    'FROM paired_devices WHERE id = ?',
    [deviceId],
  );
  if (rows.isEmpty) {
    throw const SyncValidationException(
      'Perangkat tidak ditemukan. Muat ulang Menu Audit.',
    );
  }
  final row = rows.first;
  final code = row['device_code'] as String;
  if (row['deleted_at'] != null) {
    throw const SyncValidationException(
      'Perangkat sudah dihapus. Muat ulang Menu Audit.',
    );
  }
  final paired = row['sign_public_key'] != null;
  if (paired && row['revoked_at'] == null) {
    throw const SyncValidationException(
      'Putuskan perangkat dulu sebelum dihapus permanen.',
    );
  }
  db.inTransaction(() {
    db.execute(
      'UPDATE paired_devices SET deleted_at = ?, updated_at = ? WHERE id = ?',
      [deletedAt, deletedAt, deviceId],
    );
    insertAuditLog(
      db,
      ids: idGen,
      eventType: 'device_deleted',
      entityType: 'paired_device',
      entityId: deviceId,
      actorId: null,
      approvedBy: null,
      details: 'device_code=$code',
      createdAt: deletedAt,
    );
  });
  return PairingDeletion(
    deviceId: deviceId,
    deviceCode: code,
    deletedAt: deletedAt,
  );
}

/// Memilih staf resmi undangan; [staffId] kosong berarti seluruh roster aktif.
List<PairingStaffMember> _selectPairingStaff(
  Database db, {
  required String role,
  String? staffId,
}) {
  final roster = listPairingStaff(db, role: role);
  if (staffId == null || staffId.trim().isEmpty) {
    return roster;
  }
  final wanted = staffId.trim();
  for (final member in roster) {
    if (member.id == wanted) {
      return [member];
    }
  }
  throw const SyncValidationException(
    'Staf yang dipilih tidak aktif untuk peran ini. Muat ulang data staf di '
    'Kelola Staf lalu buat undangan lagi.',
  );
}

void _requireWarehouse(Database db, String warehouseId) {
  final rows = db.select('SELECT 1 FROM warehouses WHERE id = ?', [warehouseId]);
  if (rows.isEmpty) {
    throw const SyncValidationException('Gudang perangkat tidak ditemukan.');
  }
}

void _requireUniqueDeviceCode(Database db, String deviceCode) {
  final paired = db.select(
    'SELECT 1 FROM paired_devices WHERE device_code = ?',
    [deviceCode],
  );
  if (paired.isNotEmpty) {
    throw const SyncValidationException('device_code sudah dipakai perangkat.');
  }
  if (readSetting(db, 'device_code') == deviceCode) {
    throw const SyncValidationException(
      'device_code sama dengan identitas perangkat toko ini.',
    );
  }
}
