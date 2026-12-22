/// Facade aplikasi untuk backup/restore: UI tidak menyentuh DB/kunci langsung.
///
/// Cadangan pengaman pra-restore wajib dibuat lewat [BackupService]
/// (snapshot `VACUUM INTO` + paket `.enc`), bukan salinan file `.db` mentah.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../core/crypto/auth_meta.dart';
import '../../core/crypto/device_key_vault.dart';
import '../../core/crypto/recovery_key.dart';
import '../../core/db/migrations/migrator.dart';
import '../../core/utils/clock.dart';
import '../backup/backup_errors.dart';
import '../backup/backup_io.dart';
import '../backup/backup_manifest.dart';
import '../backup/backup_package.dart';
import '../backup/backup_service.dart';
import '../backup/restore_service.dart';
import 'app_bootstrap.dart';
import 'diagnostic_log_service.dart';
import 'flutter_secure_storage_device_key_vault.dart';
import 'session_guard.dart';
import 'staff_roles.dart';
import 'store_settings_service.dart';

/// Ekstensi paket cadangan.
const String kBackupFileExtension = '.enc';

/// Prefix berkas cadangan pengaman sebelum restore.
const String kPreRestorePrefix = 'pre_restore_';

/// Prefix berkas cadangan biasa.
const String kRegularBackupPrefix = 'posarus_';

/// Prefix berkas cadangan otomatis terjadwal.
const String kAutoBackupPrefix = 'auto_';

/// Prefix berkas cadangan yang boleh dihapus oleh retensi.
const List<String> kManagedBackupPrefixes = <String>[
  kRegularBackupPrefix,
  kAutoBackupPrefix,
  kPreRestorePrefix,
];

/// True bila [fileName] adalah berkas `.enc` milik folder cadangan aplikasi.
bool isManagedBackupFileName(String fileName) =>
    fileName.endsWith(kBackupFileExtension) &&
    kManagedBackupPrefixes.any(fileName.startsWith);

/// True bila cadangan otomatis sudah jatuh tempo.
///
/// [lastRunAt] boleh berasal dari `auto_backup_last_run_at` atau
/// `last_backup_at`. Bila belum pernah ada cadangan, jadwal dianggap jatuh
/// tempo supaya cadangan pertama langsung dibuat.
bool isAutoBackupDue({
  required AutoBackupConfig config,
  required DateTime nowUtc,
  DateTime? lastRunAt,
}) {
  final intervalDays = config.intervalDays;
  if (intervalDays == null || intervalDays < 1) {
    return false;
  }
  if (lastRunAt == null) {
    return true;
  }
  final elapsed = nowUtc.toUtc().difference(lastRunAt.toUtc());
  return elapsed >= Duration(days: intervalDays);
}

/// Batas atas berkas paket cadangan yang dibaca saat pratinjau (128 MiB).
///
/// Berkas di atas batas ini ditolak sebelum `readAsBytes()` agar aplikasi tidak
/// kehabisan memori karena berkas `.enc` yang salah pilih/rusak.
const int kMaxBackupFileBytes = 128 * 1024 * 1024;

/// Info satu berkas cadangan di folder cadangan.
final class BackupFileInfo {
  const BackupFileInfo({
    required this.name,
    required this.path,
    required this.sizeBytes,
    required this.modifiedAt,
  });

  /// Nama berkas.
  final String name;

  /// Path lengkap.
  final String path;

  /// Ukuran berkas.
  final int sizeBytes;

  /// Waktu modifikasi berkas.
  final DateTime modifiedAt;

  /// True bila berkas adalah cadangan pengaman pra-restore.
  bool get isPreRestore => name.startsWith(kPreRestorePrefix);
}

/// Hasil pembuatan cadangan.
final class StoreBackupOutcome {
  const StoreBackupOutcome({
    required this.result,
    required this.file,
    required this.updatedLastBackup,
  });

  /// Hasil dari [BackupService].
  final BackupResult result;

  /// Info berkas paket.
  final BackupFileInfo file;

  /// True bila `last_backup_at`/`last_backup_file` diperbarui.
  final bool updatedLastBackup;
}

/// Hasil pembersihan berkas cadangan lama.
final class BackupRetentionResult {
  const BackupRetentionResult({
    required this.deletedCount,
    required this.keptCount,
    required this.failedCount,
    required this.mode,
  });

  /// Jumlah berkas yang berhasil dihapus.
  final int deletedCount;

  /// Jumlah berkas yang disisakan.
  final int keptCount;

  /// Jumlah berkas yang gagal dihapus.
  final int failedCount;

  /// Mode retensi yang dipakai saat pembersihan.
  final BackupRetentionMode mode;

  /// True bila ada berkas yang gagal dihapus.
  bool get hasFailures => failedCount > 0;
}

/// Hasil pemeriksaan cadangan otomatis saat sesi admin dibuka.
final class AutoBackupRunResult {
  const AutoBackupRunResult({
    required this.ran,
    this.outcome,
    this.retention,
    this.errorMessage,
  });

  /// True bila cadangan otomatis baru saja dibuat.
  final bool ran;

  /// Hasil cadangan bila [ran] true.
  final StoreBackupOutcome? outcome;

  /// Hasil pembersihan retensi pada kesempatan yang sama, bila ada.
  final BackupRetentionResult? retention;

