/// Penyimpanan seed tanda tangan perangkat `C&W` lewat
/// `flutter_secure_storage` (ADR `0006` §2).
///
/// Seed 32 byte adalah kunci privat Ed25519. Entri hanya ditulis di perangkat
/// saat pairing dan dibaca saat menyegel amplop; DB Utama hanya mengenal kunci
/// publik. Kesalahan plugin diterjemahkan menjadi pesan Indonesia tanpa
/// membocorkan seed.
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/crypto/device_signing.dart';
import '../../core/crypto/hex_codec.dart';
import '../../core/crypto/signing_key_store.dart';

/// Nama entri seed tanda tangan perangkat di penyimpanan aman sistem.
const String kDeviceSigningSeedKey = 'posarus.device.signing.seed.v1';

/// Penyimpanan seed tanda tangan perangkat berbasis platform.
class FlutterSecureStorageDeviceSigningStore implements DeviceSigningKeyStore {
  FlutterSecureStorageDeviceSigningStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> readSeedHex() async {
    final String? value;
    try {
      value = await _storage.read(key: kDeviceSigningSeedKey);
    } on Object {
      throw const DeviceSigningStoreException(
        'Penyimpanan aman perangkat gagal membaca kunci tanda tangan.',
      );
    }
    if (value == null) {
      return null;
    }
    if (value.length != kDeviceSeedLengthBytes * 2 ||
        !_hexPattern.hasMatch(value)) {
      throw const DeviceSigningStoreException('Kunci tanda tangan perangkat rusak.');
    }
    return value;
  }

  @override
  Future<void> writeSeed(List<int> seed) async {
    if (seed.length != kDeviceSeedLengthBytes) {
      throw const DeviceSigningStoreException('Seed perangkat harus 32 byte.');
    }
    try {
      await _storage.write(key: kDeviceSigningSeedKey, value: bytesToHex(seed));
    } on Object {
      throw const DeviceSigningStoreException(
        'Penyimpanan aman perangkat gagal menyimpan kunci tanda tangan.',
      );
    }
  }

  @override
  Future<void> clear() async {
    try {
      await _storage.delete(key: kDeviceSigningSeedKey);
    } on Object {
      // Best effort: entri yang gagal dihapus akan ditimpa pairing berikutnya.
    }
  }
}

final RegExp _hexPattern = RegExp(r'^[0-9a-f]+$');
