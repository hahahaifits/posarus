/// Penjaga berkas DB temp `C&W`: path, DEK per berkas, dan penyemaian awal.
///
/// Setiap berkas temp (`cashier.db`, `warehouse.db`) punya DEK **sendiri** dan
/// tidak pernah memakai DEK DB Utama (ADR `0006` §10). Dua jalur pembukaan:
///
/// - [openWithKeystore] — Android: DEK acak 32 byte disimpan di Keystore
///   (namespace terpisah per peran) sehingga buka toko tidak menunggu KDF.
/// - [openWithPassword] — Windows/desktop: DEK diturunkan dari kata sandi
///   perangkat + salt berkas samping dengan PBKDF2 600.000, hanya sekali saat
///   buka toko. Salt tidak rahasia; tidak ada DEK yang ditulis ke berkas.
library;

import 'dart:io';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../core/crypto/hex_codec.dart';
import '../../core/crypto/kdf.dart';
import '../../core/db/temp/temp_database.dart';
import '../../core/db/temp/temp_schema.dart';
import '../../core/utils/clock.dart';

/// Folder berkas temp di dalam folder data toko.
const String kCwTempDirectoryName = 'cw';

/// Iterasi KDF saat menurunkan DEK berkas temp dari kata sandi perangkat.
///
/// Sama dengan kunci DB Utama; hanya dipakai sekali saat buka toko, bukan per
/// shift ([kCwPinPbkdf2Iterations] khusus PIN ganti shift).
const int kCwTempDekPbkdf2Iterations = kPbkdf2DefaultIterations;

/// Kesalahan berkas temp `C&W` yang aman ditampilkan.
///
/// Pesan tidak pernah memuat DEK, kata sandi, atau isi berkas.
class CwTempDbException implements Exception {
  const CwTempDbException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Penyimpanan DEK berkas temp (hex huruf kecil 64 karakter) per peran.
abstract interface class CwTempKeyStore {
  /// True bila penyimpanan aman tersedia di perangkat ini.
  Future<bool> isSupported();

  /// DEK tersimpan untuk [role], atau `null` bila belum ada.
  Future<String?> readDek(String role);

  /// Menyimpan DEK [dekHex] untuk [role].
  Future<void> writeDek(String role, String dekHex);

  /// Menghapus DEK [role] (best effort).
  Future<void> clearDek(String role);
}

/// Opsi Android untuk kunci berkas temp `C&W`.
///
/// Sengaja **tanpa** biometrik/kunci layar: membuka berkas Kasir/Gudang tidak
/// boleh memunculkan prompt sidik jari. Konfirmasi kunci layar hanya dipakai
/// aksi destruktif (hapus petugas, putuskan pairing) lewat
/// `DeviceCredentialGuard`. Namespace dibiarkan bawaan agar DEK yang sudah
/// tersimpan di perangkat tidak yatim.
const AndroidOptions kCwKeystoreAndroidOptions = AndroidOptions(
  resetOnError: true,
  enforceBiometrics: false,
  requireBiometricsPerOperation: false,
);

/// Vault Keystore lewat `flutter_secure_storage`, namespace per peran.
class FlutterSecureStorageCwTempKeyStore implements CwTempKeyStore {
  FlutterSecureStorageCwTempKeyStore({
    FlutterSecureStorage? storage,
    bool? supported,
  }) : _storage = storage ?? const FlutterSecureStorage(),
       _supportedOverride = supported;

  final FlutterSecureStorage _storage;

  /// Override untuk tes; null berarti hanya Android yang didukung.
  final bool? _supportedOverride;

  @override
  Future<bool> isSupported() async {
    final override = _supportedOverride;
    if (override != null) return override;
    return Platform.isAndroid;
  }