  /// Pesan ramah bila cadangan otomatis gagal; tidak pernah memuat path.
  final String? errorMessage;

  /// True bila ada sesuatu yang perlu diberitahukan ke pengguna.
  bool get hasNotice =>
      ran ||
      errorMessage != null ||
      (retention?.deletedCount ?? 0) > 0 ||
      (retention?.hasFailures ?? false);
}

/// Paket yang sudah diverifikasi dan siap dipulihkan.
///
/// Pemanggil hanya boleh meneruskan objek ini kembali ke
/// [StoreBackupService.executeRestore]. DEK tidak diekspos ke UI.
final class RestorePreparation {
  RestorePreparation._(
    this._dek, {
    required this.packagePath,
    required this.fileName,
    required this.manifest,
  });

  /// Path berkas paket.
  final String packagePath;

  /// Nama berkas paket.
  final String fileName;

  /// Manifest non-rahasia yang boleh ditampilkan sebagai pratinjau.
  final BackupManifest manifest;

  final Uint8List _dek;
  bool _disposed = false;

  /// True bila paket sudah dilepas.
  bool get isDisposed => _disposed;

  /// Benar-benar menghapus isi buffer DEK dari memori.
  void dispose() {
    if (_disposed) {
      return;
    }
    zeroBytes(_dek);
    _disposed = true;
  }
}

/// Hasil restore yang sukses.
final class StoreRestoreOutcome {
  const StoreRestoreOutcome({
    required this.result,
    required this.safetyBackupPath,
    required this.durationMs,
  });

  /// Hasil dari [RestoreService].
  final RestoreResult result;

  /// Path cadangan pengaman `.enc`, atau null bila pengguna melewatinya.
  final String? safetyBackupPath;

  /// Durasi keseluruhan restore.
  final int durationMs;
}

/// Kesalahan backup/restore dengan pesan aman + kode log.
class StoreBackupException implements Exception {
  const StoreBackupException(this.message, this.code);

  /// Pesan ramah untuk UI.
  final String message;

  /// Kode singkat untuk log.
  final DiagnosticErrorCode code;

  @override
  String toString() => message;
}

/// Cadangan pengaman pra-restore gagal dibuat.
final class SafetyBackupFailedException extends StoreBackupException {
  const SafetyBackupFailedException(super.message, super.code);
}

/// Layanan backup/restore tingkat aplikasi.
class StoreBackupService {
  StoreBackupService({
    BackupService? backupService,
    RestoreService? restoreService,
    this.settings = const StoreSettingsService(),
    this.diagnostics,
    Clock? clock,
    this.appVersion = kAppVersion,
    this.codec = const BackupPackageCodec(),
    this.authMetaService = const AuthMetaService(),
    this.maxBackupFileBytes = kMaxBackupFileBytes,
    DeviceKeyVault? deviceVault,
  }) : clock = clock ?? Clock(),
       deviceVault = deviceVault ?? FlutterSecureStorageDeviceKeyVault(),
       backupService = backupService ?? BackupService(clock: clock),
       restoreService = restoreService ?? RestoreService(clock: clock);

  /// Layanan snapshot/paket.
  final BackupService backupService;

  /// Layanan restore.
  final RestoreService restoreService;

  /// Facade settings untuk status cadangan terakhir.
  final StoreSettingsService settings;

  /// Log diagnostik; bila null dibuat dari folder data.
  final DiagnosticLogService? diagnostics;

  /// Jam yang dapat diinjeksi.
  final Clock clock;

  /// Versi aplikasi yang ditulis ke manifest.
  final String appVersion;

  /// Codec paket untuk pratinjau.
  final BackupPackageCodec codec;

  /// Layanan unwrap DEK recovery dari header paket.
  final AuthMetaService authMetaService;

  /// Vault Buka Cepat; entri lama dihapus setelah restore sukses.
  final DeviceKeyVault deviceVault;

  /// Batas ukuran berkas paket yang dibaca saat pratinjau.
  ///
  /// Default [kMaxBackupFileBytes]; tes boleh menginjeksi nilai kecil agar
  /// jalur penolakan dapat diuji tanpa membuat berkas raksasa.
  final int maxBackupFileBytes;

  /// Daftar berkas `.enc` di folder cadangan, terbaru lebih dulu.
  Future<List<BackupFileInfo>> listBackupFiles(AppDataPaths paths) async {
    final directory = paths.backupDirectory;
    if (!await directory.exists()) {
      return const <BackupFileInfo>[];
    }
    final files = <BackupFileInfo>[];
    try {
      await for (final entity in directory.list()) {
        if (entity is! File ||
            !entity.path.toLowerCase().endsWith(kBackupFileExtension)) {
          continue;
        }
        try {
          final stat = await entity.stat();
          final name = entity.uri.pathSegments.last;
          files.add(
            BackupFileInfo(
              name: name,
              path: entity.path,
              sizeBytes: stat.size,
              modifiedAt: stat.modified,
            ),
          );
        } on FileSystemException {
          // Berkas yang berubah saat dibaca dilewati.
        }
      }
    } on FileSystemException {
      throw const StoreBackupException(
        'Folder cadangan tidak dapat dibaca. Coba lagi.',
        DiagnosticErrorCode.ioFailed,
      );
    }
    files.sort((left, right) {
      final byTime = right.modifiedAt.compareTo(left.modifiedAt);
      if (byTime != 0) {
        return byTime;
      }
      return left.name.compareTo(right.name);
    });
    return files;
  }

