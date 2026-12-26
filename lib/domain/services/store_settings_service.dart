/// Facade baca/tulis `settings` toko + keamanan admin untuk layar Pengaturan.
///
/// Semua query baca memakai [selectQuery]. UI tidak boleh mengimpor `core/db/`;
/// DEK, password, PIN, dan recovery key tidak pernah dikembalikan dari sini.
library;

import 'package:sqlite3/sqlite3.dart';

import '../../core/crypto/pin_service.dart';
import '../../core/db/database.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import '../../core/utils/invoice_gen.dart';
import '../queries/query_support.dart';
import 'app_bootstrap.dart';
import 'diagnostic_log_service.dart';
import 'receipt_template.dart';
import 'service_support.dart';
import 'session_guard.dart';
import 'staff_pin_service.dart';
import 'staff_roles.dart';

/// Key `settings` untuk nama toko.
const String kSettingStoreName = 'store_name';

/// Key `settings` untuk zona waktu toko.
const String kSettingStoreTimezone = 'store_timezone';

/// Key `settings` opsional untuk nomor HP toko.
const String kSettingStorePhone = 'store_phone';

/// Key `settings` opsional untuk catatan kaki struk.
const String kSettingReceiptFooter = 'receipt_footer';

/// Key `settings` opsional untuk alamat toko di struk.
const String kSettingStoreAddress = 'store_address';

/// Key `settings` opsional untuk email toko di struk.
const String kSettingStoreEmail = 'store_email';

/// Key `settings` opsional untuk tautan/website toko di struk.
const String kSettingStoreLink = 'store_link';

/// Key `settings` identitas perangkat.
const String kSettingDeviceId = 'device_id';

/// Key `settings` waktu cadangan terakhir (UTC ISO-8601).
const String kSettingLastBackupAt = 'last_backup_at';

/// Key `settings` nama berkas cadangan terakhir.
const String kSettingLastBackupFile = 'last_backup_file';

/// Key `settings` batas sesi perangkat `C&W` (menit), dibawa ke undangan.
const String kSettingCwSessionTimeout = 'cw_session_timeout_minutes';

/// Batas sesi `C&W` baku dan rentang yang diterima.
const int kCwSessionTimeoutDefaultMinutes = 15;
const int kCwSessionTimeoutMinMinutes = 1;
const int kCwSessionTimeoutMaxMinutes = 720;

/// Key `settings` mode cadangan otomatis (`off`/`daily`/`weekly`/`monthly`/
/// `custom`).
const String kSettingAutoBackupMode = 'auto_backup_mode';

/// Key `settings` jumlah hari untuk mode cadangan otomatis `custom`.
const String kSettingAutoBackupCustomDays = 'auto_backup_custom_days';

/// Key `settings` waktu cadangan otomatis terakhir berjalan (UTC ISO-8601).
const String kSettingAutoBackupLastRunAt = 'auto_backup_last_run_at';

/// Key `settings` mode retensi cadangan (`off`/`count`/`days`).
const String kSettingBackupRetentionMode = 'backup_retention_mode';

/// Key `settings` nilai retensi cadangan (jumlah berkas atau jumlah hari).
const String kSettingBackupRetentionValue = 'backup_retention_value';

/// Key `settings` penanda aturan retensi sudah disetujui admin.
const String kSettingBackupRetentionAuthorized = 'backup_retention_authorized';

/// Batas panjang catatan kaki struk.
const int kReceiptFooterMaxLength = 200;

/// Batas bawah jumlah hari cadangan otomatis mode `custom`.
const int kAutoBackupMinCustomDays = 1;

/// Batas atas jumlah hari cadangan otomatis mode `custom`.
const int kAutoBackupMaxCustomDays = 365;

/// Mode jadwal cadangan otomatis yang disimpan di `settings`.
enum AutoBackupMode {
  off('off'),
  daily('daily'),
  weekly('weekly'),
  monthly('monthly'),
  custom('custom');

  const AutoBackupMode(this.value);

  /// Nilai yang ditulis ke `settings.auto_backup_mode`.
  final String value;

