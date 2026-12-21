/// Facade tipis untuk bootstrap toko, sesi database, dan kunci admin.
///
/// `lib/features/` wajib memakai facade ini (atau `domain/backup`/`queries`)
/// dan **tidak boleh** mengimpor `lib/core/db/` secara langsung.
///
/// Facade ini tidak mencetak kata sandi, PIN, recovery key, atau DEK. DEK hanya
/// hidup di memori lewat [AppSession] dan dibersihkan saat [AppSession.lock].
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

// `meta` bukan paket baru: ia dependensi transitif Flutter SDK yang sudah
// ter-resolve di lockfile. Diimpor langsung agar lapisan domain tetap Dart
// murni (tidak mengimpor `package:flutter/*`).
// ignore: depend_on_referenced_packages
import 'package:meta/meta.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../core/crypto/auth_meta.dart';
import '../../core/crypto/kdf.dart';
import '../../core/crypto/pin_service.dart';
import '../../core/crypto/recovery_key.dart';
import '../../core/db/database.dart';
import '../../core/db/migrations/migrator.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import '../../core/utils/invoice_gen.dart';
import 'diagnostic_log_service.dart';

/// Versi aplikasi yang ditampilkan di Pengaturan dan ditulis ke manifest
/// cadangan/diagnostik. Ubah bersama `version:` di `pubspec.yaml`.
const String kAppVersion = '0.9.1-alpha';

/// Nama file metadata kunci.
const String kAuthMetaFileName = 'auth_meta.json';

/// Nama file database terenkripsi.
const String kDatabaseFileName = 'posarus.db';

/// Zona waktu bawaan (WIB).
const String kDefaultStoreTimezone = '+07:00';

/// Nama gudang bawaan.
const String kDefaultWarehouseName = 'Gudang Utama';

/// Kesalahan bootstrap dengan pesan yang aman ditampilkan ke pengguna.
class BootstrapException implements Exception {
  const BootstrapException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Kata sandi/recovery key salah.
class BootstrapAuthException extends BootstrapException {
  const BootstrapAuthException(super.message);
}

/// Urutan/status setup tidak sesuai.
class BootstrapStateException extends BootstrapException {
  const BootstrapStateException(super.message);
}

/// Data kunci atau database tidak dapat dibaca.
class BootstrapDataException extends BootstrapException {
  const BootstrapDataException(super.message);
}

/// Lokasi berkas data toko. Bisa diinjeksi dari tes.
final class AppDataPaths {
  const AppDataPaths({required this.directory});

  /// Folder data toko.
  final Directory directory;

  /// Path `auth_meta.json`.
  String get authMetaPath => _join(directory, kAuthMetaFileName);

  /// Path database terenkripsi.
  String get databasePath => _join(directory, kDatabaseFileName);

  /// Path sidecar WAL.
  String get databaseWalPath => '$databasePath-wal';

  /// Path sidecar SHM.
  String get databaseShmPath => '$databasePath-shm';

  /// Folder cadangan `.enc` bawaan aplikasi.
  Directory get backupDirectory =>
      Directory('${directory.path}${Platform.pathSeparator}backups');

  /// Path folder cadangan `.enc` bawaan aplikasi.
  String get backupDirectoryPath => backupDirectory.path;

  /// Menyiapkan folder data bila belum ada.
  Future<void> ensureDirectory() async {
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
  }
}

String _join(Directory directory, String name) =>
    '${directory.path}${Platform.pathSeparator}$name';

/// Permintaan pembuatan toko baru.
final class SetupRequest {
  const SetupRequest({
    required this.storeName,
    required this.storeTimezone,
    required this.adminPassword,
    this.adminPin,
    this.kdfIterations = kPbkdf2DefaultIterations,
  });

  /// Nama toko/warung.
  final String storeName;

  /// Zona waktu toko (mis. `+07:00`).
  final String storeTimezone;

  /// Kata sandi admin untuk membuka database.
  final String adminPassword;

  /// PIN admin opsional (4-6 digit) untuk otorisasi void di fitur berikutnya.
  final String? adminPin;

  /// Jumlah iterasi KDF; tes boleh memakai nilai kecil.
  final int kdfIterations;
}

/// Hasil setup toko. [session] sudah membuka database dan DEK di memori.
final class SetupResult {
  const SetupResult({
    required this.storeName,
    required this.storeTimezone,
    required this.recoveryKey,
    required this.warehouseId,
    required this.adminStaffId,
    required this.session,
  });