  /// Membuat paket `.enc` baru dan (bila bukan pra-restore) memperbarui status.
  Future<StoreBackupOutcome> createBackup({
    required AppSession session,
    required AppDataPaths paths,
    bool preRestore = false,
    String? prefix,
  }) async {
    if (!session.isOpen) {
      throw const StoreBackupException(
        'Sesi sudah dikunci. Masuk kembali untuk membuat cadangan.',
        DiagnosticErrorCode.unknown,
      );
    }
    requireCapability(session, Capability.createBackup);
    final directory = paths.backupDirectory;
    try {
      await directory.create(recursive: true);
    } on FileSystemException {
      throw const StoreBackupException(
        'Folder cadangan tidak dapat dibuat. Periksa ruang penyimpanan.',
        DiagnosticErrorCode.ioFailed,
      );
    }
    final outputPath = _backupPath(
      directory,
      preRestore: preRestore,
      prefix: prefix,
    );
    final schemaVersion = session.database.userVersion;
    final stopwatch = Stopwatch()..start();
    final BackupResult result;
    try {
      result = await session.withDekHex(
        (dekHex) => backupService.createBackup(
          db: session.database,
          dekHex: dekHex,
          authMetaPath: paths.authMetaPath,
          outputPath: outputPath,
          appVersion: appVersion,
          tempRoot: directory,
        ),
      );
    } on BackupAuditException catch (error) {
      await _record(
        paths: paths,
        eventCode: 'backup_fail',
        schemaVersion: schemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.auditFailed,
      );
      throw StoreBackupException(
        error.message,
        DiagnosticErrorCode.auditFailed,
      );
    } on BackupWriteException catch (error) {
      await _record(
        paths: paths,
        eventCode: 'backup_fail',
        schemaVersion: schemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.ioFailed,
      );
      throw StoreBackupException(error.message, DiagnosticErrorCode.ioFailed);
    } on BackupFormatException {
      await _record(
        paths: paths,
        eventCode: 'backup_fail',
        schemaVersion: schemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.formatInvalid,
      );
      throw const StoreBackupException(
        'Cadangan gagal dibuat karena format paket tidak valid. '
        'Data toko tidak diubah.',
        DiagnosticErrorCode.formatInvalid,
      );
    } on BackupException {
      // Jalur createBackup tidak memvalidasi berkas masukan; kegagalan
      // `BackupException` generik di sini berasal dari snapshot, paket,
      // `auth_meta`, atau penulisan berkas. Karena itu dipetakan ke I/O dan
      // pesan mentahnya tidak pernah diteruskan ke UI/log.
      await _record(
        paths: paths,
        eventCode: 'backup_fail',
        schemaVersion: schemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.ioFailed,
      );
      throw const StoreBackupException(
        'Cadangan gagal ditulis. Periksa ruang penyimpanan lalu coba lagi.',
        DiagnosticErrorCode.ioFailed,
      );
    } on FileSystemException {
      await _record(
        paths: paths,
        eventCode: 'backup_fail',
        schemaVersion: schemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.ioFailed,
      );
      throw const StoreBackupException(
        'Cadangan gagal ditulis. Periksa ruang penyimpanan lalu coba lagi.',
        DiagnosticErrorCode.ioFailed,
      );
    } on Object {
      await _record(
        paths: paths,
        eventCode: 'backup_fail',
        schemaVersion: schemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.unknown,
      );
      throw const StoreBackupException(
        'Cadangan gagal dibuat. Data toko tidak diubah.',
        DiagnosticErrorCode.unknown,
      );
    }
    var updated = false;
    if (!preRestore) {
      try {
        await settings.recordBackup(
          session: session,
          createdAtUtc: DateTime.parse(result.manifest.createdAt).toUtc(),
          fileName: File(result.packagePath).uri.pathSegments.last,
        );
        updated = true;
      } on Object {
        await _record(
          paths: paths,
          eventCode: 'backup_fail',
          schemaVersion: schemaVersion,
          durationMs: stopwatch.elapsedMilliseconds,
          errorCode: DiagnosticErrorCode.ioFailed,
        );
        throw const StoreBackupException(
          'Cadangan tersimpan, tetapi status cadangan gagal diperbarui. '
          'Salin berkas dari folder cadangan.',
          DiagnosticErrorCode.ioFailed,
        );
      }
    }
    await _record(
      paths: paths,
      eventCode: 'backup_ok',
      schemaVersion: schemaVersion,
      durationMs: stopwatch.elapsedMilliseconds,
    );
    final file = await File(outputPath).stat();
    return StoreBackupOutcome(
      result: result,
      file: BackupFileInfo(
        name: File(outputPath).uri.pathSegments.last,
        path: outputPath,
        sizeBytes: file.size,
        modifiedAt: file.modified,
      ),
      updatedLastBackup: updated,
    );
  }

