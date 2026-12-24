/// Verifier "PIN pairing" berkas temp `C&W`.
///
/// PIN pairing dibuat Admin/Pemilik saat undangan diterbitkan dan dipakai
/// perangkat untuk mengimpor undangan serta mengekspor balasan. Ia **berbeda**
/// dari PIN pribadi login staf; berkas temp menyimpan hanya hash + salt
/// verifier (PBKDF2 cepat [kCwPinPbkdf2Iterations], ADR `0006` §10).
library;

import 'package:sqlite3/sqlite3.dart';

import '../../crypto/hex_codec.dart';
import '../../crypto/kdf.dart';
import '../../crypto/pin_service.dart';
import 'temp_database.dart';

/// Key `local_settings` untuk salt/hash/iterasi verifier PIN pairing.
const String kCwPairingPinSaltSetting = 'pairing_pin_salt';
const String kCwPairingPinHashSetting = 'pairing_pin_hash';
const String kCwPairingPinIterationsSetting = 'pairing_pin_iterations';

/// Key `local_settings` untuk batas sesi `C&W` (menit).
const String kCwSessionTimeoutSetting = 'cw_session_timeout_minutes';

/// True bila berkas temp punya verifier PIN pairing.
bool hasCwPairingPin(Database db) {
  final salt = readTemporarySetting(db, kCwPairingPinSaltSetting);
  final hash = readTemporarySetting(db, kCwPairingPinHashSetting);
  return salt != null && salt.isNotEmpty && hash != null && hash.isNotEmpty;
}

/// Menyimpan verifier PIN pairing ke `local_settings`.
void writeCwPairingPin(
  Database db, {
  required List<int> salt,
  required List<int> hash,
  required int iterations,
  required String updatedAt,
}) {
  writeTemporarySetting(
    db,
    key: kCwPairingPinSaltSetting,
    value: bytesToHex(salt),
    updatedAt: updatedAt,
  );
  writeTemporarySetting(
    db,
    key: kCwPairingPinHashSetting,
    value: bytesToHex(hash),
    updatedAt: updatedAt,
  );
  writeTemporarySetting(
    db,
    key: kCwPairingPinIterationsSetting,
    value: '$iterations',
    updatedAt: updatedAt,
  );
}

/// Memverifikasi [pin] terhadap verifier PIN pairing.
///
/// `null` berarti berkas belum punya verifier (dipasangkan sebelum PIN pairing
/// ada); pemanggil memutuskan apakah itu diterima atau harus pasang ulang.
Future<bool?> verifyCwPairingPin(
  Database db, {
  required String pin,
  PinService pinService = const PinService(),
  DateTime? nowUtc,
}) async {
  final saltText = readTemporarySetting(db, kCwPairingPinSaltSetting);
  final hashText = readTemporarySetting(db, kCwPairingPinHashSetting);
  if (saltText == null ||
      saltText.isEmpty ||
      hashText == null ||
      hashText.isEmpty) {
    return null;
  }
  final iterationsText = readTemporarySetting(
    db,
    kCwPairingPinIterationsSetting,
  );
  final iterations =
      int.tryParse(iterationsText ?? '') ?? kCwPinPbkdf2Iterations;
  if (iterations < 1) {
    return null;
  }
  final record = PinRecord(
    salt: hexToBytes(saltText),
    hash: hexToBytes(hashText),
  );
  return pinService.verifyPin(
    pin: pin,
    record: record,
    now: (nowUtc ?? DateTime.now()).toUtc(),
    iterations: iterations,
  );
}