  final String storeName;
  final String storeTimezone;
  final String recoveryKey;
  final String warehouseId;
  final String adminStaffId;
  final AppSession session;
}

/// Sesi aplikasi yang memegang DEK di memori dan koneksi database.
final class AppSession {
  AppSession._(
    this._database,
    this._dek, {
    required this.storeName,
    required this.storeTimezone,
    required this.adminStaffId,
  });

  final Database _database;
  final Uint8List _dek;

  /// Nama toko dari `settings`.
  String storeName;

  /// Zona waktu toko dari `settings`.
  String storeTimezone;

  /// ID staf admin aktif, bila ada.
  final String? adminStaffId;

  bool _open = true;

  /// True bila sesi masih terbuka.
  bool get isOpen => _open;

  /// Memperbarui profil toko di sesi setelah `settings` disimpan.
  ///
  /// Hanya dipanggil oleh facade domain (bukan UI) agar tampilan langsung ikut
  /// berubah tanpa membuka ulang database.
  void updateStoreProfile({
    required String storeName,
    required String storeTimezone,
  }) {
    this.storeName = storeName;
    this.storeTimezone = storeTimezone;
  }

  /// Menjalankan [action] dengan DEK hex selama sesi terbuka.
  ///
  /// DEK tidak keluar dari lapisan domain: UI tidak boleh menerima atau
  /// menyimpan nilai ini. String hex bersifat immutable sehingga tidak dapat
  /// di-zeroize; buffer asli tetap dibersihkan oleh [lock].
  ///
  /// Ditandai `@internal`: hanya lapisan domain yang boleh memanggil; UI wajib
  /// lewat facade seperti `StoreBackupService`.
  ///
  /// `invalid_internal_annotation` diabaikan: seluruh kode proyek berada di
  /// `lib/` (tanpa `lib/src/`), jadi pustaka ini memang bagian API publik paket.
  // ignore: invalid_internal_annotation
  @internal
  T withDekHex<T>(T Function(String dekHex) action) {
    if (!_open) {
      throw const BootstrapStateException(
        'Sesi sudah dikunci. Masuk kembali untuk melanjutkan.',
      );
    }
    return action(_toHex(_dek));
  }

  /// Koneksi database aktif.
  Database get database {
    if (!_open) {
      throw const BootstrapStateException(
        'Sesi sudah dikunci. Masuk kembali untuk melanjutkan.',
      );
    }
    return _database;
  }

  /// Menutup database dan membersihkan DEK dari memori.
  void lock() {
    if (!_open) {
      return;
    }
    try {
      _database.close();
    } finally {
      _dek.fillRange(0, _dek.length, 0);
      _open = false;
    }
  }
}

/// Layanan bootstrap toko dan sesi.
class AppBootstrap {
  const AppBootstrap({this.diagnostics});

  /// Log diagnostik untuk timing KDF login; bila null dibuat dari folder data.
  final DiagnosticLogService? diagnostics;

  /// True bila `auth_meta.json` sudah ada (toko sudah diinisialisasi).
  Future<bool> hasAuthMeta(AppDataPaths paths) =>
      File(paths.authMetaPath).exists();