  /// Nama mode yang ramah untuk UI.
  String get label => switch (this) {
    AutoBackupMode.off => 'Mati',
    AutoBackupMode.daily => 'Harian',
    AutoBackupMode.weekly => 'Mingguan',
    AutoBackupMode.monthly => 'Bulanan',
    AutoBackupMode.custom => 'Custom',
  };

  /// Jarak hari tetap untuk mode non-custom; `null` untuk `off`/`custom`.
  int? get fixedIntervalDays => switch (this) {
    AutoBackupMode.off => null,
    AutoBackupMode.daily => 1,
    AutoBackupMode.weekly => 7,
    AutoBackupMode.monthly => 30,
    AutoBackupMode.custom => null,
  };

  /// Membaca nilai `settings`, kembali ke [off] bila tidak dikenal.
  static AutoBackupMode fromValue(String? value) {
    for (final mode in AutoBackupMode.values) {
      if (mode.value == value) {
        return mode;
      }
    }
    return AutoBackupMode.off;
  }
}

/// Konfigurasi cadangan otomatis.
final class AutoBackupConfig {
  const AutoBackupConfig({
    this.mode = AutoBackupMode.off,
    this.customDays = kAutoBackupMaxCustomDays,
  });

  /// Mode jadwal.
  final AutoBackupMode mode;

  /// Jumlah hari untuk mode [AutoBackupMode.custom].
  final int customDays;

  /// True bila cadangan otomatis aktif.
  bool get isEnabled => mode != AutoBackupMode.off;

  /// Jarak hari antar cadangan; `null` bila cadangan otomatis mati.
  int? get intervalDays =>
      mode == AutoBackupMode.custom ? customDays : mode.fixedIntervalDays;

  /// Salinan dengan nilai yang diganti.
  AutoBackupConfig copyWith({AutoBackupMode? mode, int? customDays}) =>
      AutoBackupConfig(
        mode: mode ?? this.mode,
        customDays: customDays ?? this.customDays,
      );
}

/// Mode retensi (pembersihan) berkas cadangan lama.
enum BackupRetentionMode {
  off('off'),
  count('count'),
  days('days');

  const BackupRetentionMode(this.value);

  /// Nilai yang ditulis ke `settings.backup_retention_mode`.
  final String value;

  /// Nama mode yang ramah untuk UI.
  String get label => switch (this) {
    BackupRetentionMode.off => 'Mati',
    BackupRetentionMode.count => 'Simpan N cadangan terbaru',
    BackupRetentionMode.days => 'Hapus lebih tua dari N hari',
  };

  /// Membaca nilai `settings`, kembali ke [off] bila tidak dikenal.
  static BackupRetentionMode fromValue(String? value) {
    for (final mode in BackupRetentionMode.values) {
      if (mode.value == value) {
        return mode;
      }
    }
    return BackupRetentionMode.off;
  }
}

/// Konfigurasi retensi berkas cadangan.
final class BackupRetentionConfig {
  const BackupRetentionConfig({
    this.mode = BackupRetentionMode.off,
    this.value = 1,
  });

  /// Mode retensi.
  final BackupRetentionMode mode;

  /// Jumlah berkas (`count`) atau jumlah hari (`days`).
  final int value;

  /// True bila pembersihan otomatis diaktifkan.
  bool get isEnabled => mode != BackupRetentionMode.off;
}

/// Ringkasan konfigurasi cadangan otomatis + retensi.
final class BackupAutomationSettings {
  const BackupAutomationSettings({
    required this.autoBackup,
    required this.retention,
    required this.retentionAuthorized,
    this.lastAutoBackupAt,
    this.lastBackupAt,
    this.lastBackupFile,
  });

  /// Jadwal cadangan otomatis.
  final AutoBackupConfig autoBackup;

  /// Aturan retensi berkas cadangan.
  final BackupRetentionConfig retention;

  /// True bila admin sudah menyetujui aturan retensi yang tersimpan.
  final bool retentionAuthorized;

  /// Waktu cadangan otomatis terakhir berjalan.
  final DateTime? lastAutoBackupAt;

  /// Waktu cadangan terakhir (manual maupun otomatis).
  final DateTime? lastBackupAt;

  /// Nama berkas cadangan terakhir yang tercatat.
  final String? lastBackupFile;
}

