/// Penyimpanan seed tanda tangan instalasi `O&A` lewat
/// `flutter_secure_storage` (ADR `0006` §2/§7).
///
/// Seed 32 byte adalah kunci privat Ed25519 identitas instalasi `O&A`. Entri
/// hanya ditulis di perangkat `O&A` saat undangan/paket katalog pertama dibuat
/// dan dibaca saat menyegel paket katalog balik. DB Utama tidak menyimpan seed;
/// perangkat `C&W` hanya menerima kunci publiknya lewat undangan `PSRPAIR1`.
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/crypto/device_signing.dart';
import '../../core/crypto/hex_codec.dart';
import '../../core/crypto/signing_key_store.dart';

/// Nama entri seed tanda tangan instalasi `O&A` di penyimpanan aman sistem.
const String kOwnerSigningSeedKey = 'posarus.owner.signing.seed.v1';

/// Penyimpanan seed tanda tangan instalasi `O&A` berbasis platform.
class FlutterSecureStorageOwnerSigningStore implements DeviceSigningKeyStore {
  FlutterSecureStorageOwnerSigningStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> readSeedHex() async {
    final String? value;
    try {
      value = await _storage.read(key: kOwnerSigningSeedKey);
    } on Object {
      throw const DeviceSigningStoreException(
        'Penyimpanan aman gagal membaca kunci tanda tangan O&A.',
      );
    }
    if (value == null) {
      return null;
    }
    if (value.length != kDeviceSeedLengthBytes * 2 || !_hexPattern.hasMatch(value)) {
      throw const DeviceSigningStoreException('Kunci tanda tangan O&A rusak.');
    }
    return value;
  }

  @override
  Future<void> writeSeed(List<int> seed) async {
    if (seed.length != kDeviceSeedLengthBytes) {
      throw const DeviceSigningStoreException('Seed O&A harus 32 byte.');
    }
    try {
      await _storage.write(key: kOwnerSigningSeedKey, value: bytesToHex(seed));
    } on Object {
      throw const DeviceSigningStoreException(
        'Penyimpanan aman gagal menyimpan kunci tanda tangan O&A.',
      );
    }
  }

  @override
  Future<void> clear() async {
    try {
      await _storage.delete(key: kOwnerSigningSeedKey);
    } on Object {
      // Best effort: entri yang gagal dihapus akan ditimpa saat kunci dibuat
      // ulang. Tidak ada jalur produksi yang menghapus kunci identitas O&A.
    }
  }
}

final RegExp _hexPattern = RegExp(r'^[0-9a-f]+$');
