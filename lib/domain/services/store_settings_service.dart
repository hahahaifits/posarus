/// Facade baca/tulis `settings` toko + keamanan admin untuk layar Pengaturan.
///
/// Semua query baca memakai [selectQuery]. UI tidak boleh mengimpor `core/db/`;
/// DEK, password, PIN, dan recovery key tidak pernah dikembalikan dari sini.
library;

import '../../core/db/database.dart';
import '../../core/crypto/pin_service.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import '../../core/utils/invoice_gen.dart';
import '../queries/query_support.dart';
import 'app_bootstrap.dart';
import 'diagnostic_log_service.dart';
import 'service_support.dart';
import 'staff_pin_service.dart';

/// Key `settings` untuk nama toko.
const String kSettingStoreName = 'store_name';

/// Key `settings` untuk zona waktu toko.
const String kSettingStoreTimezone = 'store_timezone';

/// Key `settings` opsional untuk nomor HP toko.
const String kSettingStorePhone = 'store_phone';

/// Key `settings` opsional untuk catatan kaki struk.
const String kSettingReceiptFooter = 'receipt_footer';

/// Key `settings` identitas perangkat.
const String kSettingDeviceId = 'device_id';

/// Key `settings` waktu cadangan terakhir (UTC ISO-8601).
const String kSettingLastBackupAt = 'last_backup_at';

/// Key `settings` nama berkas cadangan terakhir.
const String kSettingLastBackupFile = 'last_backup_file';

/// Batas panjang catatan kaki struk.
const int kReceiptFooterMaxLength = 200;

/// Profil toko + info sistem yang dibaca dari `settings`.
final class StoreProfile {
  const StoreProfile({
    required this.storeName,
    required this.storeTimezone,
    required this.storePhone,
    required this.receiptFooter,
    required this.deviceId,
    required this.schemaVersion,
    this.lastBackupAt,
    this.lastBackupFile,
  });

  /// Nama toko.
  final String storeName;

  /// Zona waktu toko (offset tetap, mis. `+07:00`).
  final String storeTimezone;

  /// Nomor HP toko ternormalisasi `628...` atau string kosong.
  final String storePhone;

  /// Catatan kaki struk atau string kosong.
  final String receiptFooter;

  /// UUIDv7 lokal per perangkat.
  final String deviceId;

  /// `PRAGMA user_version` DB saat dibaca.
  final int schemaVersion;

  /// Waktu cadangan terakhir, bila pernah dibuat.
  final DateTime? lastBackupAt;

  /// Nama berkas cadangan terakhir, bila pernah dibuat.
  final String? lastBackupFile;

  /// True bila nomor HP toko diisi.
  bool get hasStorePhone => storePhone.isNotEmpty;

  /// True bila catatan kaki struk diisi.
  bool get hasReceiptFooter => receiptFooter.isNotEmpty;
}

/// Kesalahan pengaturan dengan pesan aman untuk UI.
class SettingsException implements Exception {
  const SettingsException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Nilai pengaturan tidak valid.
class SettingsValidationException extends SettingsException {
  const SettingsValidationException(super.message);
}

/// Urutan/status sesi tidak mendukung operasi.
class SettingsStateException extends SettingsException {
  const SettingsStateException(super.message);
}

/// Data pengaturan tidak dapat dibaca/ditulis.
class SettingsDataException extends SettingsException {
  const SettingsDataException(super.message);
}

/// Layanan pengaturan toko, identitas struk, dan keamanan admin.
class StoreSettingsService {
  const StoreSettingsService({
    this.bootstrap = const AppBootstrap(),
    this.staffPinService = const StaffPinService(),
    this.diagnostics,
    this.clock,
  });

  /// Layanan kunci untuk ganti kata sandi admin.
  final AppBootstrap bootstrap;

  /// Layanan PIN staf (dapat diganti versi cepat di tes).
  final StaffPinService staffPinService;

  /// Log diagnostik; bila null dibuat dari folder data saat diperlukan.
  final DiagnosticLogService? diagnostics;