  /// Memeriksa jadwal dan menjalankan cadangan otomatis bila sudah jatuh tempo.
  ///
  /// Dipanggil dengan aman setelah sesi admin terbuka (mis. dari `RoleHomeShell`).
  /// Kegagalan tidak pernah melempar exception ke UI: hasilnya membawa pesan
  /// ramah tanpa path/nama toko. Bila retensi sudah disetujui admin, pembersihan
  /// berkas lama ikut dijalankan pada kesempatan yang sama.
  Future<AutoBackupRunResult> runAutoBackupIfDue({
    required AppSession session,
    required AppDataPaths paths,
  }) async {
    if (!session.isOpen) {
      return const AutoBackupRunResult(ran: false);
    }
    // Cadangan otomatis hanya berjalan untuk peran yang berwenang. Sesi tanpa
    // staf aktif atau peran lain dilewati tanpa pesan galat.
    if (!(session.activeStaffRole?.can(Capability.createBackup) ?? false)) {
      return const AutoBackupRunResult(ran: false);
    }
    final BackupAutomationSettings automation;
    try {
      automation = await settings.readBackupAutomation(session: session);
    } on Object {
      return const AutoBackupRunResult(
        ran: false,
        errorMessage:
            'Jadwal cadangan otomatis tidak dapat dibaca. Buka menu Cadangan '
            'untuk memeriksa pengaturan.',
      );
    }

    final config = automation.autoBackup;
    var ran = false;
    StoreBackupOutcome? outcome;
    String? errorMessage;
    if (config.isEnabled) {
      final now = clock.nowUtc();
      final lastRun = automation.lastAutoBackupAt ?? automation.lastBackupAt;
      if (isAutoBackupDue(config: config, nowUtc: now, lastRunAt: lastRun)) {
        try {
          outcome = await createBackup(
            session: session,
            paths: paths,
            prefix: kAutoBackupPrefix,
          );
          ran = true;
        } on StoreBackupException catch (error) {
          errorMessage = error.message;
        } on Object {
          errorMessage =
              'Cadangan otomatis belum berhasil. Buat cadangan manual dari '
              'menu Cadangan.';
        }
        if (ran) {
          try {
            await settings.recordAutoBackupRun(
              session: session,
              atUtc: clock.nowUtc(),
            );
          } on Object {
            // Status `last_backup_at` sudah tercatat oleh `createBackup`.
          }
        }
      }
    }

    BackupRetentionResult? retention;
    if (errorMessage == null &&
        automation.retentionAuthorized &&
        automation.retention.isEnabled) {
      try {
        retention = await applyRetention(
          session: session,
          paths: paths,
          adminApproved: true,
        );
      } on Object {
        // Pembersihan opsional tidak boleh menggagalkan cadangan otomatis.
      }
    }

    return AutoBackupRunResult(
      ran: ran,
      outcome: outcome,
      retention: retention,
      errorMessage: errorMessage,
    );
  }

  /// Membersihkan berkas cadangan lama sesuai aturan retensi tersimpan.
  ///
  /// Keamanan:
  /// * wajib [adminApproved] (UI meminta PIN/konfirmasi admin lebih dulu),
  /// * hanya berkas `.enc` di folder cadangan aplikasi dengan prefiks standar,
  /// * selalu menyisakan minimal satu cadangan terbaru,
  /// * berkas `last_backup_file` dan berkas terbaru tidak pernah dihapus,
  /// * kegagalan per berkas dihitung, bukan melempar exception.
  Future<BackupRetentionResult> applyRetention({
    required AppSession session,
    required AppDataPaths paths,
    required bool adminApproved,
  }) async {
    requireCapability(session, Capability.deleteBackup);
    if (!adminApproved) {
      throw const StoreBackupException(
        'Membersihkan cadangan lama butuh izin admin.',
        DiagnosticErrorCode.unknown,
      );
    }
    if (!session.isOpen) {
      throw const StoreBackupException(
        'Sesi sudah dikunci. Masuk kembali untuk membersihkan cadangan.',
        DiagnosticErrorCode.unknown,
      );
    }
    final automation = await settings.readBackupAutomation(session: session);
    final config = automation.retention;
    if (!config.isEnabled) {
      return BackupRetentionResult(
        deletedCount: 0,
        keptCount: 0,
        failedCount: 0,
        mode: config.mode,
      );
    }

    final stopwatch = Stopwatch()..start();
    final schemaVersion = session.database.userVersion;
    final List<BackupFileInfo> files;
    try {
      files = await listBackupFiles(paths);
    } on StoreBackupException {
      await _record(
        paths: paths,
        eventCode: 'retention_fail',
        schemaVersion: schemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.ioFailed,
      );
      rethrow;
    }
    if (files.isEmpty) {
      return BackupRetentionResult(
        deletedCount: 0,
        keptCount: 0,
        failedCount: 0,
        mode: config.mode,
      );
    }

    final now = clock.nowUtc();
    final managed = files
        .where((file) => isManagedBackupFileName(file.name))
        .toList();
    if (managed.isEmpty) {
      return BackupRetentionResult(
        deletedCount: 0,
        keptCount: files.length,
        failedCount: 0,
        mode: config.mode,
      );
    }
    final protectedNames = <String>{
      managed.first.name,
      if (automation.lastBackupFile != null) automation.lastBackupFile!,
    };
    final candidates = <BackupFileInfo>[];
    switch (config.mode) {
      case BackupRetentionMode.off:
        break;
      case BackupRetentionMode.count:
        final keep = config.value < 1 ? 1 : config.value;
        for (var index = keep; index < managed.length; index++) {
          final file = managed[index];
          if (!protectedNames.contains(file.name)) {
            candidates.add(file);
          }
        }
        break;
      case BackupRetentionMode.days:
        final days = config.value < 1 ? 1 : config.value;
        final cutoff = now.subtract(Duration(days: days));
        for (var index = 1; index < managed.length; index++) {
          final file = managed[index];
          if (!protectedNames.contains(file.name) &&
              file.modifiedAt.toUtc().isBefore(cutoff)) {
            candidates.add(file);
          }
        }
        break;
    }

    // Jaring pengaman terakhir: jangan pernah menghapus semua cadangan aplikasi.
    final maxDeletable = managed.length - 1;
    final selected = maxDeletable <= 0
        ? const <BackupFileInfo>[]
        : candidates.take(maxDeletable).toList();

    var deleted = 0;
    var failed = 0;
    for (final file in selected) {
      try {
        await File(file.path).delete();
        deleted++;
      } on FileSystemException {
        failed++;
      }
    }
    final kept = files.length - deleted;
    await _record(
      paths: paths,
      eventCode: failed > 0 ? 'retention_fail' : 'retention_ok',
      schemaVersion: schemaVersion,
      durationMs: stopwatch.elapsedMilliseconds,
      errorCode: failed > 0 ? DiagnosticErrorCode.ioFailed : null,
    );
    return BackupRetentionResult(
      deletedCount: deleted,
      keptCount: kept,
      failedCount: failed,
      mode: config.mode,
    );
  }