  /// Membuat toko baru: DEK, `auth_meta.json`, database, gudang, settings.
  Future<SetupResult> createStore({
    required AppDataPaths paths,
    required SetupRequest request,
  }) async {
    final storeName = request.storeName.trim();
    if (storeName.isEmpty) {
      throw const BootstrapStateException('Nama toko tidak boleh kosong.');
    }
    if (storeName.length > 80) {
      throw const BootstrapStateException('Nama toko terlalu panjang.');
    }
    if (request.adminPassword.length < 8) {
      throw const BootstrapStateException(
        'Kata sandi admin minimal 8 karakter.',
      );
    }
    if (request.kdfIterations < 1) {
      throw const BootstrapStateException('Jumlah iterasi kunci tidak valid.');
    }
    final adminPin = request.adminPin?.trim();
    if (adminPin != null && adminPin.isNotEmpty) {
      if (!const PinService().isValidPinFormat(adminPin)) {
        throw const BootstrapStateException('PIN admin harus 4-6 angka.');
      }
    }

    final storeTimezone = _canonicalTimezone(request.storeTimezone);
    await paths.ensureDirectory();
    if (await File(paths.authMetaPath).exists()) {
      throw const BootstrapStateException(
        'Toko sudah pernah dibuat. Muat ulang aplikasi.',
      );
    }

    PinRecord? adminPinRecord;
    if (adminPin != null && adminPin.isNotEmpty) {
      adminPinRecord = await const PinService().createPin(adminPin);
    }

    final dek = _randomBytes(kDerivedKeyLengthBytes);
    final recoveryKey = generateRecoveryKey();
    final normalizedRecoveryKey = normalizeRecoveryKey(recoveryKey);
    final meta = await const AuthMetaService().create(
      adminPassword: request.adminPassword,
      recoveryKey: normalizedRecoveryKey,
      dek: dek,
      iterations: request.kdfIterations,
    );

    final clock = Clock();
    final ids = UuidV7Generator(clock: clock);
    final now = clock.nowIso8601();
    var savedAuthMeta = false;
    Database? db;
    try {
      final opened = openDb(paths.databasePath, dekHex: _toHex(dek));
      db = opened;
      migrate(opened);
      final seeded = opened.inTransaction(
        () => _seedStore(
          db: opened,
          ids: ids,
          now: now,
          storeName: storeName,
          storeTimezone: storeTimezone,
          adminPinRecord: adminPinRecord,
        ),
      );
      await saveAuthMetaAtomically(paths.authMetaPath, meta);
      savedAuthMeta = true;
      final session = AppSession._(
        db,
        dek,
        storeName: storeName,
        storeTimezone: storeTimezone,
        adminStaffId: seeded.adminStaffId,
      );
      return SetupResult(
        storeName: storeName,
        storeTimezone: storeTimezone,
        recoveryKey: recoveryKey,
        warehouseId: seeded.warehouseId,
        adminStaffId: seeded.adminStaffId,
        session: session,
      );
    } catch (error) {
      if (db != null) {
        try {
          db.close();
        } catch (_) {
          // Koneksi mungkin sudah tertutup oleh openDb/migrasi.
        }
      }
      dek.fillRange(0, dek.length, 0);
      if (!savedAuthMeta) {
        await _deleteStoreFiles(paths);
      }
      if (error is BootstrapException) {
        rethrow;
      }
      throw const BootstrapDataException(
        'Toko gagal dibuat. Periksa ruang penyimpanan lalu coba lagi.',
      );
    }
  }

  /// Membuka sesi dengan kata sandi admin.
  ///
  /// Durasi PBKDF2 pada login selalu dicatat sebagai `kdf_pwd_timing` di log
  /// diagnostik allowlist, baik berhasil maupun gagal, agar performa KDF di
  /// perangkat nyata dapat dipantau tanpa membuka data rahasia.
  Future<AppSession> unlockWithPassword({
    required AppDataPaths paths,
    required String password,
  }) async {
    final stopwatch = Stopwatch()..start();
    try {
      final session = await _unlock(
        paths: paths,
        slot: kSlotAdmin,
        secret: password,
      );
      await _recordPasswordTiming(
        paths: paths,
        schemaVersion: session.database.userVersion,
        durationMs: stopwatch.elapsedMilliseconds,
      );
      return session;
    } on BootstrapAuthException {
      await _recordPasswordTiming(
        paths: paths,
        schemaVersion: currentSchemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.authFailed,
      );
      rethrow;
    } on BootstrapDataException {
      await _recordPasswordTiming(
        paths: paths,
        schemaVersion: currentSchemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.ioFailed,
      );
      rethrow;
    } on Object {
      await _recordPasswordTiming(
        paths: paths,
        schemaVersion: currentSchemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.unknown,
      );
      rethrow;
    }
  }

  /// Membuka sesi dengan recovery key.
  Future<AppSession> unlockWithRecoveryKey({
    required AppDataPaths paths,
    required String recoveryKey,
  }) => _unlock(paths: paths, slot: kSlotRecovery, secret: recoveryKey);

  /// Mengganti kata sandi admin tanpa mengenkripsi ulang database.
  Future<void> changeAdminPassword({
    required AppDataPaths paths,
    required String oldPassword,
    required String newPassword,
  }) async {
    _validateNewPassword(newPassword);
    final meta = await _loadMeta(paths);
    try {
      final changed = await const AuthMetaService().changePassword(
        meta: meta,
        oldPassword: oldPassword,
        newPassword: newPassword,
      );
      await saveAuthMetaAtomically(paths.authMetaPath, changed);
    } on AuthenticationFailedException {
      throw const BootstrapAuthException(
        'Kata sandi lama salah. Coba lagi dengan hati-hati.',
      );
    } on AuthMetaException {
      throw const BootstrapDataException(
        'Data kunci toko tidak terbaca. Jangan hapus berkas aplikasi.',
      );
    }
  }