  /// Jam yang dapat diinjeksi.
  final Clock? clock;

  /// Membaca profil toko; membuat `device_id` sekali bila belum ada.
  Future<StoreProfile> readProfile({
    required AppSession session,
    required AppDataPaths paths,
  }) async {
    final db = session.database;
    final rows = selectQuery(
      db,
      'SELECT "key", value FROM settings WHERE "key" IN (?, ?, ?, ?, ?, ?, ?)',
      const <Object?>[
        kSettingStoreName,
        kSettingStoreTimezone,
        kSettingStorePhone,
        kSettingReceiptFooter,
        kSettingDeviceId,
        kSettingLastBackupAt,
        kSettingLastBackupFile,
      ],
    );
    final values = <String, String>{
      for (final row in rows) row['key'] as String: row['value'] as String,
    };
    var deviceId = values[kSettingDeviceId] ?? '';
    if (!isUuidV7(deviceId)) {
      deviceId = _generateId();
      final now = _nowIso();
      db.inTransaction(() {
        upsertSetting(
          db,
          ids: _ids(),
          key: kSettingDeviceId,
          value: deviceId,
          updatedAt: now,
        );
      });
    }
    final lastAt = _parseUtc(values[kSettingLastBackupAt]);
    final lastFile = (values[kSettingLastBackupFile] ?? '').trim();
    return StoreProfile(
      storeName: (values[kSettingStoreName] ?? 'Toko').trim(),
      storeTimezone: values[kSettingStoreTimezone] ?? kDefaultStoreTimezone,
      storePhone: (values[kSettingStorePhone] ?? '').trim(),
      receiptFooter: values[kSettingReceiptFooter] ?? '',
      deviceId: deviceId,
      schemaVersion: db.userVersion,
      lastBackupAt: lastAt,
      lastBackupFile: lastFile.isEmpty ? null : lastFile,
    );
  }

  /// Mengubah nama toko dan zona waktu sekaligus dalam satu transaksi.
  Future<StoreProfile> updateStoreProfile({
    required AppSession session,
    required AppDataPaths paths,
    required String storeName,
    required String storeTimezone,
  }) async {
    final normalizedName = storeName.trim();
    if (normalizedName.isEmpty) {
      throw const SettingsValidationException('Nama toko tidak boleh kosong.');
    }
    if (normalizedName.length > 80) {
      throw const SettingsValidationException('Nama toko terlalu panjang.');
    }
    final normalizedTimezone = _canonicalTimezone(storeTimezone);
    final stopwatch = Stopwatch()..start();
    final updatedAt = _nowIso();
    final ids = _ids();
    try {
      session.database.inTransaction(() {
        upsertSetting(
          session.database,
          ids: ids,
          key: kSettingStoreName,
          value: normalizedName,
          updatedAt: updatedAt,
        );
        upsertSetting(
          session.database,
          ids: ids,
          key: kSettingStoreTimezone,
          value: normalizedTimezone,
          updatedAt: updatedAt,
        );
      });
      session.updateStoreProfile(
        storeName: normalizedName,
        storeTimezone: normalizedTimezone,
      );
    } on Object {
      throw const SettingsDataException(
        'Profil toko gagal disimpan. Coba lagi.',
      );
    }
    await _recordSettingsUpdate(
      paths: paths,
      schemaVersion: session.database.userVersion,
      stopwatch: stopwatch,
    );
    return readProfile(session: session, paths: paths);
  }

  /// Mengubah nama toko dan memperbarui sesi.
  Future<StoreProfile> updateStoreName({
    required AppSession session,
    required AppDataPaths paths,
    required String storeName,
  }) async {
    final normalized = storeName.trim();
    if (normalized.isEmpty) {
      throw const SettingsValidationException('Nama toko tidak boleh kosong.');
    }
    if (normalized.length > 80) {
      throw const SettingsValidationException('Nama toko terlalu panjang.');
    }
    final stopwatch = Stopwatch()..start();
    final startedAt = _nowIso();
    try {
      session.database.inTransaction(() {
        upsertSetting(
          session.database,
          ids: _ids(),
          key: kSettingStoreName,
          value: normalized,
          updatedAt: startedAt,
        );
      });
      session.updateStoreProfile(
        storeName: normalized,
        storeTimezone: session.storeTimezone,
      );
    } on Object {
      throw const SettingsDataException('Nama toko gagal disimpan. Coba lagi.');
    }
    await _recordSettingsUpdate(
      paths: paths,
      schemaVersion: session.database.userVersion,
      stopwatch: stopwatch,
    );
    return readProfile(session: session, paths: paths);
  }