/// Profil toko + info sistem yang dibaca dari `settings`.
final class StoreProfile {
  const StoreProfile({
    required this.storeName,
    required this.storeTimezone,
    required this.storePhone,
    required this.storeAddress,
    required this.storeEmail,
    required this.storeLink,
    required this.receiptFooter,
    required this.receiptTemplate,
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

  /// Alamat toko atau string kosong.
  final String storeAddress;

  /// Email toko atau string kosong.
  final String storeEmail;

  /// Tautan/website toko atau string kosong.
  final String storeLink;

  /// Catatan kaki struk atau string kosong.
  final String receiptFooter;

  /// Template struk: warna aksen, judul, dan urutan baris.
  final ReceiptTemplate receiptTemplate;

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

  /// Identitas toko yang dipakai templat struk.
  StoreReceiptIdentity get receiptIdentity => StoreReceiptIdentity(
    address: storeAddress,
    phone: storePhone,
    email: storeEmail,
    link: storeLink,
    footer: receiptFooter,
  );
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

/// Tindakan pengaturan butuh verifikasi/izin admin.
class SettingsAuthorizationException extends SettingsException {
  const SettingsAuthorizationException(super.message);
}

/// Tahap penyimpanan PIN admin yang dapat ditampilkan UI sebagai teks loading.
enum AdminPinSaveStage {
  /// PBKDF2 kata sandi admin (600.000 iterasi) sedang berjalan.
  verifyingPassword,

  /// Kata sandi benar; PBKDF2 PIN baru lalu penyimpanan sedang berjalan.
  savingPin,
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
    requireCapability(session, Capability.manageStoreProfile);
    final db = session.database;
    final rows = selectQuery(
      db,
      'SELECT "key", value FROM settings WHERE "key" IN '
      '(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      const <Object?>[
        kSettingStoreName,
        kSettingStoreTimezone,
        kSettingStorePhone,
        kSettingStoreAddress,
        kSettingStoreEmail,
        kSettingStoreLink,
        kSettingReceiptFooter,
        kSettingReceiptAccent,
        kSettingReceiptTitle,
        kSettingReceiptHeaderFields,
        kSettingReceiptMetaOrder,
        kSettingReceiptFooterFields,
        kSettingReceiptLogo,
        kSettingReceiptBlockOrder,
        kSettingReceiptFontFamily,
        kSettingReceiptFontSize,
        kSettingReceiptBold,
        kSettingReceiptItalic,
        kSettingReceiptAlignment,
        kSettingReceiptDivider,
        kSettingReceiptSectionSpacing,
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
      storeAddress: (values[kSettingStoreAddress] ?? '').trim(),
      storeEmail: (values[kSettingStoreEmail] ?? '').trim(),
      storeLink: (values[kSettingStoreLink] ?? '').trim(),
      receiptFooter: values[kSettingReceiptFooter] ?? '',
      receiptTemplate: ReceiptTemplate.fromValues(
        accentColor: values[kSettingReceiptAccent],
        title: values[kSettingReceiptTitle],
        headerFields: values[kSettingReceiptHeaderFields],
        metaOrder: values[kSettingReceiptMetaOrder],
        footerFields: values[kSettingReceiptFooterFields],
        logoBase64: values[kSettingReceiptLogo],
        blockOrder: values[kSettingReceiptBlockOrder],
        fontFamily: values[kSettingReceiptFontFamily],
        fontSize: values[kSettingReceiptFontSize],
        bold: values[kSettingReceiptBold],
        italic: values[kSettingReceiptItalic],
        alignment: values[kSettingReceiptAlignment],
        dividerStyle: values[kSettingReceiptDivider],
        sectionSpacing: values[kSettingReceiptSectionSpacing],
      ),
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
    requireCapability(session, Capability.manageStoreProfile);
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
    requireCapability(session, Capability.manageStoreProfile);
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
    requireCapability(session, Capability.manageStoreProfile);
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
    String? storeAddress,
    String? storeEmail,
    String? storeLink,
    ReceiptTemplate? template,
  }) async {
    requireCapability(session, Capability.manageStoreProfile);
    final normalizedPhone = normalizeStorePhone(storePhone);
    final normalizedFooter = receiptFooter.trim();
    if (normalizedFooter.runes.length > kReceiptFooterMaxLength) {
      throw const SettingsValidationException(
        'Catatan kaki struk maksimal 200 karakter.',
      );
    }
    final normalizedAddress = storeAddress?.trim();
    final normalizedEmail = storeEmail?.trim();
    final normalizedLink = storeLink?.trim();
    if (normalizedAddress != null &&
        normalizedAddress.runes.length > kReceiptStoreFieldMaxLength) {
      throw const SettingsValidationException(
        'Alamat toko maksimal 120 karakter.',
      );
    }
    if (normalizedEmail != null) {
      if (normalizedEmail.runes.length > kReceiptStoreFieldMaxLength) {
        throw const SettingsValidationException(
          'Email toko maksimal 120 karakter.',
        );
      }
      if (normalizedEmail.isNotEmpty &&
          !RegExp(
            r'^[^@\s]+@[^@\s]+\.[^@\s]+$',
          ).hasMatch(normalizedEmail)) {
        throw const SettingsValidationException(
          'Email toko belum valid. Contoh: toko@contoh.com.',
        );
      }
    }
    if (normalizedLink != null) {
      if (normalizedLink.runes.length > kReceiptStoreFieldMaxLength) {
        throw const SettingsValidationException(
          'Tautan toko maksimal 120 karakter.',
        );
      }
      if (normalizedLink.isNotEmpty &&
          !RegExp(r'^https?://\S+$').hasMatch(normalizedLink)) {
        throw const SettingsValidationException(
          'Tautan toko harus diawali http:// atau https://.',
        );
      }
    }
    final normalizedTemplate = template == null
        ? null
        : _validatedReceiptTemplate(template);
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
        if (normalizedAddress != null) {
          upsertSetting(
            session.database,
            ids: ids,
            key: kSettingStoreAddress,
            value: normalizedAddress,
            updatedAt: updatedAt,
          );
        }
        if (normalizedEmail != null) {
          upsertSetting(
            session.database,
            ids: ids,
            key: kSettingStoreEmail,
            value: normalizedEmail,
            updatedAt: updatedAt,
          );
        }
        if (normalizedLink != null) {
          upsertSetting(
            session.database,
            ids: ids,
            key: kSettingStoreLink,
            value: normalizedLink,
            updatedAt: updatedAt,
          );
        }
        if (normalizedTemplate != null) {
          _writeReceiptTemplate(
            session.database,
            ids: ids,
            template: normalizedTemplate,
            updatedAt: updatedAt,
          );
        }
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
    final currentIdentity = session.receiptIdentity;
    session.updateReceiptSettings(
      template: normalizedTemplate,
      identity: StoreReceiptIdentity(
        address: normalizedAddress ?? currentIdentity.address,
        phone: normalizedPhone,
        email: normalizedEmail ?? currentIdentity.email,
        link: normalizedLink ?? currentIdentity.link,
        footer: normalizedFooter,
      ),
    );
    return readProfile(session: session, paths: paths);
  }

  /// Memvalidasi judul dan merapikan urutan baris struk tanpa duplikat.
  ReceiptTemplate _validatedReceiptTemplate(ReceiptTemplate template) {
    final title = template.title.trim();
    if (title.isEmpty) {
      throw const SettingsValidationException('Judul struk tidak boleh kosong.');
    }
    if (title.runes.length > kReceiptTitleMaxLength) {
      throw const SettingsValidationException(
        'Judul struk maksimal 40 karakter.',
      );
    }
    final logo = template.logoBase64.trim();
    if (logo.length > kReceiptLogoMaxLength) {
      throw const SettingsValidationException(
        'Logo struk terlalu besar. Pakai gambar di bawah 150 KB.',
      );
    }
    return template.copyWith(
      title: title,
      logoBase64: logo,
      headerFields: List<ReceiptHeaderField>.unmodifiable(
        template.headerFields.toSet(),
      ),
      footerFields: List<ReceiptFooterField>.unmodifiable(
        template.footerFields.toSet(),
      ),
      blockOrder: _normalizedBlocks(template.blockOrder),
      fontSize: template.fontSize
          .clamp(kReceiptMinFontSize, kReceiptMaxFontSize)
          .toInt(),
      sectionSpacing: template.sectionSpacing
          .clamp(0, kReceiptMaxSectionSpacing)
          .toInt(),
    );
  }

  /// Urutan blok unik dan lengkap; blok yang hilang ditaruh di akhir.
  List<ReceiptBlock> _normalizedBlocks(List<ReceiptBlock> blocks) {
    final unique = <ReceiptBlock>[];
    for (final block in blocks) {
      if (!unique.contains(block)) unique.add(block);
    }
    for (final block in kReceiptDefaultBlockOrder) {
      if (!unique.contains(block)) unique.add(block);
    }
    return List<ReceiptBlock>.unmodifiable(unique);
  }

  /// Menyimpan kustomisasi tampilan struk (warna, judul, urutan baris).
  Future<StoreProfile> updateReceiptTemplate({
    required AppSession session,
    required AppDataPaths paths,
    required ReceiptTemplate template,
  }) async {
    requireCapability(session, Capability.manageStoreProfile);
    final normalized = _validatedReceiptTemplate(template);
    final stopwatch = Stopwatch()..start();
    final updatedAt = _nowIso();
    final ids = _ids();
    try {
      session.database.inTransaction(() {
        _writeReceiptTemplate(
          session.database,
          ids: ids,
          template: normalized,
          updatedAt: updatedAt,
        );
      });
    } on Object {
      throw const SettingsDataException(
        'Kustomisasi struk gagal disimpan. Coba lagi.',
      );
    }
    await _recordSettingsUpdate(
      paths: paths,
      schemaVersion: session.database.userVersion,
      stopwatch: stopwatch,
    );
    session.updateReceiptSettings(template: normalized);
    return readProfile(session: session, paths: paths);
  }

  void _writeReceiptTemplate(
    Database db, {
    required UuidV7Generator ids,
    required ReceiptTemplate template,
    required String updatedAt,
  }) {
    upsertSetting(
      db,
      ids: ids,
      key: kSettingReceiptAccent,
      value: template.accentColorValue,
      updatedAt: updatedAt,
    );
    upsertSetting(
      db,
      ids: ids,
      key: kSettingReceiptTitle,
      value: template.title,
      updatedAt: updatedAt,
    );
    upsertSetting(
      db,
      ids: ids,
      key: kSettingReceiptHeaderFields,
      value: template.headerFieldsValue,
      updatedAt: updatedAt,
    );
    upsertSetting(
      db,
      ids: ids,
      key: kSettingReceiptMetaOrder,
      value: template.metaOrder.value,
      updatedAt: updatedAt,
    );
    upsertSetting(
      db,
      ids: ids,
      key: kSettingReceiptFooterFields,
      value: template.footerFieldsValue,
      updatedAt: updatedAt,
    );
    upsertSetting(
      db,
      ids: ids,
      key: kSettingReceiptLogo,
      value: template.logoBase64,
      updatedAt: updatedAt,
    );
    upsertSetting(
      db,
      ids: ids,
      key: kSettingReceiptBlockOrder,
      value: template.blockOrderValue,
      updatedAt: updatedAt,
    );
    upsertSetting(
      db,
      ids: ids,
      key: kSettingReceiptFontFamily,
      value: template.fontFamily.value,
      updatedAt: updatedAt,
    );
    upsertSetting(
      db,
      ids: ids,
      key: kSettingReceiptFontSize,
      value: '${template.fontSize}',
      updatedAt: updatedAt,
    );
    upsertSetting(
      db,
      ids: ids,
      key: kSettingReceiptBold,
      value: template.boldValue,
      updatedAt: updatedAt,
    );
    upsertSetting(
      db,
      ids: ids,
      key: kSettingReceiptItalic,
      value: template.italicValue,
      updatedAt: updatedAt,
    );
    upsertSetting(
      db,
      ids: ids,
      key: kSettingReceiptAlignment,
      value: template.alignment.value,
      updatedAt: updatedAt,
    );
    upsertSetting(
      db,
      ids: ids,
      key: kSettingReceiptDivider,
      value: template.dividerStyle.value,
      updatedAt: updatedAt,
    );
    upsertSetting(
      db,
      ids: ids,
      key: kSettingReceiptSectionSpacing,
      value: '${template.sectionSpacing}',
      updatedAt: updatedAt,
    );
  }

  /// Batas sesi perangkat `C&W` (menit); baku 15 bila belum diatur.
  int readCwSessionTimeout({required AppSession session}) {
    requireCapability(session, Capability.manageStoreProfile);
    final rows = selectQuery(
      session.database,
      'SELECT value FROM settings WHERE "key" = ?',
      const <Object?>[kSettingCwSessionTimeout],
    );
    if (rows.isEmpty) {
      return kCwSessionTimeoutDefaultMinutes;
    }
    final minutes = int.tryParse(rows.first['value'] as String);
    if (minutes == null ||
        minutes < kCwSessionTimeoutMinMinutes ||
        minutes > kCwSessionTimeoutMaxMinutes) {
      return kCwSessionTimeoutDefaultMinutes;
    }
    return minutes;
  }

  /// Menyimpan batas sesi perangkat `C&W` (menit).
  Future<void> updateCwSessionTimeout({
    required AppSession session,
    required AppDataPaths paths,
    required int minutes,
  }) async {
    requireCapability(session, Capability.manageStoreProfile);
    if (minutes < kCwSessionTimeoutMinMinutes ||
        minutes > kCwSessionTimeoutMaxMinutes) {
      throw const SettingsValidationException(
        'Batas sesi C&W harus 1-720 menit.',
      );
    }
    final stopwatch = Stopwatch()..start();
    final updatedAt = _nowIso();
    try {
      session.database.inTransaction(() {
        upsertSetting(
          session.database,
          ids: _ids(),
          key: kSettingCwSessionTimeout,
          value: '$minutes',
          updatedAt: updatedAt,
        );
      });
    } on Object {
      throw const SettingsDataException(
        'Batas sesi C&W gagal disimpan. Coba lagi.',
      );
    }
    await _recordSettingsUpdate(
      paths: paths,
      schemaVersion: session.database.userVersion,
      stopwatch: stopwatch,
    );
  }

  /// Mencatat waktu/nama berkas backup yang berhasil dibuat.
  Future<void> recordBackup({
    required AppSession session,
    required DateTime createdAtUtc,
    required String fileName,
  }) async {
    requireCapability(session, Capability.createBackup);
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

  /// Membaca konfigurasi cadangan otomatis + retensi dari `settings`.
  Future<BackupAutomationSettings> readBackupAutomation({
    required AppSession session,
  }) async {
    requireCapability(session, Capability.createBackup);
    final rows = selectQuery(
      session.database,
      'SELECT "key", value FROM settings WHERE "key" IN '
      '(?, ?, ?, ?, ?, ?, ?, ?)',
      const <Object?>[
        kSettingAutoBackupMode,
        kSettingAutoBackupCustomDays,
        kSettingAutoBackupLastRunAt,
        kSettingBackupRetentionMode,
        kSettingBackupRetentionValue,
        kSettingBackupRetentionAuthorized,
        kSettingLastBackupAt,
        kSettingLastBackupFile,
      ],
    );
    final values = <String, String>{
      for (final row in rows) row['key'] as String: row['value'] as String,
    };
    final customDays = _parseBoundedInt(
      values[kSettingAutoBackupCustomDays],
      fallback: kAutoBackupMaxCustomDays,
      min: kAutoBackupMinCustomDays,
      max: kAutoBackupMaxCustomDays,
    );
    final retentionValue = _parseBoundedInt(
      values[kSettingBackupRetentionValue],
      fallback: 1,
      min: 1,
      max: 100000,
    );
    final lastFile = (values[kSettingLastBackupFile] ?? '').trim();
    return BackupAutomationSettings(
      autoBackup: AutoBackupConfig(
        mode: AutoBackupMode.fromValue(values[kSettingAutoBackupMode]),
        customDays: customDays,
      ),
      retention: BackupRetentionConfig(
        mode: BackupRetentionMode.fromValue(
          values[kSettingBackupRetentionMode],
        ),
        value: retentionValue,
      ),
      retentionAuthorized: values[kSettingBackupRetentionAuthorized] == '1',
      lastAutoBackupAt: _parseUtc(values[kSettingAutoBackupLastRunAt]),
      lastBackupAt: _parseUtc(values[kSettingLastBackupAt]),
      lastBackupFile: lastFile.isEmpty ? null : lastFile,
    );
  }

  /// Menyimpan jadwal cadangan otomatis (tanpa izin admin khusus).
  Future<void> saveAutoBackupConfig({
    required AppSession session,
    required AppDataPaths paths,
    required AutoBackupConfig config,
  }) async {
    requireCapability(session, Capability.createBackup);
    final customDays = config.customDays;
    if (customDays < kAutoBackupMinCustomDays ||
        customDays > kAutoBackupMaxCustomDays) {
      throw const SettingsValidationException(
        'Jumlah hari cadangan otomatis harus 1-365.',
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
          key: kSettingAutoBackupMode,
          value: config.mode.value,
          updatedAt: updatedAt,
        );
        upsertSetting(
          session.database,
          ids: ids,
          key: kSettingAutoBackupCustomDays,
          value: '$customDays',
          updatedAt: updatedAt,
        );
      });
    } on Object {
      throw const SettingsDataException(
        'Jadwal cadangan otomatis gagal disimpan. Coba lagi.',
      );
    }
    await _recordSettingsUpdate(
      paths: paths,
      schemaVersion: session.database.userVersion,
      stopwatch: stopwatch,
    );
  }

  /// Menyimpan aturan retensi cadangan. WAJIB sudah disetujui admin.
  Future<void> saveBackupRetention({
    required AppSession session,
    required AppDataPaths paths,
    required BackupRetentionConfig config,
    required bool adminApproved,
  }) async {
    requireCapability(session, Capability.deleteBackup);
    if (!adminApproved) {
      throw const SettingsAuthorizationException(
        'Mengubah aturan retensi cadangan butuh izin admin.',
      );
    }
    if (config.mode != BackupRetentionMode.off &&
        (config.value < 1 || config.value > 100000)) {
      throw const SettingsValidationException(
        'Nilai retensi cadangan minimal 1.',
      );
    }
    final stopwatch = Stopwatch()..start();
    final updatedAt = _nowIso();
    final ids = _ids();
    final effectiveValue = config.value < 1 ? 1 : config.value;
    try {
      session.database.inTransaction(() {
        upsertSetting(
          session.database,
          ids: ids,
          key: kSettingBackupRetentionMode,
          value: config.mode.value,
          updatedAt: updatedAt,
        );
        upsertSetting(
          session.database,
          ids: ids,
          key: kSettingBackupRetentionValue,
          value: '$effectiveValue',
          updatedAt: updatedAt,
        );
        upsertSetting(
          session.database,
          ids: ids,
          key: kSettingBackupRetentionAuthorized,
          value: config.mode == BackupRetentionMode.off ? '0' : '1',
          updatedAt: updatedAt,
        );
      });
    } on Object {
      throw const SettingsDataException(
        'Aturan retensi cadangan gagal disimpan. Coba lagi.',
      );
    }
    await _recordSettingsUpdate(
      paths: paths,
      schemaVersion: session.database.userVersion,
      stopwatch: stopwatch,
    );
  }

  /// Mencatat waktu cadangan otomatis terakhir berjalan.
  Future<void> recordAutoBackupRun({
    required AppSession session,
    required DateTime atUtc,
  }) async {
    requireCapability(session, Capability.createBackup);
    final updatedAt = formatUtcIso8601(atUtc.toUtc());
    final ids = _ids();
    session.database.inTransaction(() {
      upsertSetting(
        session.database,
        ids: ids,
        key: kSettingAutoBackupLastRunAt,
        value: updatedAt,
        updatedAt: updatedAt,
      );
    });
  }

  /// Memverifikasi PIN admin aktif lewat [StaffPinService].
  ///
  /// Dipakai UI untuk aksi yang butuh izin admin (mis. aturan retensi
  /// cadangan) tanpa mengimpor `core/db/` langsung.
  Future<StaffPinCheck> verifyAdminPin({
    required AppSession session,
    required String pin,
  }) {
    requireCapability(session, Capability.changeOwnPin);
    final staffId = session.effectiveStaffId;
    if (staffId == null) {
      throw const SettingsStateException(
        'Staf yang bertugas tidak ditemukan. Pilih staf lalu coba lagi.',
      );
    }
    return staffPinService.verifyPin(
      db: session.database,
      staffId: staffId,
      pin: pin,
    );
  }

  /// Status PIN admin tanpa menampilkan PIN.
  Future<StaffPinStatus> readAdminPinStatus({
    required AppSession session,
  }) async {
    requireCapability(session, Capability.changeOwnPin);
    final staffId = session.effectiveStaffId;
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
  ///
  /// Saat PIN sudah ada, [adminPassword] wajib diisi dan diverifikasi lebih
  /// dulu (PBKDF2 600.000). Derivasi PIN baru baru dijalankan setelah kata
  /// sandi terbukti benar, sehingga kata sandi salah tidak membuang komputasi
  /// dan tidak mengubah PIN lama. [onStage] memberitahu UI tahap yang sedang
  /// berjalan agar teks loading sesuai.
  Future<void> setAdminPin({
    required AppSession session,
    required AppDataPaths paths,
    required String pin,
    String? adminPassword,
    void Function(AdminPinSaveStage stage)? onStage,
  }) async {
    requireCapability(session, Capability.changeOwnPin);
    final staffId = session.effectiveStaffId;
    if (staffId == null) {
      throw const SettingsStateException(
        'Staf yang bertugas tidak ditemukan. Pilih staf lalu coba lagi.',
      );
    }
    // Format diperiksa sebelum PBKDF2 apa pun agar input salah tidak mahal.
    if (!staffPinService.pinService.isValidPinFormat(pin)) {
      throw const SettingsValidationException('PIN admin harus 4-6 angka.');
    }
    var schemaVersion = session.database.userVersion;
    final status = await readAdminPinStatus(session: session);
    if (status.hasPin) {
      final password = adminPassword?.trim() ?? '';
      if (password.isEmpty) {
        throw const SettingsAuthorizationException(
          'Masukkan kata sandi admin untuk mengganti PIN.',
        );
      }
      onStage?.call(AdminPinSaveStage.verifyingPassword);
      final verifyStopwatch = Stopwatch()..start();
      try {
        await bootstrap.verifyAdminPassword(paths: paths, password: password);
      } on BootstrapAuthException {
        await _recordTiming(
          paths: paths,
          eventCode: 'kdf_pwd_timing',
          schemaVersion: schemaVersion,
          stopwatch: verifyStopwatch,
          errorCode: DiagnosticErrorCode.authFailed,
        );
        throw const SettingsAuthorizationException(
          'Kata sandi admin salah. PIN belum diubah.',
        );
      } on BootstrapException catch (error) {
        await _recordTiming(
          paths: paths,
          eventCode: 'kdf_pwd_timing',
          schemaVersion: schemaVersion,
          stopwatch: verifyStopwatch,
          errorCode: DiagnosticErrorCode.unknown,
        );
        throw SettingsDataException(error.message);
      }
      await _recordTiming(
        paths: paths,
        eventCode: 'kdf_pwd_timing',
        schemaVersion: schemaVersion,
        stopwatch: verifyStopwatch,
      );
      onStage?.call(AdminPinSaveStage.savingPin);
    }
    final stopwatch = Stopwatch()..start();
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
    requireCapability(session, Capability.changeOwnPin);
    final staffId = session.effectiveStaffId;
    if (staffId == null) {
      throw const SettingsStateException(
        'Staf yang bertugas tidak ditemukan. Pilih staf lalu coba lagi.',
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
    required AppSession session,
    required AppDataPaths paths,
    required int schemaVersion,
    required String oldPassword,
    required String newPassword,
  }) async {
    requireCapability(session, Capability.changeStorePassword);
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

int _parseBoundedInt(
  String? value, {
  required int fallback,
  required int min,
  required int max,
}) {
  final parsed = int.tryParse(value?.trim() ?? '');
  if (parsed == null || parsed < min || parsed > max) {
    return fallback;
  }
  return parsed;
}