  /// Mengatur ulang kata sandi admin dengan recovery key.
  ///
  /// DEK tetap sama: hanya slot `admin` dan `recovery` dibungkus ulang, database
  /// tidak dienkripsi ulang.
  Future<void> resetAdminPasswordWithRecoveryKey({
    required AppDataPaths paths,
    required String recoveryKey,
    required String newPassword,
  }) async {
    _validateNewPassword(newPassword);
    final normalized = normalizeRecoveryKey(recoveryKey);
    final meta = await _loadMeta(paths);
    final service = const AuthMetaService();
    Uint8List dek;
    try {
      dek = await service.unwrapDek(
        meta: meta,
        slot: kSlotRecovery,
        secret: normalized,
      );
    } on AuthenticationFailedException {
      throw const BootstrapAuthException(
        'Kunci pemulihan salah. Periksa kembali catatan Anda.',
      );
    }
    try {
      final rewrapped = await service.create(
        adminPassword: newPassword,
        recoveryKey: normalized,
        dek: dek,
        iterations: meta.kdfParams.iterations,
      );
      await saveAuthMetaAtomically(paths.authMetaPath, rewrapped);
    } on AuthMetaException {
      throw const BootstrapDataException(
        'Data kunci toko tidak terbaca. Jangan hapus berkas aplikasi.',
      );
    } finally {
      dek.fillRange(0, dek.length, 0);
    }
  }

  Future<AppSession> _unlock({
    required AppDataPaths paths,
    required String slot,
    required String secret,
  }) async {
    if (secret.isEmpty) {
      throw const BootstrapAuthException(
        'Isi kata sandi atau kunci pemulihan terlebih dahulu.',
      );
    }
    var effectiveSecret = secret;
    if (slot == kSlotRecovery) {
      try {
        effectiveSecret = normalizeRecoveryKey(secret);
      } on RecoveryKeyFormatException {
        throw const BootstrapAuthException(
          'Kunci pemulihan harus 25 karakter, boleh dengan tanda hubung.',
        );
      }
    }
    final meta = await _loadMeta(paths);
    final service = const AuthMetaService();
    Uint8List dek;
    try {
      dek = await service.unwrapDek(
        meta: meta,
        slot: slot,
        secret: effectiveSecret,
      );
    } on AuthenticationFailedException {
      throw BootstrapAuthException(
        slot == kSlotRecovery
            ? 'Kunci pemulihan salah. Periksa kembali catatan Anda.'
            : 'Kata sandi salah. Coba lagi dengan hati-hati.',
      );
    } on AuthMetaException {
      throw const BootstrapDataException(
        'Data kunci toko tidak terbaca. Jangan hapus berkas aplikasi.',
      );
    }

    Database? db;
    try {
      db = openDb(paths.databasePath, dekHex: _toHex(dek));
      migrate(db);
      final storeName = _readSetting(db, 'store_name') ?? 'Toko';
      final storeTimezone =
          _readSetting(db, 'store_timezone') ?? kDefaultStoreTimezone;
      final adminStaffId = _readAdminStaffId(db);
      return AppSession._(
        db,
        dek,
        storeName: storeName,
        storeTimezone: storeTimezone,
        adminStaffId: adminStaffId,
      );
    } catch (error) {
      if (db != null) {
        try {
          db.close();
        } catch (_) {
          // Sudah tertutup; DEK tetap dibersihkan di bawah.
        }
      }
      dek.fillRange(0, dek.length, 0);
      if (error is BootstrapException) {
        rethrow;
      }
      throw const BootstrapDataException(
        'Database toko tidak dapat dibuka. Coba lagi atau pulihkan dari backup.',
      );
    }
  }

  Future<void> _recordPasswordTiming({
    required AppDataPaths paths,
    required int schemaVersion,
    required int durationMs,
    DiagnosticErrorCode? errorCode,
  }) async {
    try {
      await (diagnostics ?? DiagnosticLogService(directory: paths.directory))
          .record(
            eventCode: 'kdf_pwd_timing',
            schemaVersion: schemaVersion,
            durationMs: durationMs,
            errorCode: errorCode,
          );
    } on Object {
      // Kegagalan log tidak boleh menggagalkan login.
    }
  }

  Future<AuthMeta> _loadMeta(AppDataPaths paths) async {
    try {
      return await loadAuthMeta(paths.authMetaPath);
    } on AuthMetaException {
      throw const BootstrapDataException(
        'Data kunci toko tidak terbaca. Jangan hapus berkas aplikasi.',
      );
    }
  }

