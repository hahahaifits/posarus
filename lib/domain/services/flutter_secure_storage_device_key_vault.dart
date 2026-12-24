/// Implementasi [DeviceKeyVault] berbasis `flutter_secure_storage`.
///
/// Di Android, entri DEK dibungkus kunci Android Keystore yang mewajibkan
/// autentikasi biometrik/kunci layar asli (`AndroidOptions.biometric` dengan
/// `enforceBiometrics` + `requireBiometricsPerOperation`). Plugin memakai
/// `BiometricPrompt` sistem sehingga setiap baca/tulis entri meminta sidik jari
/// atau kunci layar perangkat. Karena itu `AndroidManifest.xml` wajib memuat
/// `android.permission.USE_BIOMETRIC`.
///
/// Probe kesiapan ([probe]) sengaja memakai opsi metadata non-enforcing: plugin
/// menjalankan `initialize()` sebelum setiap metode, sehingga opsi biometrik
/// penuh akan membuat kunci Keystore/gagal karena izin sebelum nilai probe
/// dibaca (tombol Buka Cepat tampak abu-abu di perangkat fisik).
///
/// Di platform lain (Windows/desktop dan host tes) implementasi ini sengaja
/// **tidak aktif** sesuai lingkup "Buka Cepat" Android; alur kata sandi admin
/// tetap berjalan seperti biasa.
///
/// Tidak ada pesan exception mentah, isi entri, maupun DEK yang dicetak.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/crypto/device_key_vault.dart';

/// Namespace terisolasi untuk entri DEK berbiometrik.
///
/// Dengan namespace sendiri, `resetOnError` milik plugin (yang dapat menghapus
/// seluruh isi namespace saat kunci rusak) tidak pernah menyentuh data lain.
const String kDeviceVaultNamespace = 'posarus_device_vault_v1';

/// Namespace terpisah untuk status opt-in non-rahasia agar pemeriksaan status
/// tidak memunculkan prompt biometrik.
const String kDeviceVaultMetadataNamespace = 'posarus_device_vault_meta_v1';

/// Penanda non-rahasia bahwa entri DEK memang pernah ditulis oleh versi ini.
///
/// Disimpan di namespace metadata (tanpa biometrik). `clear()` hanya menyentuh
/// namespace biometrik bila penanda ini ada, sehingga instalasi/upgrade yang
/// tidak punya penanda tidak memicu `initialize()` namespace biometrik beserta
/// relokasi kunci yang bisa memunculkan `BiometricPrompt` saat setup toko.
const String kDeviceVaultPresenceKey = 'posarus.device_vault.present.v1';

/// Opsi Android untuk entri DEK: wajib autentikasi Keystore tiap operasi.
const AndroidOptions kDeviceVaultAndroidOptions = AndroidOptions.biometric(
  resetOnError: true,
  enforceBiometrics: true,
  requireBiometricsPerOperation: true,
  requireBiometricConfirmation: true,
  biometricType: AndroidBiometricType.biometricOrDeviceCredential,
  storageNamespace: kDeviceVaultNamespace,
  biometricPromptTitle: 'Buka Cepat Posarus',
  biometricPromptSubtitle:
      'Gunakan sidik jari atau kunci layar untuk membuka data toko',
  biometricPromptNegativeButton: 'Batal',
);

/// Opsi Android untuk status opt-in (non-rahasia, tanpa prompt).
const AndroidOptions kDeviceVaultMetadataAndroidOptions = AndroidOptions(
  storageNamespace: kDeviceVaultMetadataNamespace,
);

