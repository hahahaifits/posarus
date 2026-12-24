/// Abstraksi penyimpanan kunci harian per-perangkat ("Buka Cepat").
///
/// Lapisan ini murni Dart: tidak mengimpor UI, DB, maupun plugin platform.
/// Implementasi nyata (Android Keystore lewat `flutter_secure_storage`) berada
/// di `lib/domain/services/` agar `core/crypto/` tetap bebas plugin.
///
/// Entri vault **tidak** disimpan di `auth_meta.json` dan tidak ikut paket
/// backup `.enc`. Setiap entri diikat ke fingerprint isi `auth_meta.json`,
/// sehingga ganti kata sandi admin, setup toko baru, atau restore cadangan
/// membuat entri lama otomatis tidak cocok.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../errors.dart';

/// Kunci penyimpanan aman untuk status opt-in eksplisit pengguna.
const String kDeviceVaultEnabledKey = 'posarus.device_vault.enabled.v1';

/// Kunci penyimpanan aman untuk entri DEK per-instalasi.
const String kDeviceVaultEntryKey = 'posarus.device_vault.entry.v1';

/// Kunci metadata non-rahasia untuk fingerprint `auth_meta.json` yang sedang
/// diikat oleh entri DEK.
///
/// Disimpan di namespace metadata (tanpa biometrik) agar login kata sandi dapat
/// memutuskan apakah entri lama masih cocok **tanpa** membuka entri (yang akan
/// memunculkan prompt biometrik). Nilainya hanya SHA-256 isi `auth_meta.json`,
/// bukan DEK dan bukan rahasia toko.
const String kDeviceVaultBindingKey = 'posarus.device_vault.binding.v1';

/// Versi format entri vault.
const int kDeviceVaultRecordVersion = 1;

/// Kesalahan penyimpanan aman perangkat.
///
/// Pesan tidak pernah memuat DEK, isi entri, atau pesan exception mentah dari
/// plugin.
class DeviceVaultException extends CoreException {
  const DeviceVaultException(super.message);
}

/// Vault tidak tersedia karena alasan yang aman ditampilkan ke pengguna.
///
/// [unavailableCode] selalu salah satu nilai [DeviceVaultUnavailableCode],
/// sehingga UI dapat menjelaskan penyebab tanpa pernah menampilkan pesan
/// exception mentah.
class DeviceVaultUnavailableException extends DeviceVaultException {
  const DeviceVaultUnavailableException(
    super.message, {
    required this.unavailableCode,
  });

  /// Kode alasan aman (allowlist), bukan pesan plugin.
  final String unavailableCode;
}

/// Kode alasan aman (allowlist) mengapa "Buka Cepat" tidak tersedia.
///
/// Nilai ini non-rahasia dan boleh ditampilkan sebagai baris `Kode: <kode>`.
/// Tidak pernah memuat pesan exception mentah, path Keystore, atau data toko.
abstract final class DeviceVaultUnavailableCode {
  /// Platform ini bukan Android (Windows/desktop/host tes).
  static const String platform = 'platform';

  /// Plugin `flutter_secure_storage` tidak terdaftar di perangkat/runner.
  static const String pluginMissing = 'plugin_missing';

  /// Izin biometrik ditolak sistem (mis. `USE_BIOMETRIC` belum dideklarasikan).
  static const String permission = 'permission';

  /// Perangkat belum punya kunci layar (PIN/pola/sandi).
  static const String noDeviceLock = 'no_device_lock';

  /// Belum ada sidik jari/wajah terdaftar untuk `BiometricPrompt`.
  static const String noEnrollment = 'no_enrollment';

  /// Perangkat tidak punya sensor biometrik.
  static const String noHardware = 'no_hardware';

  /// Sensor biometrik sedang tidak bisa dipakai.
  static const String hwUnavailable = 'hw_unavailable';

  /// Kunci Keystore sudah tidak berlaku (mis. sidik jari baru didaftarkan).
  static const String keystoreInvalidated = 'keystore_invalidated';

  /// Penyebab tidak dikenali; tidak ada detail mentah yang ditampilkan.
  static const String unknown = 'unknown';

  /// Seluruh nilai yang boleh ditampilkan di UI.
  static const Set<String> all = <String>{
    platform,
    pluginMissing,
    permission,
    noDeviceLock,
    noEnrollment,
    noHardware,
    hwUnavailable,
    keystoreInvalidated,
    unknown,
  };

  /// Memetakan nilai sembarang ke salah satu nilai allowlist di atas.
  static String normalized(String? code) =>
      code != null && all.contains(code) ? code : unknown;
}

/// Hasil probe kesiapan "Buka Cepat" tanpa membuka data rahasia.
final class DeviceVaultProbe {
  const DeviceVaultProbe({required this.available, this.unavailableCode});

  /// Buka Cepat siap dipakai di perangkat ini.
  const DeviceVaultProbe.available() : available = true, unavailableCode = null;

  /// Buka Cepat tidak tersedia karena [unavailableCode] (allowlist).
  const DeviceVaultProbe.unavailable(String this.unavailableCode)
    : available = false;

  /// True bila biometrik/kunci layar siap dipakai.
  final bool available;

  /// Kode alasan aman bila [available] false; null bila tersedia.
  final String? unavailableCode;
}

/// Prompt biometrik/kunci layar dibatalkan pengguna.
///
/// Bukan kerusakan vault: entri tidak boleh dihapus dan UI tidak menampilkan
/// galat merah.
class DeviceVaultCancelledException extends DeviceVaultException {
  const DeviceVaultCancelledException(super.message);
}