  @override
  Future<String?> readDek(String role) async {
    requireTemporaryRole(role);
    try {
      final value = await _storage.read(
        key: _keyFor(role),
        aOptions: kCwKeystoreAndroidOptions,
      );
      if (value == null) return null;
      if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(value)) {
        throw const CwTempDbException('DEK berkas temp di Keystore rusak.');
      }
      return value;
    } on Object {
      throw const CwTempDbException(
        'Keystore gagal membaca DEK berkas temp.',
      );
    }
  }

  @override
  Future<void> writeDek(String role, String dekHex) async {
    requireTemporaryRole(role);
    requireDekHex(dekHex);
    try {
      await _storage.write(
        key: _keyFor(role),
        value: dekHex,
        aOptions: kCwKeystoreAndroidOptions,
      );
    } on Object {
      throw const CwTempDbException(
        'Keystore gagal menyimpan DEK berkas temp.',
      );
    }
  }

  @override
  Future<void> clearDek(String role) async {
    requireTemporaryRole(role);
    try {
      await _storage.delete(
        key: _keyFor(role),
        aOptions: kCwKeystoreAndroidOptions,
      );
    } on Object {
      // Best effort: kegagalan hapus tidak boleh membuka jalur tanpa kunci.
    }
  }

  static String _keyFor(String role) => 'posarus.cw_temp.dek.$role.v1';
}

/// Vault nonaktif untuk platform tanpa secure storage (Windows/host tes).
class DisabledCwTempKeyStore implements CwTempKeyStore {
  const DisabledCwTempKeyStore();

  @override
  Future<bool> isSupported() async => false;

  @override
  Future<String?> readDek(String role) async => null;

  @override
  Future<void> writeDek(String role, String dekHex) async {
    throw const CwTempDbException(
      'Keystore berkas temp tidak tersedia di perangkat ini.',
    );
  }

  @override
  Future<void> clearDek(String role) async {}
}

/// Satu berkas temp yang sudah terbuka.
final class CwTempDb {
  const CwTempDb({
    required this.role,
    required this.path,
    required this.database,
  });

  /// `cashier` atau `warehouse`.
  final String role;

  /// Path berkas temp.
  final String path;

  /// Koneksi SQLCipher aktif.
  final Database database;

  /// Menutup koneksi; DEK tetap di Keystore (bila dipakai) untuk buka berikut.
  void close() => database.close();
}

/// Membuka berkas temp [role] di bawah [dataDirectory] dengan DEK Keystore.
Future<CwTempDb> openCwTempWithKeystore({
  required Directory dataDirectory,
  required String role,
  CwTempKeyStore? keyStore,
}) async {
  requireTemporaryRole(role);
  final store = keyStore ?? FlutterSecureStorageCwTempKeyStore();
  if (!await store.isSupported()) {
    throw const CwTempDbException(
      'Keystore berkas temp tidak tersedia; pakai kata sandi perangkat.',
    );
  }
  final stored = await store.readDek(role);
  final dekHex = stored ?? _randomDekHex();
  if (stored == null) {
    await store.writeDek(role, dekHex);
  }
  return _openPrepared(dataDirectory: dataDirectory, role: role, dekHex: dekHex);
}

/// Membuka berkas temp [role] dengan DEK turunan kata sandi perangkat.
///
/// Salt dibuat sekali di berkas `<role>.salt` (hex, bukan rahasia). Kata sandi
/// salah -> DEK salah -> SQLCipher menolak membuka berkas.
Future<CwTempDb> openCwTempWithPassword({
  required Directory dataDirectory,
  required String role,
  required String password,
}) async {
  if (password.isEmpty) {
    throw const CwTempDbException('Kata sandi perangkat wajib diisi.');
  }
  requireTemporaryRole(role);
  final salt = await _readOrCreateSalt(dataDirectory, role);
  final derived = await deriveKeyFromPassword(
    password: password,
    salt: salt,
    iterations: kCwTempDekPbkdf2Iterations,
    outputLength: kDerivedKeyLengthBytes,
  );
  final dekHex = bytesToHex(derived);
  try {
    return await _openPrepared(
      dataDirectory: dataDirectory,
      role: role,
      dekHex: dekHex,
    );
  } finally {
    derived.fillRange(0, derived.length, 0);
  }
}

