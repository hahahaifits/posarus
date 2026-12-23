/// Lingkungan berkas temp `C&W`: folder data, penyimpanan kunci perangkat,
/// dan versi aplikasi (ADR `0006` §2/§10).
///
/// `lib/features/` hanya boleh memakai `lib/domain/services/`, jadi tipe
/// [CwEnvironment] dan pembuka berkas temp tinggal di lapisan ini.
library;

import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../core/crypto/signing_key_store.dart';
import 'app_bootstrap.dart';
import 'cw_temp_db_service.dart';
import 'flutter_secure_storage_device_signing_store.dart';

/// Lingkungan berkas `C&W` yang dipakai gate.
final class CwEnvironment {
  const CwEnvironment({
    required this.dataDirectory,
    required this.keyStore,
    required this.signingStore,
    required this.appVersion,
  });

  /// Folder data `<application support>/posarus`.
  final Directory dataDirectory;

  /// Penyimpanan kunci berkas temp (Keystore atau kata sandi).
  final CwTempKeyStore keyStore;

  /// Penyimpanan seed tanda tangan perangkat.
  final DeviceSigningKeyStore signingStore;

  /// Versi aplikasi yang dicatat di berkas balasan pairing.
  final String appVersion;
}

/// Membuka berkas temp [role]; kata sandi hanya untuk platform tanpa Keystore.
typedef CwTempOpener = Future<CwTempDb> Function(
  CwEnvironment environment,
  String role, {
  String? password,
});

/// Lingkungan bawaan: folder data `posarus` + penyimpanan aman sistem.
Future<CwEnvironment> loadDefaultCwEnvironment() async {
  final base = await getApplicationSupportDirectory();
  final directory = Directory(
    '${base.path}${Platform.pathSeparator}posarus',
  );
  if (!await directory.exists()) {
    await directory.create(recursive: true);
  }
  return CwEnvironment(
    dataDirectory: directory,
    keyStore: FlutterSecureStorageCwTempKeyStore(),
    signingStore: FlutterSecureStorageDeviceSigningStore(),
    appVersion: kAppVersion,
  );
}

/// True bila berkas temp [role] sudah pernah dibuat di perangkat ini.
///
/// Dipakai layar `C&W` untuk membedakan "buat kata sandi perangkat baru"
/// (berkas belum ada) dari "buka berkas dengan kata sandi perangkat".
bool cwTempExists(CwEnvironment environment, String role) =>
    File(cwTempDbPath(environment.dataDirectory, role)).existsSync();

/// Membuka berkas temp: Keystore bila tersedia, kata sandi bila tidak.
Future<CwTempDb> openCwTemp(
  CwEnvironment environment,
  String role, {
  String? password,
}) async {
  final dataDirectory = environment.dataDirectory;
  if (password != null) {
    return openCwTempWithPassword(
      dataDirectory: dataDirectory,
      role: role,
      password: password,
    );
  }
  if (await environment.keyStore.isSupported()) {
    return openCwTempWithKeystore(
      dataDirectory: dataDirectory,
      role: role,
      keyStore: environment.keyStore,
    );
  }
  throw const CwTempDbException(
    'Perangkat ini memakai kata sandi. Masukkan kata sandi perangkat.',
  );
}
