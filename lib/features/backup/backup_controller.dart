/// Pengendali layar cadangan: status terakhir, daftar berkas, buat, dan pulihkan.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/utils/clock.dart';
import '../../core/utils/invoice_gen.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/staff_pin_service.dart';
import '../../domain/services/store_backup_service.dart';
import '../../domain/services/store_settings_service.dart';

class BackupController extends ChangeNotifier {
  BackupController({
    required this.session,
    required this.paths,
    StoreBackupService? service,
    StoreSettingsService? settings,
    Clock? clock,
    this.appVersion = kAppVersion,
  }) : clock = clock ?? Clock(),
       settings = settings ?? const StoreSettingsService(),
       service =
           service ??
           StoreBackupService(
             settings: settings ?? const StoreSettingsService(),
             clock: clock,
             appVersion: appVersion,
           );

  final AppSession session;
  final AppDataPaths paths;
  final StoreBackupService service;
  final StoreSettingsService settings;
  final Clock clock;
  final String appVersion;

  StoreProfile? _profile;
  BackupAutomationSettings? _automation;
  List<BackupFileInfo> _files = const <BackupFileInfo>[];
  StoreBackupOutcome? _lastOutcome;
  bool _busy = false;
  bool _disposed = false;
  String? _error;
  String? _notice;

  StoreProfile? get profile => _profile;
  BackupAutomationSettings? get automation => _automation;
  List<BackupFileInfo> get files => _files;
  StoreBackupOutcome? get lastOutcome => _lastOutcome;
  bool get busy => _busy;
  String? get error => _error;
  String? get notice => _notice;
  String get backupDirectoryPath => paths.backupDirectoryPath;

  /// True bila belum pernah backup atau cadangan terakhir lebih dari 7 hari.
  bool get needsBackupWarning {
    final last = _profile?.lastBackupAt;
    if (last == null) {
      return true;
    }
    return clock.nowUtc().difference(last.toUtc()) > const Duration(days: 7);
  }

  /// Memuat status cadangan terakhir dan daftar berkas.
  Future<void> refresh() async {
    try {
      _profile = await settings.readProfile(session: session, paths: paths);
      _automation = await settings.readBackupAutomation(session: session);
      _files = await service.listBackupFiles(paths);
      _error = null;
    } on StoreBackupException catch (error) {
      _error = error.message;
    } on SettingsException catch (error) {
      _error = error.message;
    } on Object {
      _error = 'Status cadangan tidak dapat dibaca. Coba lagi.';
    }
    _notify();
  }

