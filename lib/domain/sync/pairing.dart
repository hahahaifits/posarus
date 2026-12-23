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
import '../../core/crypto/pairing_envelope.dart';
import '../../core/db/database.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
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

final RegExp _deviceCodePattern = RegExp(r'^[0-9A-Za-z]{4}$');

/// Membuat undangan `PSRPAIR1` + baris `paired_devices` yang belum punya kunci.
///
/// Baris baru selalu dibuat: trigger `trg_paired_devices_restrict_update`
/// mengunci identitas (`device_code`, `pairing_secret`, peran, gudang), jadi
/// pemasangan ulang perangkat yang kehilangan kunci memakai `device_code` baru
/// dan baris lama dicabut (`revoked_at`).
PairingInvitationFile createPairingInvitation(
  Database db, {
  required String deviceCode,
  required String allowedRole,
  required String warehouseId,
  String? deviceLabel,
  Clock? clock,
  UuidV7Generator? ids,
  Random? random,
}) {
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

  db.inTransaction(() {
    db.execute(
      'INSERT INTO paired_devices (id, device_code, label, allowed_role, '
      'warehouse_id, sign_algo, sign_public_key, pairing_secret, paired_at, '
      'revoked_at, last_event_at, created_at, updated_at) '
      "VALUES (?, ?, ?, ?, ?, 'ed25519', NULL, ?, NULL, NULL, NULL, ?, ?)",
      [id, code, label, allowedRole, warehouse, secretHex, createdAt, createdAt],
    );
    insertAuditLog(
      db,
      ids: idGen,
      eventType: 'device_invited',
      entityType: 'paired_device',
      entityId: id,
      actorId: null,
      approvedBy: null,
      details: 'device_code=$code role=$allowedRole',
      createdAt: createdAt,
    );
  });

  final invitation = DevicePairingInvitation(
    deviceId: id,
    deviceCode: code,
    allowedRole: allowedRole,
    warehouseId: warehouse,
    deviceLabel: label,
    pairingSecret: hexToBytes(secretHex),
    createdAt: createdAt,
  );
  final fileBytes = encodePairingInvitation(invitation);
  return PairingInvitationFile(invitation: invitation, fileBytes: fileBytes);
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
    'paired_at, revoked_at FROM paired_devices WHERE id = ?',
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