  /// Memverifikasi paket + password/kunci pemulihan dan menyiapkan pratinjau.
  ///
  /// [paths] opsional: bila diisi, penolakan berkas yang terlalu besar ikut
  /// dicatat ke log diagnostik tersanitasi.
  ///
  /// [session] opsional: saat pemulihan berjalan dari sesi terbuka, peran staf
  /// aktif wajib punya [Capability.restoreBackup] (khusus Pemilik). Jalur
  /// pemulihan sebelum sesi dibuka tidak punya sesi; kata sandi admin/kunci
  /// pemulihan tetap wajib benar sebelum paket dibuka.
  Future<RestorePreparation> prepareRestore({
    required String packagePath,
    String? adminPassword,
    String? recoveryKey,
    AppDataPaths? paths,
    AppSession? session,
  }) async {
    if (session != null) {
      requireCapability(session, Capability.restoreBackup);
    }
    final hasPassword = adminPassword != null && adminPassword.isNotEmpty;
    final hasRecovery = recoveryKey != null && recoveryKey.trim().isNotEmpty;
    if (!hasPassword && !hasRecovery) {
      throw const StoreBackupException(
        'Isi kata sandi admin atau kunci pemulihan cadangan dulu.',
        DiagnosticErrorCode.authFailed,
      );
    }
    final file = File(packagePath);
    if (!await file.exists()) {
      throw const StoreBackupException(
        'Berkas cadangan tidak ditemukan. Periksa path-nya.',
        DiagnosticErrorCode.formatInvalid,
      );
    }
    final int length;
    try {
      length = await file.length();
    } on FileSystemException {
      throw const StoreBackupException(
        'Berkas cadangan tidak dapat dibaca.',
        DiagnosticErrorCode.ioFailed,
      );
    }
    if (length > maxBackupFileBytes) {
      if (paths != null) {
        await _record(
          paths: paths,
          eventCode: 'restore_fail',
          schemaVersion: currentSchemaVersion,
          errorCode: DiagnosticErrorCode.formatInvalid,
        );
      }
      throw const StoreBackupException(
        'Ukuran berkas cadangan melebihi batas 128 MiB. Pilih berkas lain.',
        DiagnosticErrorCode.formatInvalid,
      );
    }
    final List<int> bytes;
    try {
      bytes = await file.readAsBytes();
    } on FileSystemException {
      throw const StoreBackupException(
        'Berkas cadangan tidak dapat dibaca.',
        DiagnosticErrorCode.ioFailed,
      );
    }

    BackupPackageContents? opened;
    Uint8List? recoveryDek;
    try {
      if (hasPassword) {
        opened = await codec.open(
          packageBytes: bytes,
          packagePassword: adminPassword,
          authMetaService: authMetaService,
        );
      } else {
        final normalized = normalizeRecoveryKey(recoveryKey!.trim());
        final authMeta = readBackupHeaderAuthMeta(bytes);
        recoveryDek = await authMetaService.unwrapDek(
          meta: authMeta,
          slot: kSlotRecovery,
          secret: normalized,
        );
        opened = await codec.open(
          packageBytes: bytes,
          packageDekHex: bytesToHex(recoveryDek),
          authMetaService: authMetaService,
        );
      }
      final contents = opened;
      if (contents.manifest.userVersion > currentSchemaVersion) {
        throw StoreBackupException(
          'Cadangan ini dibuat oleh aplikasi yang lebih baru '
          '(skema ${contents.manifest.userVersion}). Perbarui aplikasi dulu.',
          DiagnosticErrorCode.versionNewer,
        );
      }
      zeroBytes(contents.snapshotBytes);
      return RestorePreparation._(
        contents.dek,
        packagePath: packagePath,
        fileName: file.uri.pathSegments.last,
        manifest: contents.manifest,
      );
    } on StoreBackupException {
      _zeroIfAny(opened);
      rethrow;
    } on AuthenticationFailedException {
      _zeroIfAny(opened);
      throw const StoreBackupException(
        'Kata sandi atau kunci pemulihan salah. Periksa lalu coba lagi.',
        DiagnosticErrorCode.authFailed,
      );
    } on RestoreAuthenticationException {
      _zeroIfAny(opened);
      throw const StoreBackupException(
        'Kata sandi atau kunci pemulihan salah. Periksa lalu coba lagi.',
        DiagnosticErrorCode.authFailed,
      );
    } on RecoveryKeyFormatException {
      _zeroIfAny(opened);
      throw const StoreBackupException(
        'Kunci pemulihan harus 25 karakter, boleh dengan tanda hubung.',
        DiagnosticErrorCode.authFailed,
      );
    } on BackupException {
      _zeroIfAny(opened);
      throw const StoreBackupException(
        'Berkas cadangan tidak dikenali. Pilih berkas `.enc` lain.',
        DiagnosticErrorCode.formatInvalid,
      );
    } on RestoreException {
      _zeroIfAny(opened);
      throw const StoreBackupException(
        'Berkas cadangan tidak dapat diverifikasi. Mungkin rusak atau '
        'berbeda perangkat.',
        DiagnosticErrorCode.formatInvalid,
      );
    } on Object {
      _zeroIfAny(opened);
      throw const StoreBackupException(
        'Berkas cadangan tidak dapat dibaca. Pilih berkas `.enc` lain.',
        DiagnosticErrorCode.formatInvalid,
      );
    } finally {
      zeroBytes(recoveryDek);
    }
  }

