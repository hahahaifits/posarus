import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/aead.dart';
import 'package:kasir_app/core/crypto/auth_meta.dart';
import 'package:kasir_app/core/db/migrations/migrator.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/backup/backup_errors.dart';
import 'package:kasir_app/domain/backup/backup_io.dart';
import 'package:kasir_app/domain/backup/backup_manifest.dart';
import 'package:kasir_app/domain/backup/backup_package.dart';
import 'package:kasir_app/domain/backup/backup_service.dart';
import 'package:kasir_app/domain/backup/restore_service.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/diagnostic_log_service.dart';
import 'package:kasir_app/domain/services/store_backup_service.dart';
import 'package:kasir_app/domain/services/store_settings_service.dart';
import 'package:sqlite3/sqlite3.dart';

import '_support.dart';

/// Selalu gagal agar jalur cadangan pengaman bisa diuji tanpa merusak disk.
class _FailingBackupService extends BackupService {
  const _FailingBackupService();

  @override
  Future<BackupResult> createBackup({
    required Database db,
    required String dekHex,
    required String authMetaPath,
    required String outputPath,
    required String appVersion,
    Directory? tempRoot,
  }) async {
    throw const BackupException('kegagalan uji cadangan');
  }
}

/// Melempar error yang diinjeksi agar pemetaan kode log dapat diuji.
class _ThrowingBackupService extends BackupService {
  const _ThrowingBackupService(this.error);

  final Object error;

  @override
  Future<BackupResult> createBackup({
    required Database db,
    required String dekHex,
    required String authMetaPath,
    required String outputPath,
    required String appVersion,
    Directory? tempRoot,
  }) async {
    throw error;
  }
}

/// Melempar error restore yang diinjeksi agar pemetaan kode log dapat diuji.
class _ThrowingRestoreService extends RestoreService {
  const _ThrowingRestoreService(this.error);

  final Object error;

  @override
  Future<RestoreResult> restore({
    required String packagePath,
    required String databasePath,
    required String authMetaPath,
    String? packagePassword,
    String? packageDekHex,
    String? activeDbDekHex,
    String? autoBackupPath,
    Directory? tempRoot,
  }) async {
    throw error;
  }
}

Future<String> _writeNewerPackage(
  Directory directory, {
  required String password,
}) async {
  final dek = const Aead().generateKey();
  final authMeta = await const AuthMetaService().create(
    adminPassword: password,
    recoveryKey: 'recovery-uji-123',
    dek: dek,
    iterations: 20,
  );
  final snapshot = Uint8List.fromList(<int>[1, 2, 3, 4, 5]);
  final manifest = BackupManifest(
    userVersion: currentSchemaVersion + 1,
    appVersion: '9.0.0',
    snapshotSha256: await sha256Hex(snapshot),
    snapshotBytes: snapshot.length,
    transactionCount: 0,
    cipherVersion: 'uji-cipher',
    createdAt: formatUtcIso8601(DateTime.utc(2026, 12, 20, 10)),
  );
  final bytes = await const BackupPackageCodec().encode(
    dek: dek,
    authMeta: authMeta,
    manifest: manifest,
    snapshotBytes: snapshot,
  );
  final file = File('${directory.path}${Platform.pathSeparator}newer.enc');
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}

