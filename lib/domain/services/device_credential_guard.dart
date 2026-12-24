/// Konfirmasi aksi sensitif lewat kunci layar/biometrik perangkat.
///
/// Dipakai aksi destruktif (putuskan pairing, hapus user lokal) agar pelaku
/// fisik harus membuka perangkat. Di Android bukti kehadiran diambil dari
/// Keystore berbiometrik milik `flutter_secure_storage`; platform tanpa
/// Keystore (Windows) memakai kata sandi perangkat di lapisan pemanggil.
///
/// Berkas ini hanya memakai channel resmi plugin yang sudah disetujui, tanpa
/// MethodChannel buatan proyek.
library;

import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Namespace khusus konfirmasi aksi sensitif (terpisah dari Buka Cepat).
const String kDeviceCredentialNamespace = 'posarus.sensitive.v1';

/// Kunci penanda yang ditulis ulang pada setiap konfirmasi (bukan rahasia).
const String kDeviceCredentialKey = 'posarus.sensitive.confirm.v1';

/// Opsi Android: wajib sidik jari/kunci layar pada setiap operasi tulis.
const AndroidOptions kDeviceCredentialAndroidOptions =
    AndroidOptions.biometric(
      resetOnError: true,
      enforceBiometrics: true,
      requireBiometricsPerOperation: true,
      requireBiometricConfirmation: true,
      biometricType: AndroidBiometricType.biometricOrDeviceCredential,
      storageNamespace: kDeviceCredentialNamespace,
      biometricPromptTitle: 'Konfirmasi aksi sensitif',
      biometricPromptSubtitle:
          'Gunakan sidik jari atau kunci layar perangkat untuk melanjutkan',
      biometricPromptNegativeButton: 'Batal',
    );

/// Kesalahan konfirmasi perangkat dengan pesan ramah.
class DeviceCredentialException implements Exception {
  const DeviceCredentialException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Bukti kehadiran perangkat sebelum aksi destruktif.
abstract interface class DeviceCredentialGuard {
  /// True bila platform ini bisa meminta kunci layar/biometrik.
  Future<bool> isSupported();

  /// Meminta autentikasi; melempar [DeviceCredentialException] bila gagal.
  Future<void> confirm();
}

/// Penjaga berbasis Keystore Android lewat `flutter_secure_storage`.
class SecureStorageDeviceCredentialGuard implements DeviceCredentialGuard {
  SecureStorageDeviceCredentialGuard({
    FlutterSecureStorage? storage,
    TargetPlatform? platform,
    bool? supported,
  }) : _storage = storage ?? const FlutterSecureStorage(),
       _platform = platform ?? defaultTargetPlatform,
       _supportedOverride = supported;

  final FlutterSecureStorage _storage;
  final TargetPlatform _platform;
  final bool? _supportedOverride;

  bool get _isAndroid => _platform == TargetPlatform.android;

  @override
  Future<bool> isSupported() async {
    final override = _supportedOverride;
    if (override != null) {
      return override;
    }
    return _isAndroid;
  }

  @override
  Future<void> confirm() async {
    if (!await isSupported()) {
      throw const DeviceCredentialException(
        'Perangkat ini memakai kata sandi, bukan kunci layar.',
      );
    }
    final random = Random.secure();
    final nonce = List<String>.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    try {
      await _storage.write(
        key: kDeviceCredentialKey,
        value: nonce,
        aOptions: kDeviceCredentialAndroidOptions,
      );
    } on PlatformException catch (error) {
      throw DeviceCredentialException(_messageFor(error));
    } on MissingPluginException {
      throw const DeviceCredentialException(
        'Kunci layar perangkat tidak tersedia di aplikasi ini.',
      );
    } on Object {
      throw const DeviceCredentialException(
        'Kunci layar perangkat tidak dapat diverifikasi. Coba lagi.',
      );
    }
  }

  static String _messageFor(PlatformException error) {
    final text = error.message?.toLowerCase() ?? '';
    final code = error.code.toLowerCase();
    if (code.contains('cancel') ||
        text.contains('cancel') ||
        code.contains('negative') ||
        text.contains('dibatalkan') ||
        text.contains('negative button')) {
      return 'Konfirmasi dibatalkan. Aksi tidak dijalankan.';
    }
    if (text.contains('lockout') || text.contains('lock out')) {
      return 'Terlalu banyak percobaan. Coba lagi beberapa saat.';
    }
    return 'Kunci layar perangkat tidak dapat diverifikasi. Coba lagi.';
  }
}