  /// Menjalankan cadangan pengaman lalu restore; sesi selalu ditutup.
  ///
  /// Bila cadangan pengaman gagal dan [skipSafetyBackup] masih false, exception
  /// [SafetyBackupFailedException] dilempar tanpa menutup sesi/DB. Pemanggil
  /// wajib menampilkan peringatan dan meminta konfirmasi sadar sebelum
  /// memanggil ulang dengan [skipSafetyBackup] = true.
  Future<StoreRestoreOutcome> executeRestore({
    required AppSession session,
    required AppDataPaths paths,
    required RestorePreparation preparation,
    bool skipSafetyBackup = false,
  }) async {
    if (preparation.isDisposed) {
      throw const StoreBackupException(
        'Pratinjau cadangan sudah kedaluwarsa. Pilih berkas lagi.',
        DiagnosticErrorCode.unknown,
      );
    }
    if (!session.isOpen) {
      throw const StoreBackupException(
        'Sesi sudah dikunci. Masuk kembali lalu ulangi pemulihan.',
        DiagnosticErrorCode.unknown,
      );
    }
    requireCapability(session, Capability.restoreBackup);
    final schemaVersion = session.database.userVersion;
    final stopwatch = Stopwatch()..start();
    String? safetyPath;
    if (!skipSafetyBackup) {
      try {
        final safety = await createBackup(
          session: session,
          paths: paths,
          preRestore: true,
        );
        safetyPath = safety.file.path;
      } on StoreBackupException catch (error) {
        throw SafetyBackupFailedException(
          'Cadangan pengaman gagal dibuat: ${error.message}',
          error.code,
        );
      }
    }

    final activeDekHex = session.withDekHex((dekHex) => dekHex);
    session.lock();
    try {
      final result = await restoreService.restore(
        packagePath: preparation.packagePath,
        databasePath: paths.databasePath,
        authMetaPath: paths.authMetaPath,
        packageDekHex: bytesToHex(preparation._dek),
        activeDbDekHex: activeDekHex,
        tempRoot: paths.backupDirectory,
      );
      await _record(
        paths: paths,
        eventCode: 'restore_ok',
        schemaVersion: schemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
      );
      // auth_meta dari paket bisa berasal dari instalasi lain: entri Buka Cepat
      // lama tidak boleh dipakai lagi.
      await _clearDeviceVault();
      return StoreRestoreOutcome(
        result: result,
        safetyBackupPath: safetyPath,
        durationMs: stopwatch.elapsedMilliseconds,
      );
    } on RestoreException catch (error) {
      await _record(
        paths: paths,
        eventCode: 'restore_fail',
        schemaVersion: schemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: _errorCodeForRestore(error),
      );
      throw StoreBackupException(
        _messageForRestore(error),
        _errorCodeForRestore(error),
      );
    } on BackupWriteException {
      // `restoreService.restore` menulis snapshot/rollback lewat
      // `writeBytesAtomically`/`replaceFile`; kegagalan tulis di sana adalah
      // I/O, bukan kesalahan format paket.
      await _record(
        paths: paths,
        eventCode: 'restore_fail',
        schemaVersion: schemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.ioFailed,
      );
      throw const StoreBackupException(
        'Pemulihan gagal menulis data. Berkas rollback dipertahankan; '
        'buka aplikasi lalu coba lagi.',
        DiagnosticErrorCode.ioFailed,
      );
    } on BackupException {
      // BackupException generik dari jalur restore juga berasal dari I/O
      // (snapshot/paket/auth_meta), bukan dari validasi paket masukan.
      await _record(
        paths: paths,
        eventCode: 'restore_fail',
        schemaVersion: schemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.ioFailed,
      );
      throw const StoreBackupException(
        'Pemulihan gagal menulis data. Berkas rollback dipertahankan; '
        'buka aplikasi lalu coba lagi.',
        DiagnosticErrorCode.ioFailed,
      );
    } on FileSystemException {
      await _record(
        paths: paths,
        eventCode: 'restore_fail',
        schemaVersion: schemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.ioFailed,
      );
      throw const StoreBackupException(
        'Pemulihan gagal menulis data. Berkas rollback dipertahankan; '
        'buka aplikasi lalu coba lagi.',
        DiagnosticErrorCode.ioFailed,
      );
    } on Object {
      await _record(
        paths: paths,
        eventCode: 'restore_fail',
        schemaVersion: schemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.unknown,
      );
      throw const StoreBackupException(
        'Pemulihan gagal. Data lama dipertahankan bila memungkinkan; '
        'masuk kembali ke aplikasi.',
        DiagnosticErrorCode.unknown,
      );
    } finally {
      preparation.dispose();
    }
  }

