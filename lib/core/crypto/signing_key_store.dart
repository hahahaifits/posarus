/// Abstraksi penyimpanan seed tanda tangan perangkat `C&W`.
///
/// Seed 32 byte adalah kunci privat Ed25519 perangkat dan **tidak pernah**
/// ditulis ke DB Utama, DB temp, log, atau berkas cadangan. Di Android seed
/// dibungkus Keystore; di Windows/desktop dibungkus penyimpanan aman sistem.
/// Lapisan `core/crypto/` hanya mendefinisikan antarmuka; adapter platform
/// berada di `lib/domain/services/`.
library;

import 'dart:typed_data';

import '../errors.dart';
import 'device_signing.dart';
import 'hex_codec.dart';

/// Kesalahan penyimpanan seed tanda tangan perangkat.
class DeviceSigningStoreException extends CoreException {
  const DeviceSigningStoreException(super.message);
}

/// Penyimpanan seed tanda tangan perangkat.
abstract interface class DeviceSigningKeyStore {
  /// Seed hex 64 karakter, atau `null` bila perangkat belum dipasangkan.
  Future<String?> readSeedHex();

  /// Menyimpan seed 32 byte; menolak panjang lain.
  Future<void> writeSeed(List<int> seed);

  /// Menghapus seed; perangkat wajib dipasangkan ulang.
  Future<void> clear();
}

/// Penolong: membaca [DeviceSigningKey] dari [store] atau `null`.
Future<DeviceSigningKey?> readDeviceSigningKey(
  DeviceSigningKeyStore store,
) async {
  final hex = await store.readSeedHex();
  if (hex == null) {
    return null;
  }
  if (hex.length != kDeviceSeedLengthBytes * 2) {
    throw const DeviceSigningStoreException('Seed perangkat rusak.');
  }
  return DeviceSigningKey.fromSeed(hexToBytes(hex));
}

/// Penolong: menulis seed [key] ke [store] tanpa membocorkan hex ke log.
Future<void> writeDeviceSigningKey(
  DeviceSigningKeyStore store,
  DeviceSigningKey key,
) => store.writeSeed(Uint8List.fromList(hexToBytes(key.seedHex)));