/// Opsi Android khusus **memeriksa/menghapus** entri lama.
///
/// Nilainya **identik** dengan [kDeviceVaultAndroidOptions], termasuk
/// `enforceBiometrics` dan `requireBiometricsPerOperation` penuh. Plugin
/// 11.2.0 menyimpan satu instance `FlutterSecureStorage` per
/// namespace+key-prefix, lalu `initialize()` **early-return** setelah instance
/// itu punya `preferences != null` dan tidak pernah memperbarui `config`-nya.
/// Artinya opsi dari operasi pertama pada namespace itu menang untuk seluruh
/// proses. Bila `clear()` memakai `enforceBiometrics: false`, `store()`/`read()`
/// berikutnya ikut melemah. Karena `containsKey()`/`delete()` hanya membaca
/// daftar kunci SharedPreferences (tidak mendekripsi nilai), opsi penuh tetap
/// **tidak** memunculkan `BiometricPrompt` di sini. Penjaga penanda presence
/// menjaga instalasi baru agar namespace biometrik tidak disentuh sama sekali.
const AndroidOptions kDeviceVaultClearAndroidOptions = AndroidOptions.biometric(
  resetOnError: true,
  enforceBiometrics: true,
  requireBiometricsPerOperation: true,
  requireBiometricConfirmation: true,
  biometricType: AndroidBiometricType.biometricOrDeviceCredential,
  storageNamespace: kDeviceVaultNamespace,
  biometricPromptTitle: 'Buka Cepat Posarus',
  biometricPromptSubtitle:
      'Gunakan sidik jari atau kunci layar untuk membuka data toko',
  biometricPromptNegativeButton: 'Batal',
);

/// Channel resmi plugin `flutter_secure_storage` untuk memeriksa kesiapan
/// biometrik/kunci layar perangkat sebelum menawarkan Buka Cepat.
const MethodChannel _pluginChannel = MethodChannel(
  'plugins.it_nomads.com/flutter_secure_storage',
);

/// Verifikasi plugin `flutter_secure_storage` 11.2.0
/// (`FlutterSecureStoragePlugin.MethodRunner`):
///
/// - `isBiometricAvailable` **dan** `isDeviceSecure` sama-sama diekspos sebagai
///   `case` method channel, jadi keduanya aman dipanggil.
/// - Semua metode (termasuk `containsKey`/`hasEntry`) menjalankan
///   `secureStorage.initialize(config, ...)` lebih dulu. Karena itu probe wajib
///   memakai opsi metadata non-enforcing: `initialize()` dengan
///   `enforceBiometrics` + `requireBiometricsPerOperation` membuat kunci
///   Keystore berbiometrik dan gagal (mis. `SecurityException` /
///   `USE_BIOMETRIC` ditolak) sebelum nilai probe sempat dibaca.
String deviceVaultUnavailableCodeFor(Object error) {
  if (error is MissingPluginException) {
    return DeviceVaultUnavailableCode.pluginMissing;
  }
  if (error is! PlatformException) {
    return DeviceVaultUnavailableCode.unknown;
  }
  // Hanya substring dari kode/pesan yang dibaca; pesan mentah tidak pernah
  // diteruskan ke UI maupun log.
  final text = '${error.code} ${error.message ?? ''}'.toLowerCase();
  bool hasAny(List<String> needles) => needles.any(text.contains);

  if (hasAny(<String>['use_biometric', 'securityexception', 'permission'])) {
    return DeviceVaultUnavailableCode.permission;
  }
  if (hasAny(<String>[
    'no fingerprint or face enrolled',
    'none_enrolled',
    'not enrolled',
    'no biometrics enrolled',
  ])) {
    return DeviceVaultUnavailableCode.noEnrollment;
  }
  if (hasAny(<String>[
    'no pin',
    'no pattern',
    'no password',
    'no screen lock',
    'no device lock',
    'not secure',
  ])) {
    return DeviceVaultUnavailableCode.noDeviceLock;
  }
  if (hasAny(<String>['no biometric hardware', 'no_hardware', 'no hardware'])) {
    return DeviceVaultUnavailableCode.noHardware;
  }
  if (hasAny(<String>['temporarily unavailable', 'hw_unavailable'])) {
    return DeviceVaultUnavailableCode.hwUnavailable;
  }
  if (hasAny(<String>[
    'keypermanentlyinvalidated',
    'key permanently invalidated',
    'invalidkeyexception',
  ])) {
    return DeviceVaultUnavailableCode.keystoreInvalidated;
  }
  if (text.contains('biometric_unavailable')) {
    return DeviceVaultUnavailableCode.noDeviceLock;
  }
  return DeviceVaultUnavailableCode.unknown;
}

