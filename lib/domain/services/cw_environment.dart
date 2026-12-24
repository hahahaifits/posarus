/// Lingkungan berkas temp `C&W`: folder data, penyimpanan kunci perangkat,
/// dan versi aplikasi (ADR `0006` §2/§10).
///
/// `lib/features/` hanya boleh memakai `lib/domain/services/`, jadi tipe
/// [CwEnvironment] dan pembuka berkas temp tinggal di lapisan ini.
library;

import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../core/crypto/signing_key_store.dart';
import '../../core/db/temp/temp_schema.dart';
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

/// Nama berkas penanda peran terakhir yang dipakai di perangkat ini.
const String kCwLastRoleFileName = 'cw_last_role.txt';

/// Membaca peran terakhir (`cashier`/`warehouse`) atau `null` bila belum ada.
///
/// Isi berkas hanya token peran, tanpa data toko atau rahasia.
String? readLastCwRole(Directory dataDirectory) {
  final file = File(
    '${dataDirectory.path}${Platform.pathSeparator}$kCwLastRoleFileName',
  );
  String text;
  try {
    if (!file.existsSync()) {
      return null;
    }
    text = file.readAsStringSync().trim();
  } on Object {
    return null;
  }
  return kTemporaryRoles.contains(text) ? text : null;
}

/// Mengingat peran terakhir agar aplikasi `C&W` langsung membuka peran itu.
///
/// Kegagalan menulis tidak boleh menahan pengguna; penanda ini hanya kenyamanan.
/// Penulisan sengaja sinkron karena dipanggil dari alur UI (pilih peran) dan
/// hanya beberapa byte; ini juga menjaga urutan dengan [readLastCwRole].
Future<void> writeLastCwRole(Directory dataDirectory, String role) async {
  if (!kTemporaryRoles.contains(role)) {
    return;
  }
  final file = File(
    '${dataDirectory.path}${Platform.pathSeparator}$kCwLastRoleFileName',
  );
  try {
    file.writeAsStringSync(role, flush: true);
  } on Object {
    // Best effort: berkas penanda bukan data transaksi.
  }
}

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

/// Memverifikasi kata sandi perangkat untuk aksi sensitif di Windows.
///
/// Koneksi kedua dibuka lalu langsung ditutup; SQLCipher menolak DEK dari kata
/// sandi yang salah pada pembacaan pertama. Kata sandi tidak disimpan.
Future<void> verifyCwDevicePassword({
  required Directory dataDirectory,
  required String role,
  required String password,
}) async {
  requireTemporaryRole(role);
  if (password.isEmpty) {
    throw const CwTempDbException('Isi kata sandi perangkat dulu.');
  }
  final CwTempDb temp;
  try {
    temp = await openCwTempWithPassword(
      dataDirectory: dataDirectory,
      role: role,
      password: password,
    );
  } on CwTempDbException {
    rethrow;
  } on Object {
    throw const CwTempDbException(
      'Kata sandi perangkat salah. Aksi tidak dijalankan.',
    );
  }
  temp.close();
}

/// Ringkasan pemutusan pairing satu peran.
final class CwForgetSummary {
  const CwForgetSummary({
    required this.role,
    required this.seedCleared,
    required this.remainingRoles,
  });

  /// Peran yang berkasnya baru dihapus.
  final String role;

  /// `true` bila seed tanda tangan perangkat ikut dihapus.
  final bool seedCleared;

  /// Peran lain di perangkat ini yang berkasnya masih ada.
  final List<String> remainingRoles;
}

/// Menghapus identitas pairing perangkat + berkas temp [role].
///
/// Pemanggil wajib menutup [CwTempDb] lebih dulu (Windows menolak hapus berkas
/// yang masih terbuka). Seed tanda tangan bersifat **satu per perangkat**,
/// sedangkan berkas data terpisah per peran; karena itu seed hanya dihapus bila
/// tidak ada peran lain yang berkasnya masih terpasang. Menghapus seed saat
/// peran lain masih ada membuat peran itu menandatangani dengan kunci baru dan
/// ditolak `O&A`.
Future<CwForgetSummary> forgetCwPairing(
  CwEnvironment environment, {
  required String role,
}) async {
  requireTemporaryRole(role);
  final dbPath = cwTempDbPath(environment.dataDirectory, role);
  final paths = <String>[
    dbPath,
    '$dbPath-wal',
    '$dbPath-shm',
    cwTempSaltPath(environment.dataDirectory, role),
  ];
  for (final path in paths) {
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  }
  try {
    await environment.keyStore.clearDek(role);
  } on Object {
    // Best effort: DEK tanpa berkas tidak bisa membuka apa pun.
  }
  final remainingRoles = otherRolesWithTempFiles(environment, role);
  final seedCleared = remainingRoles.isEmpty;
  if (seedCleared) {
    await environment.signingStore.clear();
  }
  return CwForgetSummary(
    role: role,
    seedCleared: seedCleared,
    remainingRoles: List<String>.unmodifiable(remainingRoles),
  );
}

/// Peran lain di perangkat ini yang berkas temp-nya masih ada.
///
/// Dipakai untuk menentukan apakah seed tanda tangan perangkat boleh dihapus
/// saat satu peran diputuskan pairing-nya.
List<String> otherRolesWithTempFiles(
  CwEnvironment environment,
  String role,
) => <String>[
  for (final other in kTemporaryRoles)
    if (other != role && cwTempExists(environment, other)) other,
];