  _SeedResult _seedStore({
    required Database db,
    required UuidV7Generator ids,
    required String now,
    required String storeName,
    required String storeTimezone,
    required PinRecord? adminPinRecord,
  }) {
    final warehouseId = ids.nextId();
    final adminStaffId = ids.nextId();
    db.execute(
      'INSERT INTO warehouses (id, name, is_default, is_active, created_at, '
      'updated_at) VALUES (?, ?, 1, 1, ?, ?)',
      [warehouseId, kDefaultWarehouseName, now, now],
    );
    _writeSetting(db, ids: ids, now: now, key: 'store_name', value: storeName);
    _writeSetting(
      db,
      ids: ids,
      now: now,
      key: 'store_timezone',
      value: storeTimezone,
    );
    _writeSetting(
      db,
      ids: ids,
      now: now,
      key: 'device_code',
      value: _newDeviceCode(ids),
    );
    _writeSetting(db, ids: ids, now: now, key: 'last_invoice_seq', value: '0');

    final pinSalt = adminPinRecord == null
        ? ''
        : base64Encode(adminPinRecord.salt);
    final pinHash = adminPinRecord == null
        ? ''
        : base64Encode(adminPinRecord.hash);
    db.execute(
      'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
      'failed_attempts, locked_until, is_active, created_at, updated_at) '
      "VALUES (?, 'Admin', 'admin', ?, ?, 0, NULL, 1, ?, ?)",
      [adminStaffId, pinHash, pinSalt, now, now],
    );
    db.execute(
      'INSERT INTO audit_log (id, event_type, entity_type, entity_id, '
      'actor_id, approved_by, details, created_at) '
      "VALUES (?, 'setup', 'store', ?, ?, NULL, ?, ?)",
      [ids.nextId(), warehouseId, adminStaffId, storeName, now],
    );
    if (adminPinRecord != null) {
      adminPinRecord.hash.fillRange(0, adminPinRecord.hash.length, 0);
    }
    return _SeedResult(warehouseId: warehouseId, adminStaffId: adminStaffId);
  }

  void _writeSetting(
    Database db, {
    required UuidV7Generator ids,
    required String now,
    required String key,
    required String value,
  }) {
    db.execute(
      'INSERT INTO settings (id, "key", value, updated_at) '
      'VALUES (?, ?, ?, ?) '
      'ON CONFLICT("key") DO UPDATE SET value = ?, updated_at = ?',
      [ids.nextId(), key, value, now, value, now],
    );
  }

  String _newDeviceCode(UuidV7Generator ids) =>
      ids.nextId().replaceAll('-', '').substring(0, 4).toUpperCase();

  String? _readSetting(Database db, String key) {
    final rows = db.select('SELECT value FROM settings WHERE "key" = ?', [key]);
    if (rows.isEmpty) {
      return null;
    }
    return rows.first['value'] as String;
  }

  String? _readAdminStaffId(Database db) {
    final rows = db.select(
      "SELECT id FROM staff_users WHERE role = 'admin' AND is_active = 1 "
      'ORDER BY created_at, id LIMIT 1',
    );
    if (rows.isEmpty) {
      return null;
    }
    return rows.first['id'] as String;
  }

  void _validateNewPassword(String password) {
    if (password.length < 8) {
      throw const BootstrapStateException(
        'Kata sandi baru minimal 8 karakter.',
      );
    }
  }

  String _canonicalTimezone(String value) {
    final offset = StoreOffset.parse(value);
    final minutes = offset.minutes;
    final sign = minutes < 0 ? '-' : '+';
    final absolute = minutes.abs();
    final hours = (absolute ~/ 60).toString().padLeft(2, '0');
    final remainder = (absolute % 60).toString().padLeft(2, '0');
    return '$sign$hours:$remainder';
  }

  Future<void> _deleteStoreFiles(AppDataPaths paths) async {
    final candidates = <String>[
      paths.databasePath,
      paths.databaseWalPath,
      paths.databaseShmPath,
      '${paths.databasePath}-journal',
      paths.authMetaPath,
      '${paths.authMetaPath}.tmp',
    ];
    for (final path in candidates) {
      try {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {
        // Pembersihan gagal tidak boleh menimpa pesan error utama.
      }
    }
  }
}

final class _SeedResult {
  const _SeedResult({required this.warehouseId, required this.adminStaffId});

  final String warehouseId;
  final String adminStaffId;
}

Uint8List _randomBytes(int length) {
  final random = Random.secure();
  final bytes = Uint8List(length);
  try {
    for (var index = 0; index < length; index++) {
      bytes[index] = random.nextInt(256);
    }
    return bytes;
  } catch (_) {
    bytes.fillRange(0, bytes.length, 0);
    rethrow;
  }
}

String _toHex(List<int> bytes) =>
    bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