/// Vault Android Keystore lewat `flutter_secure_storage`.
class FlutterSecureStorageDeviceKeyVault implements DeviceKeyVault {
  FlutterSecureStorageDeviceKeyVault({
    FlutterSecureStorage? storage,
    FlutterSecureStorage? metadataStorage,
    bool? supported,
    bool? androidPlatform,
    this.checkBiometricAvailability,
  }) : _storage = storage ?? const FlutterSecureStorage(),
       _metadataStorage =
           metadataStorage ?? storage ?? const FlutterSecureStorage(),
       _supportedOverride = supported,
       _androidPlatformOverride = androidPlatform;

  final FlutterSecureStorage _storage;
  final FlutterSecureStorage _metadataStorage;

  /// Override untuk tes; null berarti mengikuti platform Android.
  final bool? _supportedOverride;

  /// Override platform untuk tes channel; null berarti `Platform.isAndroid`.
  final bool? _androidPlatformOverride;

  /// Pemeriksaan ketersediaan kustom untuk tes; null memakai channel plugin.
  final Future<bool> Function()? checkBiometricAvailability;

  bool get _isAndroidPlatform => _androidPlatformOverride ?? Platform.isAndroid;

  @override
  Future<bool> isSupported() async => (await probe()).available;

  @override
  Future<DeviceVaultProbe> probe() async {
    final override = _supportedOverride;
    if (override != null) {
      return override
          ? const DeviceVaultProbe.available()
          : const DeviceVaultProbe.unavailable(
              DeviceVaultUnavailableCode.platform,
            );
    }
    if (!_isAndroidPlatform) {
      return const DeviceVaultProbe.unavailable(
        DeviceVaultUnavailableCode.platform,
      );
    }
    try {
      final check = checkBiometricAvailability;
      if (check != null) {
        return await check()
            ? const DeviceVaultProbe.available()
            : const DeviceVaultProbe.unavailable(
                DeviceVaultUnavailableCode.noEnrollment,
              );
      }
      // Opsi metadata (non-enforcing): tidak membuat kunci berbiometrik dan
      // tidak memicu prompt. Di API >= 30 plugin sendiri memeriksa
      // `canAuthenticate(BIOMETRIC_STRONG | DEVICE_CREDENTIAL)` +
      // `isDeviceSecure()`.
      final available =
          await _pluginChannel.invokeMethod<bool>(
            'isBiometricAvailable',
            <String, Object?>{
              'options': kDeviceVaultMetadataAndroidOptions.toMap(),
            },
          ) ??
          false;
      if (available) {
        return const DeviceVaultProbe.available();
      }
      return DeviceVaultProbe.unavailable(await _missingAuthenticatorCode());
    } on MissingPluginException {
      return const DeviceVaultProbe.unavailable(
        DeviceVaultUnavailableCode.pluginMissing,
      );
    } on PlatformException catch (error) {
      return DeviceVaultProbe.unavailable(deviceVaultUnavailableCodeFor(error));
    } on Object {
      // Tanpa dukungan plugin/API, Buka Cepat dianggap tidak tersedia; tidak
      // ada pesan mentah yang diteruskan.
      return const DeviceVaultProbe.unavailable(
        DeviceVaultUnavailableCode.unknown,
      );
    }
  }

  /// Membedakan "belum ada kunci layar" dari "belum ada biometrik terdaftar"
  /// ketika `isBiometricAvailable` mengembalikan false tanpa exception.
  ///
  /// `isDeviceSecure` ada di plugin 11.2.0, jadi aman dipanggil. Bila gagal,
  /// alasan paling umum (belum mendaftarkan sidik jari/wajah) dipakai.
  Future<String> _missingAuthenticatorCode() async {
    try {
      final secure = await _pluginChannel.invokeMethod<bool>(
        'isDeviceSecure',
        <String, Object?>{
          'options': kDeviceVaultMetadataAndroidOptions.toMap(),
        },
      );
      return secure == false
          ? DeviceVaultUnavailableCode.noDeviceLock
          : DeviceVaultUnavailableCode.noEnrollment;
    } on Object {
      return DeviceVaultUnavailableCode.noEnrollment;
    }
  }

  @override
  Future<bool> isOptedIn() async {
    if (!await isSupported()) {
      return false;
    }
    final String? value;
    try {
      value = await _metadataStorage.read(
        key: kDeviceVaultEnabledKey,
        aOptions: kDeviceVaultMetadataAndroidOptions,
      );
    } on Object {
      throw const DeviceVaultException(
        'Status Buka Cepat tidak dapat dibaca di perangkat ini.',
      );
    }
    return value == '1';
  }