  /// Mengubah zona waktu toko dan memperbarui sesi.
  Future<StoreProfile> updateStoreTimezone({
    required AppSession session,
    required AppDataPaths paths,
    required String storeTimezone,
  }) async {
    final normalized = _canonicalTimezone(storeTimezone);
    final stopwatch = Stopwatch()..start();
    final updatedAt = _nowIso();
    try {
      session.database.inTransaction(() {
        upsertSetting(
          session.database,
          ids: _ids(),
          key: kSettingStoreTimezone,
          value: normalized,
          updatedAt: updatedAt,
        );
      });
      session.updateStoreProfile(
        storeName: session.storeName,
        storeTimezone: normalized,
      );
    } on Object {
      throw const SettingsDataException(
        'Zona waktu gagal disimpan. Coba lagi.',
      );
    }
    await _recordSettingsUpdate(
      paths: paths,
      schemaVersion: session.database.userVersion,
      stopwatch: stopwatch,
    );
    return readProfile(session: session, paths: paths);
  }

  /// Menyimpan identitas struk opsional (`store_phone`, `receipt_footer`).
  Future<StoreProfile> updateReceiptProfile({
    required AppSession session,
    required AppDataPaths paths,
    required String storePhone,
    required String receiptFooter,
  }) async {
    final normalizedPhone = normalizeStorePhone(storePhone);
    final normalizedFooter = receiptFooter.trim();
    if (normalizedFooter.runes.length > kReceiptFooterMaxLength) {
      throw const SettingsValidationException(
        'Catatan kaki struk maksimal 200 karakter.',
      );
    }
    final stopwatch = Stopwatch()..start();
    final updatedAt = _nowIso();
    final ids = _ids();
    try {
      session.database.inTransaction(() {
        upsertSetting(
          session.database,
          ids: ids,
          key: kSettingStorePhone,
          value: normalizedPhone,
          updatedAt: updatedAt,
        );
        upsertSetting(
          session.database,
          ids: ids,
          key: kSettingReceiptFooter,
          value: normalizedFooter,
          updatedAt: updatedAt,
        );
      });
    } on Object {
      throw const SettingsDataException(
        'Identitas struk gagal disimpan. Coba lagi.',
      );
    }
    await _recordSettingsUpdate(
      paths: paths,
      schemaVersion: session.database.userVersion,
      stopwatch: stopwatch,
    );
    return readProfile(session: session, paths: paths);
  }

  /// Mencatat waktu/nama berkas backup yang berhasil dibuat.
  Future<void> recordBackup({
    required AppSession session,
    required DateTime createdAtUtc,
    required String fileName,
  }) async {
    final name = fileName.trim();
    if (name.isEmpty) {
      throw const SettingsValidationException(
        'Nama berkas cadangan tidak valid.',
      );
    }
    final db = session.database;
    final updatedAt = formatUtcIso8601(createdAtUtc);
    final ids = _ids();
    db.inTransaction(() {
      upsertSetting(
        db,
        ids: ids,
        key: kSettingLastBackupAt,
        value: updatedAt,
        updatedAt: updatedAt,
      );
      upsertSetting(
        db,
        ids: ids,
        key: kSettingLastBackupFile,
        value: name,
        updatedAt: updatedAt,
      );
    });
  }