void main() {
  final clock = Clock.fixed(DateTime.utc(2026, 12, 20, 10));
  late Directory directory;
  late AppDataPaths paths;
  late SetupResult setup;
  late StoreSettingsService settings;
  late StoreBackupService service;

  setUp(() async {
    directory = createTestDirectory('posarus_store_backup');
    paths = testPaths(directory);
    setup = await fastSetup(paths);
    settings = StoreSettingsService(clock: clock);
    service = StoreBackupService(
      settings: settings,
      clock: clock,
      appVersion: '1.2.3',
    );
  });

  tearDown(() {
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    deleteTestDirectory(directory);
  });

  test('membuat paket .enc dan mencatat status cadangan terakhir', () async {
    final outcome = await service.createBackup(
      session: setup.session,
      paths: paths,
    );

    expect(outcome.file.name, startsWith('posarus_'));
    expect(outcome.file.name, endsWith('.enc'));
    expect(File(outcome.file.path).existsSync(), isTrue);
    expect(outcome.result.manifest.appVersion, '1.2.3');
    expect(outcome.result.manifest.userVersion, currentSchemaVersion);
    expect(outcome.result.manifest.transactionCount, 0);
    expect(outcome.updatedLastBackup, isTrue);

    final profile = await settings.readProfile(
      session: setup.session,
      paths: paths,
    );
    expect(profile.lastBackupFile, outcome.file.name);
    expect(
      profile.lastBackupAt,
      DateTime.parse(outcome.result.manifest.createdAt).toUtc(),
    );

    final files = await service.listBackupFiles(paths);
    expect(files.map((file) => file.name), contains(outcome.file.name));
    expect(files.every((file) => file.name.endsWith('.enc')), isTrue);
  });

  test(
    'cadangan pengaman pra-restore tidak mengubah status terakhir',
    () async {
      final regular = await service.createBackup(
        session: setup.session,
        paths: paths,
      );
      final profileBefore = await settings.readProfile(
        session: setup.session,
        paths: paths,
      );

      final safety = await service.createBackup(
        session: setup.session,
        paths: paths,
        preRestore: true,
      );

      expect(safety.file.name, startsWith(kPreRestorePrefix));
      expect(safety.file.isPreRestore, isTrue);
      expect(safety.updatedLastBackup, isFalse);

      final profileAfter = await settings.readProfile(
        session: setup.session,
        paths: paths,
      );
      expect(profileAfter.lastBackupFile, profileBefore.lastBackupFile);
      expect(profileAfter.lastBackupAt, profileBefore.lastBackupAt);
      expect(regular.file.name, isNot(safety.file.name));
    },
  );

  test(
    'pratinjau memverifikasi password dan melepas DEK saat dibuang',
    () async {
      final backup = await service.createBackup(
        session: setup.session,
        paths: paths,
      );

      await expectLater(
        service.prepareRestore(
          packagePath: backup.file.path,
          adminPassword: 'salah-sekali',
        ),
        throwsA(
          isA<StoreBackupException>()
              .having(
                (error) => error.code,
                'code',
                DiagnosticErrorCode.authFailed,
              )
              .having(
                (error) => error.message,
                'message',
                isNot(contains('salah-sekali')),
              ),
        ),
      );

      await expectLater(
        service.prepareRestore(packagePath: backup.file.path),
        throwsA(isA<StoreBackupException>()),
      );

      await expectLater(
        service.prepareRestore(
          packagePath:
              '${directory.path}${Platform.pathSeparator}tidak-ada.enc',
          adminPassword: 'password-uji-123',
        ),
        throwsA(isA<StoreBackupException>()),
      );

      final preparation = await service.prepareRestore(
        packagePath: backup.file.path,
        adminPassword: 'password-uji-123',
      );
      expect(preparation.manifest.userVersion, currentSchemaVersion);
      expect(preparation.fileName, backup.file.name);
      expect(preparation.isDisposed, isFalse);
      preparation.dispose();
      expect(preparation.isDisposed, isTrue);

      await expectLater(
        service.executeRestore(
          session: setup.session,
          paths: paths,
          preparation: preparation,
        ),
        throwsA(isA<StoreBackupException>()),
      );
      expect(setup.session.isOpen, isTrue);
    },
  );

  test('pratinjau bisa memakai recovery key', () async {
    final backup = await service.createBackup(
      session: setup.session,
      paths: paths,
    );

    final preparation = await service.prepareRestore(
      packagePath: backup.file.path,
      recoveryKey: setup.recoveryKey,
    );
    expect(preparation.fileName, backup.file.name);
    preparation.dispose();

    await expectLater(
      service.prepareRestore(
        packagePath: backup.file.path,
        recoveryKey: 'AAAAA-BBBBB-CCCCC-DDDDD-EEEEE',
      ),
      throwsA(
        isA<StoreBackupException>().having(
          (error) => error.code,
          'code',
          DiagnosticErrorCode.authFailed,
        ),
      ),
    );
  });

  test('berkas melebihi batas ukuran ditolak tanpa dibaca penuh', () async {
    final backup = await service.createBackup(
      session: setup.session,
      paths: paths,
    );
    // Berkas nyata jauh di bawah batas bawaan, jadi tidak ada berkas raksasa.
    expect(backup.file.sizeBytes, lessThanOrEqualTo(kMaxBackupFileBytes));
    expect(kMaxBackupFileBytes, 128 * 1024 * 1024);

    // Batas diinjeksi kecil agar jalur penolakan teruji tanpa disk besar.
    final limited = StoreBackupService(
      settings: settings,
      clock: clock,
      maxBackupFileBytes: 16,
    );

    await expectLater(
      limited.prepareRestore(
        packagePath: backup.file.path,
        adminPassword: 'password-uji-123',
        paths: paths,
      ),
      throwsA(
        isA<StoreBackupException>()
            .having(
              (error) => error.code,
              'code',
              DiagnosticErrorCode.formatInvalid,
            )
            .having(
              (error) => error.message,
              'message',
              contains('melebihi batas 128 MiB'),
            )
            .having(
              (error) => error.message,
              'message',
              isNot(contains(backup.file.path)),
            ),
      ),
    );

    // Berkas tetap ada (tidak dihapus) dan log diagnostik tersanitasi tercatat.
    expect(File(backup.file.path).existsSync(), isTrue);
    final log = await DiagnosticLogService(directory: directory).read();
    final failure = log.entries.where(
      (entry) => entry.eventCode == 'restore_fail',
    );
    expect(failure, hasLength(1));
    expect(failure.single.errorCode, DiagnosticErrorCode.formatInvalid.code);
    expect(
      jsonEncode(failure.single.toJson()),
      isNot(contains('password-uji-123')),
    );
  });

  test('paket dengan skema lebih baru ditolak dengan pesan jelas', () async {
    final path = await _writeNewerPackage(
      directory,
      password: 'password-uji-123',
    );

    await expectLater(
      service.prepareRestore(
        packagePath: path,
        adminPassword: 'password-uji-123',
      ),
      throwsA(
        isA<StoreBackupException>()
            .having(
              (error) => error.code,
              'code',
              DiagnosticErrorCode.versionNewer,
            )
            .having(
              (error) => error.message,
              'message',
              contains('Perbarui aplikasi'),
            ),
      ),
    );
  });

  test(
    'restore menutup sesi, membuat cadangan pengaman, lalu data kembali',
    () async {
      final backup = await service.createBackup(
        session: setup.session,
        paths: paths,
      );
      await settings.updateStoreProfile(
        session: setup.session,
        paths: paths,
        storeName: 'Toko Setelah Backup',
        storeTimezone: '+08:00',
      );

      final preparation = await service.prepareRestore(
        packagePath: backup.file.path,
        adminPassword: 'password-uji-123',
      );
      final outcome = await service.executeRestore(
        session: setup.session,
        paths: paths,
        preparation: preparation,
      );

      expect(setup.session.isOpen, isFalse);
      expect(outcome.result.userVersion, currentSchemaVersion);
      expect(outcome.result.transactionCount, 0);
      expect(outcome.safetyBackupPath, isNotNull);
      expect(
        File(outcome.safetyBackupPath!).uri.pathSegments.last,
        startsWith(kPreRestorePrefix),
      );
      expect(File(outcome.safetyBackupPath!).existsSync(), isTrue);
      expect(preparation.isDisposed, isTrue);

      final reopened = await const AppBootstrap().unlockWithPassword(
        paths: paths,
        password: 'password-uji-123',
      );
      expect(reopened.storeName, 'Warung Tes');
      expect(reopened.storeTimezone, '+07:00');
      reopened.lock();
    },
  );

  test(
    'restore dengan sesi mematikan opt-in Buka Cepat tanpa memeriksa entri',
    () async {
      final vault = FakeDeviceVault()
        ..optedIn = true
        ..binding = 'a' * 64
        ..dek = Uint8List.fromList(List<int>.filled(32, 5));
      final vaultService = StoreBackupService(
        deviceVault: vault,
        settings: settings,
        clock: clock,
        appVersion: '1.2.3',
      );
      final backup = await vaultService.createBackup(
        session: setup.session,
        paths: paths,
      );
      final preparation = await vaultService.prepareRestore(
        packagePath: backup.file.path,
        adminPassword: 'password-uji-123',
      );

      await vaultService.executeRestore(
        session: setup.session,
        paths: paths,
        preparation: preparation,
      );

      expect(vault.optedIn, isFalse);
      vault.hasEntryCount = 0;
      final status = await AppBootstrap(deviceVault: vault).deviceVaultStatus();
      expect(status.optedIn, isFalse);
      expect(status.canFastUnlock, isFalse);
      expect(vault.hasEntryCount, 0);
    },
  );

  test(
    'cadangan pengaman gagal: sesi tetap terbuka sampai dikonfirmasi',
    () async {
      final backup = await service.createBackup(
        session: setup.session,
        paths: paths,
      );
      final preparation = await service.prepareRestore(
        packagePath: backup.file.path,
        adminPassword: 'password-uji-123',
      );
      final failing = StoreBackupService(
        backupService: const _FailingBackupService(),
        settings: settings,
        clock: clock,
      );

      await expectLater(
        failing.executeRestore(
          session: setup.session,
          paths: paths,
          preparation: preparation,
        ),
        throwsA(
          isA<SafetyBackupFailedException>().having(
            (error) => error.message,
            'message',
            contains('Cadangan pengaman gagal dibuat'),
          ),
        ),
      );
      expect(setup.session.isOpen, isTrue);
      expect(preparation.isDisposed, isFalse);

      final outcome = await failing.executeRestore(
        session: setup.session,
        paths: paths,
        preparation: preparation,
        skipSafetyBackup: true,
      );
      expect(setup.session.isOpen, isFalse);
      expect(outcome.safetyBackupPath, isNull);
      expect(outcome.result.userVersion, currentSchemaVersion);
    },
  );

  test(
    'error I/O BackupException dipetakan ke ioFailed dan log tersanitasi',
    () async {
      final failing = StoreBackupService(
        backupService: const _ThrowingBackupService(
          BackupException(
            'Gagal snapshot ke D:/rahasia/toko/posarus.db '
            '(password-uji-123)',
          ),
        ),
        settings: settings,
        clock: clock,
      );

      await expectLater(
        failing.createBackup(session: setup.session, paths: paths),
        throwsA(
          isA<StoreBackupException>()
              .having(
                (error) => error.code,
                'code',
                DiagnosticErrorCode.ioFailed,
              )
              .having(
                (error) => error.message,
                'message',
                isNot(contains('rahasia')),
              )
              .having(
                (error) => error.message,
                'message',
                isNot(contains('password-uji-123')),
              ),
        ),
      );

      // Tidak ada paket setengah jadi yang tertinggal di folder cadangan.
      final entries = paths.backupDirectory.existsSync()
          ? paths.backupDirectory.listSync()
          : const <FileSystemEntity>[];
      expect(entries.whereType<File>(), isEmpty);

      final log = await DiagnosticLogService(directory: directory).read();
      final failures = log.entries
          .where((entry) => entry.eventCode == 'backup_fail')
          .toList();
      expect(failures, hasLength(1));
      expect(failures.single.errorCode, DiagnosticErrorCode.ioFailed.code);
      final encoded = jsonEncode(failures.single.toJson());
      expect(encoded, isNot(contains('rahasia')));
      expect(encoded, isNot(contains('password-uji-123')));
      expect(encoded, isNot(contains('Gagal snapshot')));
    },
  );

  test('BackupFormatException tetap dipetakan ke formatInvalid', () async {
    final failing = StoreBackupService(
      backupService: const _ThrowingBackupService(
        BackupFormatException('DEK paket harus 32 byte.'),
      ),
      settings: settings,
      clock: clock,
    );

    await expectLater(
      failing.createBackup(session: setup.session, paths: paths),
      throwsA(
        isA<StoreBackupException>()
            .having(
              (error) => error.code,
              'code',
              DiagnosticErrorCode.formatInvalid,
            )
            .having(
              (error) => error.message,
              'message',
              isNot(contains('DEK')),
            ),
      ),
    );

    final log = await DiagnosticLogService(directory: directory).read();
    final failures = log.entries
        .where((entry) => entry.eventCode == 'backup_fail')
        .toList();
    expect(failures, hasLength(1));
    expect(failures.single.errorCode, DiagnosticErrorCode.formatInvalid.code);
  });

  test(
    'BackupWriteException saat restore dipetakan ke ioFailed dan tersanitasi',
    () async {
      final backup = await service.createBackup(
        session: setup.session,
        paths: paths,
      );
      final preparation = await service.prepareRestore(
        packagePath: backup.file.path,
        adminPassword: 'password-uji-123',
      );
      final failing = StoreBackupService(
        restoreService: const _ThrowingRestoreService(
          BackupWriteException(
            'Gagal menulis D:/rahasia/toko/posarus.db (password-uji-123)',
          ),
        ),
        settings: settings,
        clock: clock,
      );

      await expectLater(
        failing.executeRestore(
          session: setup.session,
          paths: paths,
          preparation: preparation,
          skipSafetyBackup: true,
        ),
        throwsA(
          isA<StoreBackupException>()
              .having(
                (error) => error.code,
                'code',
                DiagnosticErrorCode.ioFailed,
              )
              .having(
                (error) => error.message,
                'message',
                isNot(contains('rahasia')),
              )
              .having(
                (error) => error.message,
                'message',
                isNot(contains('password-uji-123')),
              ),
        ),
      );
      expect(preparation.isDisposed, isTrue);

      final log = await DiagnosticLogService(directory: directory).read();
      final failures = log.entries
          .where((entry) => entry.eventCode == 'restore_fail')
          .toList();
      expect(failures, hasLength(1));
      expect(failures.single.errorCode, DiagnosticErrorCode.ioFailed.code);
      final encoded = jsonEncode(failures.single.toJson());
      expect(encoded, isNot(contains('rahasia')));
      expect(encoded, isNot(contains('password-uji-123')));
    },
  );

  test('BackupException generik saat restore dipetakan ke ioFailed', () async {
    final backup = await service.createBackup(
      session: setup.session,
      paths: paths,
    );
    final preparation = await service.prepareRestore(
      packagePath: backup.file.path,
      adminPassword: 'password-uji-123',
    );
    final failing = StoreBackupService(
      restoreService: const _ThrowingRestoreService(
        BackupException('kegagalan I/O restore'),
      ),
      settings: settings,
      clock: clock,
    );

    await expectLater(
      failing.executeRestore(
        session: setup.session,
        paths: paths,
        preparation: preparation,
        skipSafetyBackup: true,
      ),
      throwsA(
        isA<StoreBackupException>().having(
          (error) => error.code,
          'code',
          DiagnosticErrorCode.ioFailed,
        ),
      ),
    );

    final log = await DiagnosticLogService(directory: directory).read();
    final failures = log.entries
        .where((entry) => entry.eventCode == 'restore_fail')
        .toList();
    expect(failures, hasLength(1));
    expect(failures.single.errorCode, DiagnosticErrorCode.ioFailed.code);
    expect(
      jsonEncode(failures.single.toJson()),
      isNot(contains('kegagalan I/O restore')),
    );
  });

  test(
    'versi skema lebih baru diklasifikasi dari tipe exception, bukan teks',
    () async {
      final backup = await service.createBackup(
        session: setup.session,
        paths: paths,
      );
      final preparation = await service.prepareRestore(
        packagePath: backup.file.path,
        adminPassword: 'password-uji-123',
      );
      final failing = StoreBackupService(
        restoreService: _ThrowingRestoreService(
          RestoreVersionNewerException(
            packageUserVersion: currentSchemaVersion + 1,
            appUserVersion: currentSchemaVersion,
          ),
        ),
        settings: settings,
        clock: clock,
      );

      await expectLater(
        failing.executeRestore(
          session: setup.session,
          paths: paths,
          preparation: preparation,
          skipSafetyBackup: true,
        ),
        throwsA(
          isA<StoreBackupException>()
              .having(
                (error) => error.code,
                'code',
                DiagnosticErrorCode.versionNewer,
              )
              .having(
                (error) => error.message,
                'message',
                contains('Perbarui aplikasi'),
              ),
        ),
      );

      final log = await DiagnosticLogService(directory: directory).read();
      final failures = log.entries
          .where((entry) => entry.eventCode == 'restore_fail')
          .toList();
      expect(failures, hasLength(1));
      expect(failures.single.errorCode, DiagnosticErrorCode.versionNewer.code);
    },
  );

  test(
    'RestoreException umum bertulisan "lebih baru" tidak otomatis versionNewer',
    () async {
      final backup = await service.createBackup(
        session: setup.session,
        paths: paths,
      );
      final preparation = await service.prepareRestore(
        packagePath: backup.file.path,
        adminPassword: 'password-uji-123',
      );
      final failing = StoreBackupService(
        restoreService: const _ThrowingRestoreService(
          RestoreException('Cadangan dari aplikasi lebih baru (skema 99).'),
        ),
        settings: settings,
        clock: clock,
      );

      await expectLater(
        failing.executeRestore(
          session: setup.session,
          paths: paths,
          preparation: preparation,
          skipSafetyBackup: true,
        ),
        throwsA(
          isA<StoreBackupException>().having(
            (error) => error.code,
            'code',
            DiagnosticErrorCode.formatInvalid,
          ),
        ),
      );
    },
  );
}