  @override
  Future<void> setOptedIn(bool value) async {
    if (!await isSupported()) {
      return;
    }
    try {
      await _metadataStorage.write(
        key: kDeviceVaultEnabledKey,
        value: value ? '1' : '0',
        aOptions: kDeviceVaultMetadataAndroidOptions,
      );
    } on Object {
      throw const DeviceVaultException(
        'Status Buka Cepat tidak dapat disimpan di perangkat ini.',
      );
    }
  }

  @override
  Future<bool> hasEntry() async {
    if (!await isSupported()) {
      return false;
    }
    try {
      return await _storage.containsKey(
        key: kDeviceVaultEntryKey,
        aOptions: kDeviceVaultAndroidOptions,
      );
    } on Object catch (error) {
      // `containsKey` menjalankan `initialize()` dengan opsi biometrik penuh,
      // jadi kegagalannya harus terbaca sebagai alasan aman, bukan ditelan
      // menjadi "hanya tersedia di Android".
      throw DeviceVaultUnavailableException(
        'Penyimpanan aman perangkat tidak dapat diperiksa.',
        unavailableCode: deviceVaultUnavailableCodeFor(error),
      );
    }
  }

  @override
  Future<void> store({required String binding, required List<int> dek}) async {
    if (!await isSupported()) {
      throw const DeviceVaultException(
        'Buka Cepat tidak tersedia di perangkat ini.',
      );
    }
    final record = DeviceVaultRecord(binding: binding, dek: dek);
    try {
      // Penanda ditulis **sebelum** entri DEK. Tanpa penanda, `clear()` tidak
      // pernah menyentuh namespace biometrik; jadi bila penulisan entri gagal
      // di tengah jalan, sisa upaya tetap bisa dibersihkan pada percobaan
      // berikutnya tanpa memicu `BiometricPrompt`.
      await _writePresenceMarker();
      await _writeBindingMarker(binding);
      await _storage.write(
        key: kDeviceVaultEntryKey,
        value: record.toJsonString(),
        aOptions: kDeviceVaultAndroidOptions,
      );
    } on Object catch (error) {
      await _clearMarkers();
      if (_isUserCancelled(error)) {
        throw const DeviceVaultCancelledException(
          'Permintaan biometrik dibatalkan.',
        );
      }
      throw const DeviceVaultException(
        'Kunci Buka Cepat tidak dapat disimpan di perangkat ini.',
      );
    } finally {
      record.dispose();
    }
  }

  /// Menulis penanda non-rahasia di namespace metadata (tanpa biometrik).
  Future<void> _writePresenceMarker() => _metadataStorage.write(
    key: kDeviceVaultPresenceKey,
    value: '1',
    aOptions: kDeviceVaultMetadataAndroidOptions,
  );

  /// Menyimpan fingerprint pengikat di metadata agar login berikutnya bisa
  /// membandingkannya tanpa membuka entri DEK.
  Future<void> _writeBindingMarker(String binding) => _metadataStorage.write(
    key: kDeviceVaultBindingKey,
    value: binding,
    aOptions: kDeviceVaultMetadataAndroidOptions,
  );

  /// Menghapus penanda presence dan fingerprint; kegagalan diabaikan karena
  /// keduanya hanya metadata optimasi.
  Future<void> _clearMarkers() async {
    try {
      await _metadataStorage.delete(
        key: kDeviceVaultPresenceKey,
        aOptions: kDeviceVaultMetadataAndroidOptions,
      );
    } on Object {
      // Best effort: penanda yang tersisa hanya membuat `clear()` berikutnya
      // memeriksa namespace biometrik (tetap tanpa prompt).
    }
    try {
      await _metadataStorage.delete(
        key: kDeviceVaultBindingKey,
        aOptions: kDeviceVaultMetadataAndroidOptions,
      );
    } on Object {
      // Best effort: fingerprint basi tidak dipakai karena `hasEntry()` tetap
      // diperiksa lebih dulu oleh pemanggil.
    }
  }

