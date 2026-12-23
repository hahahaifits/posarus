/// Pairing sisi `C&W`: menerima berkas `PSRPAIR1`, membuat pasangan kunci
/// Ed25519 lokal, menyimpan identitas perangkat di `local_settings`, lalu
/// menulis berkas balasan `PSRPAIR2` (ADR `0006` §2).
///
/// Seed privat hanya masuk [DeviceSigningKeyStore]; berkas balasan memuat
/// kunci publik + HMAC `pairing_secret`.
library;

import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import '../../core/crypto/device_signing.dart';
import '../../core/crypto/pairing_envelope.dart';
import '../../core/crypto/signing_key_store.dart';
import '../../core/db/database.dart';
import '../../core/db/temp/temp_database.dart';
import '../../core/db/temp/temp_schema.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import 'sync_errors.dart';

/// `local_settings` milik perangkat hasil pairing.
const String kCwDeviceIdSetting = 'device_id';
const String kCwPairingSecretSetting = 'pairing_secret';
const String kCwSignPublicKeySetting = 'sign_public_key';
const String kCwPairedAtSetting = 'paired_at';

/// Identitas perangkat yang tersimpan di berkas temp.
final class CwDeviceIdentity {
  const CwDeviceIdentity({
    required this.deviceId,
    required this.deviceCode,
    required this.warehouseId,
    required this.allowedRole,
    required this.signPublicKeyHex,
    required this.pairedAt,
  });

  final String deviceId;
  final String deviceCode;
  final String warehouseId;
  final String allowedRole;
  final String signPublicKeyHex;
  final String pairedAt;

  /// `pairing_secret` dibaca terpisah agar tidak ikut tercetak di UI.
  bool get isComplete => deviceId.isNotEmpty && signPublicKeyHex.isNotEmpty;
}

/// Hasil pairing perangkat: identitas + berkas `PSRPAIR2` untuk DB Utama.
final class CwPairingResult {
  const CwPairingResult({required this.identity, required this.responseBytes});

  final CwDeviceIdentity identity;

  /// Berkas `PSRPAIR2` siap diimpor Menu Audit `O&A`.
  final Uint8List responseBytes;
}

/// Memasangkan berkas temp [db] dengan undangan `PSRPAIR1`.
///
/// Menolak berkas untuk peran lain, berkas temp yang sudah milik perangkat
/// lain, dan undangan cacat **sebelum** menyimpan seed/settings apa pun.
Future<CwPairingResult> pairCwDevice({
  required Database db,
  required List<int> invitationBytes,
  required DeviceSigningKeyStore store,
  required String appVersion,
  Clock? clock,
  UuidV7Generator? ids,
}) async {
  final effectiveClock = clock ?? Clock();
  final pairedAt = formatUtcIso8601(effectiveClock.nowUtc());
  final invitation = decodePairingInvitation(invitationBytes);

  final allowedRole = readTemporarySetting(db, 'allowed_role');
  if (allowedRole == null || !kTemporaryRoles.contains(allowedRole)) {
    throw const SyncValidationException(
      'Berkas temp belum punya peran. Buka berkas lewat aplikasi C&W.',
    );
  }
  if (allowedRole != invitation.allowedRole) {
    throw const SyncValidationException(
      'Undangan ini untuk perangkat peran lain.',
    );
  }

  final existingId = readTemporarySetting(db, kCwDeviceIdSetting);
  if (existingId != null && existingId != invitation.deviceId) {
    throw const SyncValidationException(
      'Berkas temp sudah dipasangkan dengan perangkat lain.',
    );
  }

  final existingKey = await readDeviceSigningKey(store);
  final DeviceSigningKey deviceKey;
  if (existingKey != null && existingId == invitation.deviceId) {
    deviceKey = existingKey;
  } else {
    deviceKey = await DeviceSigningKey.generate();
    await writeDeviceSigningKey(store, deviceKey);
  }

  final responseBytes = await encodePairingResponse(
    invitation: invitation,
    signPublicKeyHex: deviceKey.publicKeyHex,
    respondedAt: pairedAt,
    appVersion: appVersion,
  );
  final signPublicKeyHex = deviceKey.publicKeyHex;
  final pairingSecretHex = invitation.pairingSecretHex;
  deviceKey.destroy();
  invitation.pairingSecret.fillRange(0, invitation.pairingSecret.length, 0);

  db.inTransaction(() {
    writeTemporarySetting(
      db,
      key: kCwDeviceIdSetting,
      value: invitation.deviceId,
      updatedAt: pairedAt,
    );
    writeTemporarySetting(
      db,
      key: 'device_code',
      value: invitation.deviceCode,
      updatedAt: pairedAt,
    );
    writeTemporarySetting(
      db,
      key: 'warehouse_id',
      value: invitation.warehouseId,
      updatedAt: pairedAt,
    );
    writeTemporarySetting(
      db,
      key: kCwPairingSecretSetting,
      value: pairingSecretHex,
      updatedAt: pairedAt,
    );
    writeTemporarySetting(
      db,
      key: kCwSignPublicKeySetting,
      value: signPublicKeyHex,
      updatedAt: pairedAt,
    );
    writeTemporarySetting(
      db,
      key: kCwPairedAtSetting,
      value: pairedAt,
      updatedAt: pairedAt,
    );
  });

  return CwPairingResult(
    identity: CwDeviceIdentity(
      deviceId: invitation.deviceId,
      deviceCode: invitation.deviceCode,
      warehouseId: invitation.warehouseId,
      allowedRole: allowedRole,
      signPublicKeyHex: signPublicKeyHex,
      pairedAt: pairedAt,
    ),
    responseBytes: responseBytes,
  );
}

/// Identitas perangkat yang tersimpan di berkas temp; `null` bila belum pairing.
CwDeviceIdentity? readCwDeviceIdentity(Database db) {
  final deviceId = readTemporarySetting(db, kCwDeviceIdSetting);
  final deviceCode = readTemporarySetting(db, 'device_code');
  final warehouseId = readTemporarySetting(db, 'warehouse_id');
  final allowedRole = readTemporarySetting(db, 'allowed_role');
  final publicKey = readTemporarySetting(db, kCwSignPublicKeySetting);
  final pairedAt = readTemporarySetting(db, kCwPairedAtSetting);
  if (deviceId == null ||
      deviceCode == null ||
      warehouseId == null ||
      allowedRole == null ||
      publicKey == null ||
      pairedAt == null) {
    return null;
  }
  return CwDeviceIdentity(
    deviceId: deviceId,
    deviceCode: deviceCode,
    warehouseId: warehouseId,
    allowedRole: allowedRole,
    signPublicKeyHex: publicKey,
    pairedAt: pairedAt,
  );
}

/// `pairing_secret` perangkat saat ini sebagai hex.
///
/// Dipakai penyegel amplop `PSREV01`; `null` bila berkas belum dipasangkan.
String? readCwPairingSecretHex(Database db) =>
    readTemporarySetting(db, kCwPairingSecretSetting);

