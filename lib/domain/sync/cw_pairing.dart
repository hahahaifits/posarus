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
import '../../core/crypto/hex_codec.dart';
import '../../core/crypto/pairing_envelope.dart';
import '../../core/crypto/pin_service.dart';
import '../../core/crypto/signing_key_store.dart';
import '../../core/db/database.dart';
import '../../core/db/temp/temp_database.dart';
import '../../core/db/temp/temp_pairing_pin.dart';
import '../../core/db/temp/temp_schema.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import 'sync_errors.dart';

/// `local_settings` milik perangkat hasil pairing.
const String kCwDeviceIdSetting = 'device_id';
const String kCwPairingSecretSetting = 'pairing_secret';
const String kCwSignPublicKeySetting = 'sign_public_key';
const String kCwOwnerSignPublicKeySetting = 'owner_sign_public_key';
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
  required String pairingPin,
  required DeviceSigningKeyStore store,
  required String appVersion,
  Clock? clock,
  UuidV7Generator? ids,
  PinService pinService = const PinService(),
}) async {
  final effectiveClock = clock ?? Clock();
  final pairedAt = formatUtcIso8601(effectiveClock.nowUtc());
  final invitation = decodePairingInvitation(invitationBytes);
  await _requireInvitationPin(
    invitation,
    pairingPin,
    pinService: pinService,
    nowUtc: effectiveClock.nowUtc(),
  );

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
    final ownerSignPublicKeyHex = invitation.ownerSignPublicKeyHex;
    if (ownerSignPublicKeyHex != null) {
      writeTemporarySetting(
        db,
        key: kCwOwnerSignPublicKeySetting,
        value: ownerSignPublicKeyHex,
        updatedAt: pairedAt,
      );
    } else {
      // Undangan lama tanpa kunci O&A tidak boleh membiarkan kunci lama
      // tertinggal; paket katalog baru ditandatangani kunci O&A yang belum
      // dikenal perangkat ini.
      deleteTemporarySetting(db, key: kCwOwnerSignPublicKeySetting);
    }
    writeTemporarySetting(
      db,
      key: kCwPairedAtSetting,
      value: pairedAt,
      updatedAt: pairedAt,
    );
    writeTemporarySetting(
      db,
      key: kCwSessionTimeoutSetting,
      value: '${invitation.sessionTimeoutMinutes}',
      updatedAt: pairedAt,
    );
    final storeTimezone = invitation.storeTimezone;
    if (storeTimezone != null) {
      writeTemporarySetting(
        db,
        key: 'store_timezone',
        value: storeTimezone,
        updatedAt: pairedAt,
      );
    }
    writeCwPairingPin(
      db,
      salt: invitation.pairingPinSalt,
      hash: invitation.pairingPinHash,
      iterations: invitation.pairingPinIterations,
      updatedAt: pairedAt,
    );
    seedTemporaryStaff(
      db,
      staff: [
        for (final member in invitation.staff)
          TemporaryStaffSeed(
            id: member.id,
            name: member.name,
            role: member.role,
          ),
      ],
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

/// Kunci publik Ed25519 instalasi `O&A` dari undangan yang diimpor.
///
/// `null` bila berkas belum dipasangkan atau undangan lama tidak membawa
/// kunci ini; paket katalog balik tidak bisa diverifikasi dalam keadaan itu.
String? readCwOwnerSignPublicKeyHex(Database db) =>
    readTemporarySetting(db, kCwOwnerSignPublicKeySetting);

/// Menghapus identitas pairing dari berkas temp tanpa menyentuh staf lokal.
///
/// Dipakai saat kunci tanda tangan perangkat sudah tidak ada: berkas yang
/// mengaku terpasang tanpa seed akan menandatangani amplop dengan kunci baru
/// dan ditolak `O&A`, jadi lebih jujur kembali ke layar pasang. `allowed_role`
/// dan `local_staff` tetap disimpan.
void clearCwPairingIdentity(Database db) {
  for (final key in <String>[
    kCwDeviceIdSetting,
    kCwPairingSecretSetting,
    kCwSignPublicKeySetting,
    kCwOwnerSignPublicKeySetting,
    kCwPairedAtSetting,
    'device_code',
    'warehouse_id',
  ]) {
    deleteTemporarySetting(db, key: key);
  }
}

/// Mengekspor ulang berkas balasan `PSRPAIR2` dari identitas tersimpan.
///
/// Dijaga PIN pairing (verifier `local_settings`) supaya berkas balasan tidak
/// bisa dibuat orang yang hanya memegang perangkat tanpa PIN dari Admin.
Future<Uint8List> exportCwPairingResponse({
  required Database db,
  required DeviceSigningKeyStore store,
  required String appVersion,
  required String pairingPin,
  Clock? clock,
  PinService pinService = const PinService(),
}) async {
  final effectiveClock = clock ?? Clock();
  final verified = await verifyCwPairingPin(
    db,
    pin: pairingPin,
    pinService: pinService,
    nowUtc: effectiveClock.nowUtc(),
  );
  if (verified == null) {
    throw const SyncValidationException(
      'Berkas ini belum punya PIN pairing. Pasangkan ulang perangkat dengan '
      'kode baru dari Menu Audit.',
    );
  }
  if (!verified) {
    throw const SyncValidationException(
      'PIN pairing salah. Minta Admin membuat PIN baru lewat ekspor ulang.',
    );
  }
  final identity = readCwDeviceIdentity(db);
  final secretHex = readCwPairingSecretHex(db);
  if (identity == null || secretHex == null) {
    throw const SyncValidationException('Berkas temp belum dipasangkan.');
  }
  final key = await readDeviceSigningKey(store);
  if (key == null) {
    throw const SyncValidationException(
      'Kunci perangkat tidak ada di penyimpanan aman perangkat ini.',
    );
  }
  try {
    return await encodePairingResponseForIdentity(
      deviceId: identity.deviceId,
      deviceCode: identity.deviceCode,
      allowedRole: identity.allowedRole,
      pairingSecret: hexToBytes(secretHex),
      signPublicKeyHex: key.publicKeyHex,
      respondedAt: formatUtcIso8601(effectiveClock.nowUtc()),
      appVersion: appVersion,
    );
  } finally {
    key.destroy();
  }
}

/// Memeriksa PIN pairing undangan sebelum seed/pengaturan lokal ditulis.
Future<void> _requireInvitationPin(
  DevicePairingInvitation invitation,
  String pin, {
  required PinService pinService,
  required DateTime nowUtc,
}) async {
  if (!pinService.isValidPinFormat(pin)) {
    throw const SyncValidationException('PIN pairing harus 4-6 digit angka.');
  }
  final matches = await pinService.verifyPin(
    pin: pin,
    record: PinRecord(
      salt: invitation.pairingPinSalt,
      hash: invitation.pairingPinHash,
    ),
    now: nowUtc,
    iterations: invitation.pairingPinIterations,
  );
  if (!matches) {
    throw const SyncValidationException(
      'PIN pairing salah. Minta Admin membuat PIN/undangan baru.',
    );
  }
}