  @override
  Future<String?> storedBinding() async {
    if (!await isSupported()) {
      return null;
    }
    try {
      return await _metadataStorage.read(
        key: kDeviceVaultBindingKey,
        aOptions: kDeviceVaultMetadataAndroidOptions,
      );
    } on Object {
      // Metadata optimasi yang gagal dibaca membuat pemanggil menulis ulang
      // entri; itu aman dan tidak membuka data rahasia.
      return null;
    }
  }

  @override
  Future<DeviceVaultRecord?> read() async {
    if (!await isSupported()) {
      return null;
    }
    final String? raw;
    try {
      raw = await _storage.read(
        key: kDeviceVaultEntryKey,
        aOptions: kDeviceVaultAndroidOptions,
      );
    } on Object catch (error) {
      if (_isUserCancelled(error)) {
        throw const DeviceVaultCancelledException(
          'Permintaan biometrik dibatalkan.',
        );
      }
      throw const DeviceVaultException(
        'Penyimpanan aman perangkat tidak dapat dibuka.',
      );
    }
    if (raw == null) {
      return null;
    }
    try {
      return DeviceVaultRecord.fromJsonString(raw);
    } on Object {
      throw const DeviceVaultException(
        'Isi penyimpanan aman perangkat tidak valid.',
      );
    }
  }

  /// Menghapus entri DEK tanpa memicu `BiometricPrompt`.
  ///
  /// Bila penanda [kDeviceVaultPresenceKey] tidak ada, namespace biometrik
  /// tidak disentuh sama sekali. Entri warisan versi lama (tanpa penanda) tetap
  /// tidak terpakai karena `read()` selalu diikat ke `binding` dari
  /// `auth_meta.json` yang aktif, dan opt-in dipisah di namespace metadata.
  @override
  Future<void> clear() async {
    if (!await isSupported()) {
      return;
    }
    try {
      // Tanpa penanda di namespace metadata, versi ini belum pernah menulis
      // entri DEK. Jangan sentuh namespace biometrik sama sekali supaya
      // `initialize()` plugin (termasuk relokasi kunci namespace) tidak
      // memunculkan `BiometricPrompt` saat setup toko baru.
      final wasStored = await _metadataStorage.containsKey(
        key: kDeviceVaultPresenceKey,
        aOptions: kDeviceVaultMetadataAndroidOptions,
      );
      if (!wasStored) {
        return;
      }
      // Pemeriksaan/penghapusan memakai opsi **penuh** (identik dengan operasi
      // normal) karena plugin menyimpan konfigurasi dari operasi pertama per
      // namespace. `containsKey`/`delete` tidak mendekripsi nilai, jadi tidak
      // memunculkan `BiometricPrompt`, tetapi konfigurasi namespace tidak
      // pernah melemah untuk `store()`/`read()` berikutnya.
      final exists = await _storage.containsKey(
        key: kDeviceVaultEntryKey,
        aOptions: kDeviceVaultClearAndroidOptions,
      );
      if (exists) {
        await _storage.delete(
          key: kDeviceVaultEntryKey,
          aOptions: kDeviceVaultClearAndroidOptions,
        );
      }
      await _clearMarkers();
    } on Object {
      // Pembersihan best effort: entri yang gagal dihapus tidak boleh
      // membuat login kata sandi admin ikut gagal. Entri tidak akan dipakai
      // karena pemanggil menganggap vault gagal.
    }
  }

  /// Membedakan pembatalan pengguna dari kerusakan Keystore.
  ///
  /// Plugin membungkus error `BiometricPrompt` sebagai
  /// `Biometric authentication error [<kode>]: ...`. Kode pembatalan Android:
  /// 5 (ERROR_CANCELED), 10 (ERROR_USER_CANCELED), 13
  /// (ERROR_NEGATIVE_BUTTON).
  bool _isUserCancelled(Object error) {
    if (error is DeviceVaultCancelledException) {
      return true;
    }
    if (error is! PlatformException) {
      return false;
    }
    final message = error.message ?? '';
    final match = RegExp(r'Biometric authentication error \[(\d+)\]')
        .firstMatch(message);
    if (match != null) {
      final code = int.tryParse(match.group(1) ?? '');
      return code == 5 || code == 10 || code == 13;
    }
    return error.code.toLowerCase().contains('cancel');
  }
}