  /// Status PIN admin tanpa menampilkan PIN.
  Future<StaffPinStatus> readAdminPinStatus({
    required AppSession session,
  }) async {
    final staffId = session.adminStaffId;
    if (staffId == null) {
      return const StaffPinStatus(hasPin: false, failedAttempts: 0);
    }
    try {
      return await staffPinService.readStatus(
        db: session.database,
        staffId: staffId,
      );
    } on StaffPinDataException catch (error) {
      throw SettingsDataException(error.message);
    } on Object {
      throw const SettingsDataException(
        'Status PIN admin tidak dapat dibaca. Coba lagi.',
      );
    }
  }

  /// Mengatur atau mengganti PIN admin.
  Future<void> setAdminPin({
    required AppSession session,
    required AppDataPaths paths,
    required String pin,
  }) async {
    final staffId = session.adminStaffId;
    if (staffId == null) {
      throw const SettingsStateException(
        'Akun admin tidak dikenal. Masuk kembali sebagai admin.',
      );
    }
    final stopwatch = Stopwatch()..start();
    var schemaVersion = session.database.userVersion;
    try {
      await staffPinService.setPin(
        db: session.database,
        staffId: staffId,
        pin: pin,
      );
    } on PinFormatException {
      await _recordTiming(
        paths: paths,
        eventCode: 'kdf_pin_timing',
        schemaVersion: schemaVersion,
        stopwatch: stopwatch,
        errorCode: DiagnosticErrorCode.unknown,
      );
      throw const SettingsValidationException('PIN admin harus 4-6 angka.');
    } on StaffPinDataException catch (error) {
      await _recordTiming(
        paths: paths,
        eventCode: 'kdf_pin_timing',
        schemaVersion: schemaVersion,
        stopwatch: stopwatch,
        errorCode: DiagnosticErrorCode.unknown,
      );
      throw SettingsDataException(error.message);
    } on Object {
      await _recordTiming(
        paths: paths,
        eventCode: 'kdf_pin_timing',
        schemaVersion: schemaVersion,
        stopwatch: stopwatch,
        errorCode: DiagnosticErrorCode.unknown,
      );
      throw const SettingsDataException('PIN admin gagal disimpan. Coba lagi.');
    }
    schemaVersion = session.database.userVersion;
    await _recordTiming(
      paths: paths,
      eventCode: 'kdf_pin_timing',
      schemaVersion: schemaVersion,
      stopwatch: stopwatch,
    );
  }

  /// Membuka kunci PIN admin setelah admin terautentikasi.
  Future<void> unlockAdminPin({
    required AppSession session,
    required AppDataPaths paths,
  }) async {
    final staffId = session.adminStaffId;
    if (staffId == null) {
      throw const SettingsStateException(
        'Akun admin tidak dikenal. Masuk kembali sebagai admin.',
      );
    }
    final schemaVersion = session.database.userVersion;
    try {
      await staffPinService.unlockPin(db: session.database, staffId: staffId);
    } on StaffPinDataException catch (error) {
      throw SettingsDataException(error.message);
    } on Object {
      throw const SettingsDataException(
        'Kunci PIN admin gagal dibuka. Coba lagi.',
      );
    }
    await _record(
      paths: paths,
      eventCode: 'pin_unlocked',
      schemaVersion: schemaVersion,
    );
  }

  /// Mengganti kata sandi admin tanpa mengenkripsi ulang DB.
  Future<void> changeAdminPassword({
    required AppDataPaths paths,
    required int schemaVersion,
    required String oldPassword,
    required String newPassword,
  }) async {
    final stopwatch = Stopwatch()..start();
    try {
      await bootstrap.changeAdminPassword(
        paths: paths,
        oldPassword: oldPassword,
        newPassword: newPassword,
      );
    } on BootstrapAuthException {
      await _recordTiming(
        paths: paths,
        eventCode: 'kdf_pwd_timing',
        schemaVersion: schemaVersion,
        stopwatch: stopwatch,
        errorCode: DiagnosticErrorCode.authFailed,
      );
      rethrow;
    } on BootstrapException {
      await _recordTiming(
        paths: paths,
        eventCode: 'kdf_pwd_timing',
        schemaVersion: schemaVersion,
        stopwatch: stopwatch,
        errorCode: DiagnosticErrorCode.ioFailed,
      );
      rethrow;
    } on Object {
      await _recordTiming(
        paths: paths,
        eventCode: 'kdf_pwd_timing',
        schemaVersion: schemaVersion,
        stopwatch: stopwatch,
        errorCode: DiagnosticErrorCode.unknown,
      );
      throw const SettingsDataException(
        'Kata sandi admin gagal diganti. Coba lagi.',
      );
    }
    await _recordTiming(
      paths: paths,
      eventCode: 'kdf_pwd_timing',
      schemaVersion: schemaVersion,
      stopwatch: stopwatch,
    );
  }