  /// Menjalankan restore saat belum ada sesi terbuka (mis. dari layar awal).
  ///
  /// Dipakai bila pengguna memulihkan cadangan `.enc` sebelum sempat masuk
  /// atau saat database sudah ada tetapi masih terkunci. Bila database aktif
  /// ada, [activeAdminPassword] wajib diisi supaya cadangan pengaman data lama
  /// bisa dibuat dengan kunci yang benar; tanpa itu pemulihan dibatalkan agar
  /// data toko tidak tergantikan tanpa salinan.
  Future<StoreRestoreOutcome> executeRestoreWithoutSession({
    required AppDataPaths paths,
    required RestorePreparation preparation,
    String? activeAdminPassword,
  }) async {
    if (preparation.isDisposed) {
      throw const StoreBackupException(
        'Pratinjau cadangan sudah kedaluwarsa. Pilih berkas lagi.',
        DiagnosticErrorCode.unknown,
      );
    }
    final activeDbFile = File(paths.databasePath);
    final activeDbExists =
        await activeDbFile.exists() && await activeDbFile.length() > 0;
    final stopwatch = Stopwatch()..start();
    Uint8List? activeDek;
    try {
      String? activeDekHex;
      if (activeDbExists) {
        final password = activeAdminPassword?.trim() ?? '';
        if (password.isEmpty) {
          throw const StoreBackupException(
            'Isi kata sandi admin data saat ini dulu supaya cadangan pengaman '
            'bisa dibuat sebelum data diganti.',
            DiagnosticErrorCode.authFailed,
          );
        }
        try {
          final meta = await loadAuthMeta(paths.authMetaPath);
          activeDek = await authMetaService.unwrapDek(
            meta: meta,
            slot: kSlotAdmin,
            secret: password,
          );
        } on Object {
          throw const StoreBackupException(
            'Kata sandi admin data saat ini salah.',
            DiagnosticErrorCode.authFailed,
          );
        }
        activeDekHex = bytesToHex(activeDek);
      }

      final result = await restoreService.restore(
        packagePath: preparation.packagePath,
        databasePath: paths.databasePath,
        authMetaPath: paths.authMetaPath,
        packageDekHex: bytesToHex(preparation._dek),
        activeDbDekHex: activeDekHex,
        tempRoot: paths.backupDirectory,
      );
      await _record(
        paths: paths,
        eventCode: 'restore_ok',
        schemaVersion: currentSchemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
      );
      await _clearDeviceVault();
      return StoreRestoreOutcome(
        result: result,
        safetyBackupPath: result.autoBackupPath,
        durationMs: stopwatch.elapsedMilliseconds,
      );
    } on StoreBackupException catch (error) {
      await _record(
        paths: paths,
        eventCode: 'restore_fail',
        schemaVersion: currentSchemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: error.code,
      );
      rethrow;
    } on RestoreException catch (error) {
      await _record(
        paths: paths,
        eventCode: 'restore_fail',
        schemaVersion: currentSchemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: _errorCodeForRestore(error),
      );
      throw StoreBackupException(
        _messageForRestore(error),
        _errorCodeForRestore(error),
      );
    } on BackupException {
      await _record(
        paths: paths,
        eventCode: 'restore_fail',
        schemaVersion: currentSchemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.ioFailed,
      );
      throw const StoreBackupException(
        'Pemulihan gagal menulis data. Berkas rollback dipertahankan; '
        'buka aplikasi lalu coba lagi.',
        DiagnosticErrorCode.ioFailed,
      );
    } on FileSystemException {
      await _record(
        paths: paths,
        eventCode: 'restore_fail',
        schemaVersion: currentSchemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.ioFailed,
      );
      throw const StoreBackupException(
        'Pemulihan gagal menulis data. Berkas rollback dipertahankan; '
        'buka aplikasi lalu coba lagi.',
        DiagnosticErrorCode.ioFailed,
      );
    } on Object {
      await _record(
        paths: paths,
        eventCode: 'restore_fail',
        schemaVersion: currentSchemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.unknown,
      );
      throw const StoreBackupException(
        'Pemulihan gagal. Data lama dipertahankan bila memungkinkan; '
        'buka aplikasi lalu coba lagi.',
        DiagnosticErrorCode.unknown,
      );
    } finally {
      zeroBytes(activeDek);
      preparation.dispose();
    }
  }