/// Path berkas temp [role] di bawah [dataDirectory] (tanpa membuka berkas).
String cwTempDbPath(Directory dataDirectory, String role) {
  final fileName = temporaryDbFileNameForRole(role);
  if (fileName == null) {
    throw CwTempDbException('Peran berkas temp tidak dikenal: $role.');
  }
  final separator = Platform.pathSeparator;
  return '${dataDirectory.path}$separator$kCwTempDirectoryName$separator'
      '$fileName';
}

/// Path berkas salt DEK kata sandi untuk [role].
String cwTempSaltPath(Directory dataDirectory, String role) {
  requireTemporaryRole(role);
  final separator = Platform.pathSeparator;
  return '${dataDirectory.path}$separator$kCwTempDirectoryName$separator'
      '$role.salt';
}

/// Memastikan [role] termasuk peran berkas temp yang dikenal.
void requireTemporaryRole(String role) {
  if (!kTemporaryRoles.contains(role)) {
    throw CwTempDbException('Peran berkas temp tidak dikenal: $role.');
  }
}

/// Memastikan [dekHex] berbentuk 64 karakter hex huruf kecil.
void requireDekHex(String dekHex) {
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(dekHex)) {
    throw const CwTempDbException('DEK berkas temp harus 64 hex huruf kecil.');
  }
}

Future<CwTempDb> _openPrepared({
  required Directory dataDirectory,
  required String role,
  required String dekHex,
}) async {
  requireTemporaryRole(role);
  requireDekHex(dekHex);
  final path = cwTempDbPath(dataDirectory, role);
  final parent = Directory(
    '${dataDirectory.path}${Platform.pathSeparator}$kCwTempDirectoryName',
  );
  if (!await parent.exists()) {
    await parent.create(recursive: true);
  }
  final db = openTemporaryDb(path, dekHex: dekHex);
  try {
    seedTemporaryIdentity(db, role: role);
  } catch (_) {
    db.close();
    rethrow;
  }
  return CwTempDb(role: role, path: path, database: db);
}

/// Menyemai identitas berkas temp bila belum diisi.
///
/// Berkas yang sudah berisi peran lain tidak boleh dibuka diam-diam sebagai
/// peran baru: itu akan membuat kasir memakai berkas Gudang (atau sebaliknya).
void seedTemporaryIdentity(Database db, {required String role}) {
  final existing = readTemporarySetting(db, 'allowed_role');
  if (existing != null && existing != role) {
    throw CwTempDbException(
      'Berkas temp ini milik peran $existing, bukan $role.',
    );
  }
  if (existing == null) {
    final now = formatUtcIso8601(DateTime.now().toUtc());
    writeTemporarySetting(db, key: 'allowed_role', value: role, updatedAt: now);
    writeTemporarySetting(
      db,
      key: 'catalog_version',
      value: '0',
      updatedAt: now,
    );
  }
}

String _randomDekHex() {
  final random = Random.secure();
  final bytes = List<int>.generate(32, (_) => random.nextInt(256));
  return bytesToHex(bytes);
}

Future<List<int>> _readOrCreateSalt(Directory dataDirectory, String role) async {
  final path = cwTempSaltPath(dataDirectory, role);
  final file = File(path);
  if (await file.exists()) {
    final text = (await file.readAsString()).trim();
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(text)) {
      throw const CwTempDbException('Berkas salt berkas temp rusak.');
    }
    return hexToBytes(text);
  }
  final salt = generateKdfSalt();
  final parent = Directory(
    '${dataDirectory.path}${Platform.pathSeparator}$kCwTempDirectoryName',
  );
  if (!await parent.exists()) {
    await parent.create(recursive: true);
  }
  await file.writeAsString(bytesToHex(salt), flush: true);
  return salt;
}