  /// Membuat cadangan baru lalu memperbarui status di layar.
  Future<StoreBackupOutcome?> createBackup() async {
    if (_busy) {
      return null;
    }
    _busy = true;
    _error = null;
    _notice = null;
    _notify();
    try {
      final outcome = await service.createBackup(
        session: session,
        paths: paths,
      );
      _lastOutcome = outcome;
      _profile = await settings.readProfile(session: session, paths: paths);
      _files = await service.listBackupFiles(paths);
      _notice = 'Cadangan berhasil dibuat: ${outcome.file.name}';
      return outcome;
    } on StoreBackupException catch (error) {
      _error = error.message;
      return null;
    } on Object {
      _error = 'Cadangan gagal dibuat. Data toko tidak diubah.';
      return null;
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Menyimpan jadwal cadangan otomatis lalu memuat ulang status.
  Future<bool> saveAutoBackupConfig(AutoBackupConfig config) async {
    if (_busy) {
      return false;
    }
    _busy = true;
    _error = null;
    _notice = null;
    _notify();
    try {
      await settings.saveAutoBackupConfig(
        session: session,
        paths: paths,
        config: config,
      );
      _automation = await settings.readBackupAutomation(session: session);
      _notice = config.isEnabled
          ? 'Jadwal cadangan otomatis disimpan: ${config.mode.label}.'
          : 'Cadangan otomatis dimatikan.';
      return true;
    } on SettingsException catch (error) {
      _error = error.message;
      return false;
    } on Object {
      _error = 'Jadwal cadangan otomatis gagal disimpan. Coba lagi.';
      return false;
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Menyimpan aturan retensi. [adminApproved] harus true.
  Future<bool> saveRetention(
    BackupRetentionConfig config, {
    required bool adminApproved,
  }) async {
    if (_busy) {
      return false;
    }
    _busy = true;
    _error = null;
    _notice = null;
    _notify();
    try {
      await settings.saveBackupRetention(
        session: session,
        paths: paths,
        config: config,
        adminApproved: adminApproved,
      );
      _automation = await settings.readBackupAutomation(session: session);
      _notice = config.isEnabled
          ? 'Aturan pembersihan cadangan disimpan.'
          : 'Pembersihan cadangan otomatis dimatikan.';
      return true;
    } on SettingsException catch (error) {
      _error = error.message;
      return false;
    } on Object {
      _error = 'Aturan pembersihan cadangan gagal disimpan. Coba lagi.';
      return false;
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Menjalankan pembersihan berkas cadangan lama. Butuh izin admin.
  Future<BackupRetentionResult?> applyRetention({
    required bool adminApproved,
  }) async {
    if (_busy) {
      return null;
    }
    _busy = true;
    _error = null;
    _notice = null;
    _notify();
    try {
      final result = await service.applyRetention(
        session: session,
        paths: paths,
        adminApproved: adminApproved,
      );
      _files = await service.listBackupFiles(paths);
      _notice = result.deletedCount > 0
          ? '${result.deletedCount} cadangan lama dibersihkan. '
                '${result.keptCount} berkas disisakan.'
          : 'Tidak ada cadangan lama yang perlu dibersihkan.';
      return result;
    } on StoreBackupException catch (error) {
      _error = error.message;
      return null;
    } on Object {
      _error = 'Pembersihan cadangan lama gagal. Coba lagi.';
      return null;
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Status PIN admin untuk menentukan cara verifikasi yang tepat.
  Future<StaffPinStatus> readAdminPinStatus() =>
      settings.readAdminPinStatus(session: session);

  /// Verifikasi PIN admin untuk aksi retensi.
  Future<StaffPinCheck> verifyAdminPin(String pin) =>
      settings.verifyAdminPin(session: session, pin: pin);

  Future<RestorePreparation> prepareRestore({
    required String packagePath,
    String? adminPassword,
    String? recoveryKey,
  }) => service.prepareRestore(
    packagePath: packagePath,
    adminPassword: adminPassword,
    recoveryKey: recoveryKey,
    paths: paths,
    session: session,
  );

  /// Menjalankan restore (sesi akan ditutup).
  Future<StoreRestoreOutcome> executeRestore({
    required RestorePreparation preparation,
    bool skipSafetyBackup = false,
  }) => service.executeRestore(
    session: session,
    paths: paths,
    preparation: preparation,
    skipSafetyBackup: skipSafetyBackup,
  );

  /// Melepas DEK sementara saat pengguna membatalkan.
  void discardPreparation(RestorePreparation? preparation) {
    preparation?.dispose();
  }

  void clearMessages() {
    _error = null;
    _notice = null;
    _notify();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Format waktu UTC menjadi tanggal-jam zona toko.
String formatStoreDateTime(DateTime? utc, String storeTimezone) {
  if (utc == null) {
    return 'Belum pernah';
  }
  final StoreOffset offset;
  try {
    offset = StoreOffset.parse(storeTimezone);
  } on ArgumentError {
    return '${utc.toUtc().year}-${_two(utc.toUtc().month)}-'
        '${_two(utc.toUtc().day)} ${_two(utc.toUtc().hour)}:'
        '${_two(utc.toUtc().minute)} UTC';
  }
  final local = offset.toStoreTime(utc.toUtc());
  return '${local.year}-${_two(local.month)}-${_two(local.day)} '
      '${_two(local.hour)}:${_two(local.minute)}';
}

/// Format ukuran berkas untuk ditampilkan.
String formatFileSize(int bytes) {
  if (bytes < 1024) {
    return '$bytes B';
  }
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String _two(int value) => value.toString().padLeft(2, '0');
