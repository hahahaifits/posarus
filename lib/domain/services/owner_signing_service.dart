/// Identitas tanda tangan instalasi `O&A` (ADR `0006` §2/§7).
///
/// Satu kunci Ed25519 dibuat sekali per instalasi `O&A`. Kunci publiknya ikut
/// undangan `PSRPAIR1`, disimpan perangkat `C&W`, lalu dipakai memverifikasi
/// paket katalog balik yang ditandatangani instalasi `O&A`. Seed privat hanya
/// hidup di penyimpanan aman perangkat; modul ini tidak menulisnya ke DB,
/// berkas cadangan, atau log.
///
/// **Rotasi terencana:** restore/hapus instalasi membuat kunci baru, sehingga
/// setiap perangkat `C&W` wajib dipasangkan ulang. Undangan lama yang dibawa
/// sebelum kunci baru dibuat tetap bisa dipakai memasangkan perangkat, tetapi
/// paket katalog berikutnya ditandatangani kunci baru dan ditolak perangkat
/// sampai ia menerima undangan baru.
library;

import '../../core/crypto/device_signing.dart';
import '../../core/crypto/signing_key_store.dart';
import 'flutter_secure_storage_owner_signing_store.dart';

/// Kunci publik + sidik jari identitas tanda tangan instalasi `O&A`.
final class OwnerSigningIdentity {
  const OwnerSigningIdentity({
    required this.publicKeyHex,
    required this.fingerprint,
  });

  /// Kunci publik Ed25519 32 byte sebagai hex 64 karakter huruf kecil.
  final String publicKeyHex;

  /// Sidik jari SHA-256 untuk verifikasi manual (`abcd-ef01-...`).
  final String fingerprint;
}

/// Layanan identitas tanda tangan instalasi `O&A`.
class OwnerSigningService {
  OwnerSigningService({DeviceSigningKeyStore? store})
      : store = store ?? FlutterSecureStorageOwnerSigningStore();

  /// Penyimpanan seed; dapat diinjeksi di tes dengan penyimpanan memori.
  final DeviceSigningKeyStore store;

  /// Membaca identitas; membuat kunci baru bila instalasi belum punya kunci.
  Future<OwnerSigningIdentity> ensureIdentity() => ensureOwnerSigningIdentity(store);

  /// Membaca/membuat kunci tanda tangan; pemanggil wajib [DeviceSigningKey.destroy].
  Future<DeviceSigningKey> ensureKey() => ensureOwnerSigningKey(store);

  /// Membaca identitas tanpa membuat kunci baru; `null` bila belum ada.
  Future<OwnerSigningIdentity?> existingIdentity() => readOwnerSigningIdentity(store);
}

/// Membaca kunci tanda tangan `O&A`, atau membuatnya sekali bila belum ada.
///
/// Pemanggil wajib memanggil [DeviceSigningKey.destroy] setelah selesai.
Future<DeviceSigningKey> ensureOwnerSigningKey(
  DeviceSigningKeyStore store,
) async {
  final existing = await readDeviceSigningKey(store);
  if (existing != null) {
    return existing;
  }
  final key = await DeviceSigningKey.generate();
  try {
    await writeDeviceSigningKey(store, key);
    return key;
  } on Object {
    key.destroy();
    rethrow;
  }
}

/// Membaca kunci tanda tangan `O&A`, atau membuatnya sekali bila belum ada.
Future<OwnerSigningIdentity> ensureOwnerSigningIdentity(
  DeviceSigningKeyStore store,
) async {
  final key = await ensureOwnerSigningKey(store);
  try {
    return await _identity(key);
  } finally {
    key.destroy();
  }
}

/// Membaca identitas tanda tangan `O&A` tanpa membuat kunci baru.
Future<OwnerSigningIdentity?> readOwnerSigningIdentity(
  DeviceSigningKeyStore store,
) async {
  final key = await readDeviceSigningKey(store);
  if (key == null) {
    return null;
  }
  try {
    return await _identity(key);
  } finally {
    key.destroy();
  }
}

Future<OwnerSigningIdentity> _identity(DeviceSigningKey key) async {
  final publicKeyHex = key.publicKeyHex;
  return OwnerSigningIdentity(
    publicKeyHex: publicKeyHex,
    fingerprint: await devicePublicKeyFingerprint(publicKeyHex),
  );
}