/// Satu entri vault: DEK 32 byte yang dibungkus Keystore + pengikat fingerprint.
final class DeviceVaultRecord {
  DeviceVaultRecord({required this.binding, required List<int> dek})
    : dek = Uint8List.fromList(dek) {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(binding)) {
      throw const DeviceVaultException('Pengikat vault tidak valid.');
    }
    if (this.dek.length != 32) {
      throw const DeviceVaultException('Panjang kunci vault tidak valid.');
    }
  }

  /// Fingerprint `auth_meta.json` saat entri dibuat.
  final String binding;

  /// DEK 32 byte (hanya ada di memori, dibungkus Keystore saat disimpan).
  final Uint8List dek;

  /// Membaca entri dari JSON yang tersimpan di secure storage.
  factory DeviceVaultRecord.fromJsonString(String source) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      throw const DeviceVaultException('Format entri vault tidak valid.');
    }
    if (decoded is! Map) {
      throw const DeviceVaultException('Format entri vault tidak valid.');
    }
    final json = Map<String, Object?>.from(decoded);
    if (json['version'] != kDeviceVaultRecordVersion) {
      throw const DeviceVaultException('Versi entri vault tidak didukung.');
    }
    final binding = json['binding'];
    final dek = json['dek'];
    if (binding is! String || dek is! String) {
      throw const DeviceVaultException('Isi entri vault tidak lengkap.');
    }
    final Uint8List bytes;
    try {
      bytes = base64Decode(dek);
    } on FormatException {
      throw const DeviceVaultException('Kunci vault bukan base64 yang valid.');
    }
    try {
      return DeviceVaultRecord(binding: binding, dek: bytes);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  /// Mengubah entri menjadi JSON untuk secure storage.
  String toJsonString() => jsonEncode(<String, Object?>{
    'version': kDeviceVaultRecordVersion,
    'binding': binding,
    'dek': base64Encode(dek),
  });

  /// Menghapus isi buffer DEK dari memori.
  void dispose() {
    dek.fillRange(0, dek.length, 0);
  }
}

/// Penyimpanan kunci harian per-perangkat yang mudah di-fake untuk tes.
abstract interface class DeviceKeyVault {
  /// True bila platform ini punya penyimpanan aman yang didukung.
  Future<bool> isSupported();

  /// Memeriksa kesiapan Buka Cepat tanpa membuka data rahasia.
  ///
  /// Kegagalan plugin tidak boleh dilempar sebagai pesan mentah: kembalikan
  /// [DeviceVaultProbe] dengan kode [DeviceVaultUnavailableCode] yang aman.
  Future<DeviceVaultProbe> probe();

  /// True bila pengguna sudah memilih "Buka Cepat" secara eksplisit.
  Future<bool> isOptedIn();

  /// Menyimpan status opt-in eksplisit.
  Future<void> setOptedIn(bool value);

  /// True bila ada entri DEK tersimpan.
  Future<bool> hasEntry();

  /// Fingerprint pengikat entri yang tersimpan, atau `null` bila tidak ada.
  ///
  /// Dibaca dari metadata non-rahasia sehingga tidak memunculkan prompt
  /// biometrik. Dipakai untuk melewati penulisan ulang DEK saat login kata
  /// sandi bila entri lama masih terikat ke `auth_meta.json` yang sama.
  Future<String?> storedBinding();

  /// Menyimpan [dek] yang diikat ke [binding].
  Future<void> store({required String binding, required List<int> dek});

  /// Membaca entri; null bila belum ada.
  ///
  /// Wajib melempar [DeviceVaultException] bila secure storage gagal dibuka
  /// atau isi entri rusak, agar pemanggil menghapus entri dan kembali ke login
  /// kata sandi admin.
  Future<DeviceVaultRecord?> read();

  /// Menghapus entri DEK dengan aman (best effort).
  ///
  /// Status opt-in eksplisit **tidak** diubah oleh operasi ini; pemanggil yang
  /// ingin mematikan Buka Cepat wajib memanggil [setOptedIn] secara terpisah.
  Future<void> clear();
}

/// Implementasi untuk platform tanpa secure storage yang didukung.
///
/// Windows/desktop dan host tes memakai ini: semua operasi aman dan alur
/// password admin tetap normal.
class DisabledDeviceKeyVault implements DeviceKeyVault {
  const DisabledDeviceKeyVault();

  @override
  Future<bool> isSupported() async => false;

  @override
  Future<DeviceVaultProbe> probe() async =>
      const DeviceVaultProbe.unavailable(DeviceVaultUnavailableCode.platform);

  @override
  Future<bool> isOptedIn() async => false;

  @override
  Future<void> setOptedIn(bool value) async {}

  @override
  Future<bool> hasEntry() async => false;

  @override
  Future<String?> storedBinding() async => null;

  @override
  Future<void> store({required String binding, required List<int> dek}) async {
    throw const DeviceVaultException(
      'Buka Cepat tidak tersedia di perangkat ini.',
    );
  }

  @override
  Future<DeviceVaultRecord?> read() async => null;

  @override
  Future<void> clear() async {}
}

/// Fingerprint SHA-256 isi `auth_meta.json` untuk mengikat entri vault.
///
/// Bila berkas tidak ada, fingerprint tidak dapat dibuat dan pemanggil wajib
/// memperlakukan vault sebagai tidak tersedia.
Future<String> deviceVaultBindingForAuthMeta(String authMetaPath) async {
  final file = File(authMetaPath);
  if (!await file.exists()) {
    throw const DeviceVaultException('Data kunci toko tidak ditemukan.');
  }
  final bytes = await file.readAsBytes();
  final digest = await Sha256().hash(bytes);
  return digest.bytes
      .map((value) => value.toRadixString(16).padLeft(2, '0'))
      .join();
}