  Future<void> _recordSettingsUpdate({
    required AppDataPaths paths,
    required int schemaVersion,
    required Stopwatch stopwatch,
  }) => _recordTiming(
    paths: paths,
    eventCode: 'settings_updated',
    schemaVersion: schemaVersion,
    stopwatch: stopwatch,
  );

  Future<void> _recordTiming({
    required AppDataPaths paths,
    required String eventCode,
    required int schemaVersion,
    required Stopwatch stopwatch,
    DiagnosticErrorCode? errorCode,
  }) => _record(
    paths: paths,
    eventCode: eventCode,
    schemaVersion: schemaVersion,
    durationMs: stopwatch.elapsedMilliseconds,
    errorCode: errorCode,
  );

  Future<void> _record({
    required AppDataPaths paths,
    required String eventCode,
    required int schemaVersion,
    int? durationMs,
    DiagnosticErrorCode? errorCode,
  }) async {
    try {
      await (diagnostics ??
              DiagnosticLogService(directory: paths.directory, clock: clock))
          .record(
            eventCode: eventCode,
            schemaVersion: schemaVersion,
            durationMs: durationMs,
            errorCode: errorCode,
          );
    } on Object {
      // Kegagalan log tidak boleh menggagalkan operasi pengaturan.
    }
  }

  UuidV7Generator _ids() => UuidV7Generator(clock: clock ?? Clock());

  String _generateId() => generateUuidV7(clock: clock);

  String _nowIso() => formatUtcIso8601((clock ?? Clock()).nowUtc());

  String _canonicalTimezone(String value) {
    final StoreOffset offset;
    try {
      offset = StoreOffset.parse(value);
    } on ArgumentError {
      throw const SettingsValidationException(
        'Zona waktu toko tidak valid. Pilih WIB, WITA, atau WIT.',
      );
    }
    final minutes = offset.minutes;
    if (minutes < -12 * 60 || minutes > 14 * 60) {
      throw const SettingsValidationException(
        'Zona waktu toko di luar jangkauan yang wajar.',
      );
    }
    final sign = minutes < 0 ? '-' : '+';
    final absolute = minutes.abs();
    final hours = (absolute ~/ 60).toString().padLeft(2, '0');
    final remainder = (absolute % 60).toString().padLeft(2, '0');
    return '$sign$hours:$remainder';
  }
}

/// Menormalkan nomor HP toko ke `628...`.
///
/// Menerima awalan `08`, `628`, atau `+628` (spasi/tanda hubung boleh).
/// String kosong berarti "tidak diisi".
String normalizeStorePhone(String input) {
  var text = input.trim();
  if (text.isEmpty) {
    return '';
  }
  text = text.replaceAll(RegExp(r'[\s\-().]'), '');
  if (text.startsWith('+')) {
    text = text.substring(1);
  }
  if (text.startsWith('0')) {
    text = '62${text.substring(1)}';
  }
  if (!RegExp(r'^628[0-9]{7,11}$').hasMatch(text)) {
    throw const SettingsValidationException(
      'Nomor HP toko harus diawali 08, 628, atau +628 dan berisi angka.',
    );
  }
  return text;
}

DateTime? _parseUtc(String? value) {
  if (value == null || value.trim().isEmpty) {
    return null;
  }
  final parsed = DateTime.tryParse(value);
  return parsed?.toUtc();
}