  String _backupPath(
    Directory directory, {
    required bool preRestore,
    String? prefix,
  }) {
    final stamp = clock
        .nowIso8601()
        .replaceAll(RegExp(r'[^0-9]'), '')
        .padRight(17, '0')
        .substring(0, 17);
    final effectivePrefix =
        prefix ?? (preRestore ? kPreRestorePrefix : kRegularBackupPrefix);
    var candidate = File(
      '${directory.path}${Platform.pathSeparator}'
      '$effectivePrefix${stamp}_${randomToken()}$kBackupFileExtension',
    );
    var counter = 1;
    while (candidate.existsSync()) {
      candidate = File(
        '${directory.path}${Platform.pathSeparator}'
        '$effectivePrefix${stamp}_${randomToken()}-${counter++}$kBackupFileExtension',
      );
    }
    return candidate.path;
  }

  /// Memvalidasi header paket `.enc` lalu mengembalikan `auth_meta`-nya.
  ///
  /// Dipakai alur pemulihan maupun ekspor `.enc` agar aturan header tetap satu
  /// sumber: magic `PSRBAK01`, versi format, panjang header, dan `auth_meta`.
  /// [bytes] boleh hanya awalan berkas (header + body nonce).
  static AuthMeta readBackupHeaderAuthMeta(List<int> bytes) {
    const magicLength = 8;
    const fixedHeaderLength = magicLength + 1 + 4;
    if (bytes.length < fixedHeaderLength + 12) {
      throw const StoreBackupException(
        'Berkas cadangan terlalu pendek atau bukan paket posarus.',
        DiagnosticErrorCode.formatInvalid,
      );
    }
    final magic = ascii.decode(bytes.sublist(0, magicLength));
    if (magic != kBackupPackageMagic) {
      throw const StoreBackupException(
        'Berkas ini bukan paket cadangan posarus.',
        DiagnosticErrorCode.formatInvalid,
      );
    }
    if (bytes[magicLength] != kBackupPackageFormatVersion) {
      throw const StoreBackupException(
        'Versi berkas cadangan tidak didukung.',
        DiagnosticErrorCode.formatInvalid,
      );
    }
    final headerLength =
        (bytes[magicLength + 1] << 24) |
        (bytes[magicLength + 2] << 16) |
        (bytes[magicLength + 3] << 8) |
        bytes[magicLength + 4];
    if (headerLength < 2 ||
        headerLength > kBackupMaxHeaderBytes ||
        fixedHeaderLength + headerLength > bytes.length) {
      throw const StoreBackupException(
        'Header berkas cadangan tidak lengkap.',
        DiagnosticErrorCode.formatInvalid,
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(
        utf8.decode(
          bytes.sublist(fixedHeaderLength, fixedHeaderLength + headerLength),
        ),
      );
    } on FormatException {
      throw const StoreBackupException(
        'Header berkas cadangan bukan JSON yang valid.',
        DiagnosticErrorCode.formatInvalid,
      );
    }
    if (decoded is! Map) {
      throw const StoreBackupException(
        'Header berkas cadangan tidak dikenal.',
        DiagnosticErrorCode.formatInvalid,
      );
    }
    final json = Map<String, Object?>.from(decoded);
    final authMetaRaw = json['auth_meta'];
    if (authMetaRaw is! Map) {
      throw const StoreBackupException(
        'Kunci pada berkas cadangan tidak lengkap.',
        DiagnosticErrorCode.formatInvalid,
      );
    }
    try {
      return AuthMeta.fromJson(Map<String, Object?>.from(authMetaRaw));
    } on Object {
      throw const StoreBackupException(
        'Kunci pada berkas cadangan tidak valid.',
        DiagnosticErrorCode.formatInvalid,
      );
    }
  }

  String _messageForRestore(RestoreException error) {
    if (_errorCodeForRestore(error) == DiagnosticErrorCode.versionNewer) {
      return 'Cadangan ini dibuat oleh aplikasi yang lebih baru. '
          'Perbarui aplikasi dulu, lalu coba lagi.';
    }
    return 'Pemulihan dibatalkan: berkas cadangan tidak cocok, rusak, atau '
        'kuncinya berbeda. Data toko saat ini tidak diubah.';
  }

  DiagnosticErrorCode _errorCodeForRestore(RestoreException error) {
    // Klasifikasi memakai tipe exception, bukan potongan teks pesan, sehingga
    // perubahan kalimat UI tidak mengubah kode log.
    if (error is RestoreVersionNewerException) {
      return DiagnosticErrorCode.versionNewer;
    }
    if (error is RestoreAuthenticationException) {
      return DiagnosticErrorCode.authFailed;
    }
    return DiagnosticErrorCode.formatInvalid;
  }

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
      // Log tidak boleh menggagalkan backup/restore.
    }
  }

  Future<void> _clearDeviceVault() async {
    try {
      // `auth_meta` dari paket bisa berasal dari instalasi lain. Opt-in lokal
      // wajib dimatikan lebih dulu (metadata non-biometrik, tanpa prompt) agar
      // status setelah restart tidak menawarkan Buka Cepat yang sudah basi.
      try {
        await deviceVault.setOptedIn(false);
      } finally {
        await deviceVault.clear();
      }
    } on Object {
      // Vault gagal dibersihkan tidak boleh menutupi restore yang sudah sukses;
      // entri tetap tidak dipakai karena fingerprint auth_meta sudah berubah.
    }
  }

  void _zeroIfAny(BackupPackageContents? contents) {
    if (contents != null) {
      zeroBytes(contents.dek);
      zeroBytes(contents.snapshotBytes);
    }
  }
}
