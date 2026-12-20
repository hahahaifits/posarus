import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/store_backup_service.dart';
import 'package:kasir_app/domain/services/store_settings_service.dart';

import '_support.dart';

void main() {
  final clock = Clock.fixed(DateTime.utc(2026, 12, 20, 10));
  late Directory directory;
  late AppDataPaths paths;
  late SetupResult setup;
  late StoreSettingsService settings;
  late StoreBackupService service;

  setUp(() async {
    directory = createTestDirectory('posarus_backup_automation');
    paths = testPaths(directory);
    setup = await fastSetup(paths);
    settings = StoreSettingsService(clock: clock);
    service = StoreBackupService(settings: settings, clock: clock);
  });

  tearDown(() {
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    deleteTestDirectory(directory);
  });

  File writeBackupFile(String name, DateTime modifiedAt) {
    final file = File(
      '${paths.backupDirectoryPath}${Platform.pathSeparator}$name',
    );
    file.createSync(recursive: true);
    file.writeAsStringSync('uji');
    file.setLastModifiedSync(modifiedAt);
    return file;
  }

  test('jadwal cadangan otomatis jatuh tempo sesuai mode', () {
    final now = clock.nowUtc();

    expect(
      isAutoBackupDue(
        config: const AutoBackupConfig(),
        nowUtc: now,
        lastRunAt: null,
      ),
      isFalse,
    );
    expect(
      isAutoBackupDue(
        config: const AutoBackupConfig(mode: AutoBackupMode.daily),
        nowUtc: now,
        lastRunAt: now.subtract(const Duration(days: 1)),
      ),
      isTrue,
    );
    expect(
      isAutoBackupDue(
        config: const AutoBackupConfig(mode: AutoBackupMode.weekly),
        nowUtc: now,
        lastRunAt: now.subtract(const Duration(days: 6)),
      ),
      isFalse,
    );
    expect(
      isAutoBackupDue(
        config: const AutoBackupConfig(mode: AutoBackupMode.weekly),
        nowUtc: now,
        lastRunAt: now.subtract(const Duration(days: 7)),
      ),
      isTrue,
    );
    expect(
      isAutoBackupDue(
        config: const AutoBackupConfig(mode: AutoBackupMode.monthly),
        nowUtc: now,
        lastRunAt: now.subtract(const Duration(days: 29)),
      ),
      isFalse,
    );
    expect(
      isAutoBackupDue(
        config: const AutoBackupConfig(mode: AutoBackupMode.monthly),
        nowUtc: now,
        lastRunAt: now.subtract(const Duration(days: 30)),
      ),
      isTrue,
    );
    expect(
      isAutoBackupDue(
        config: const AutoBackupConfig(
          mode: AutoBackupMode.custom,
          customDays: 3,
        ),
        nowUtc: now,
        lastRunAt: now.subtract(const Duration(days: 2)),
      ),
      isFalse,
    );
    expect(
      isAutoBackupDue(
        config: const AutoBackupConfig(
          mode: AutoBackupMode.custom,
          customDays: 3,
        ),
        nowUtc: now,
        lastRunAt: now.subtract(const Duration(days: 3)),
      ),
      isTrue,
    );
    expect(
      isAutoBackupDue(
        config: const AutoBackupConfig(mode: AutoBackupMode.daily),
        nowUtc: now,
        lastRunAt: null,
      ),
      isTrue,
    );
  });

  test(
    'cadangan otomatis memakai awalan auto_ dan mencatat waktu jalan',
    () async {
      await settings.saveAutoBackupConfig(
        session: setup.session,
        paths: paths,
        config: const AutoBackupConfig(mode: AutoBackupMode.daily),
      );
      await settings.recordBackup(
        session: setup.session,
        createdAtUtc: clock.nowUtc().subtract(const Duration(days: 2)),
        fileName: 'posarus_lama.enc',
      );

      final result = await service.runAutoBackupIfDue(
        session: setup.session,
        paths: paths,
      );

      expect(result.ran, isTrue);
      expect(result.errorMessage, isNull);
      expect(result.outcome!.file.name, startsWith(kAutoBackupPrefix));
      expect(result.outcome!.file.name, endsWith(kBackupFileExtension));

      final automation = await settings.readBackupAutomation(
        session: setup.session,
      );
      expect(automation.lastAutoBackupAt, isNotNull);
      expect(
        automation.lastAutoBackupAt!.isAtSameMomentAs(clock.nowUtc()),
        isTrue,
      );
    },
  );

  test('cadangan otomatis tidak berjalan bila belum jatuh tempo', () async {
    await settings.saveAutoBackupConfig(
      session: setup.session,
      paths: paths,
      config: const AutoBackupConfig(mode: AutoBackupMode.weekly),
    );
    await settings.recordBackup(
      session: setup.session,
      createdAtUtc: clock.nowUtc(),
      fileName: 'posarus_baru.enc',
    );

    final result = await service.runAutoBackupIfDue(
      session: setup.session,
      paths: paths,
    );

    expect(result.ran, isFalse);
    final files = await service.listBackupFiles(paths);
    expect(
      files.where((file) => file.name.startsWith(kAutoBackupPrefix)),
      isEmpty,
    );
  });

  test('aturan retensi ditolak tanpa izin admin', () async {
    await expectLater(
      settings.saveBackupRetention(
        session: setup.session,
        paths: paths,
        config: const BackupRetentionConfig(
          mode: BackupRetentionMode.count,
          value: 2,
        ),
        adminApproved: false,
      ),
      throwsA(isA<SettingsAuthorizationException>()),
    );
    await expectLater(
      service.applyRetention(
        session: setup.session,
        paths: paths,
        adminApproved: false,
      ),
      throwsA(isA<StoreBackupException>()),
    );
  });

  test(
    'retensi count hanya menghapus .enc aplikasi di luar N terbaru',
    () async {
      final newest = writeBackupFile(
        'posarus_20261220100000000_aaa.enc',
        DateTime.utc(2026, 12, 20, 10),
      );
      final second = writeBackupFile(
        'auto_20261220090000000_bbb.enc',
        DateTime.utc(2026, 12, 20, 9),
      );
      final third = writeBackupFile(
        'pre_restore_20261220080000000_ccc.enc',
        DateTime.utc(2026, 12, 20, 8),
      );
      final manual = writeBackupFile(
        'catatan_manual.enc',
        DateTime.utc(2026, 12, 20, 7),
      );
      final unmanaged = writeBackupFile(
        'lainnya_20261220060000000_ddd.enc',
        DateTime.utc(2026, 12, 20, 6),
      );
      final notEnc = writeBackupFile(
        'posarus_20261220050000000_eee.txt',
        DateTime.utc(2026, 12, 20, 5),
      );

      await settings.saveBackupRetention(
        session: setup.session,
        paths: paths,
        config: const BackupRetentionConfig(
          mode: BackupRetentionMode.count,
          value: 2,
        ),
        adminApproved: true,
      );
      final result = await service.applyRetention(
        session: setup.session,
        paths: paths,
        adminApproved: true,
      );

      expect(result.deletedCount, 1);
      expect(result.failedCount, 0);
      expect(third.existsSync(), isFalse);
      expect(newest.existsSync(), isTrue);
      expect(second.existsSync(), isTrue);
      expect(manual.existsSync(), isTrue);
      expect(unmanaged.existsSync(), isTrue);
      expect(notEnc.existsSync(), isTrue);
    },
  );

  test(
    'retensi hari membersihkan berkas lama tetapi menyisakan terbaru',
    () async {
      final newest = writeBackupFile(
        'posarus_20261220090000000_aaa.enc',
        DateTime.utc(2026, 12, 20, 9),
      );
      final oldAuto = writeBackupFile(
        'auto_20261201090000000_bbb.enc',
        DateTime.utc(2026, 12, 1, 9),
      );
      final oldManual = writeBackupFile(
        'manual_lama.enc',
        DateTime.utc(2026, 12, 1, 8),
      );

      await settings.saveBackupRetention(
        session: setup.session,
        paths: paths,
        config: const BackupRetentionConfig(
          mode: BackupRetentionMode.days,
          value: 7,
        ),
        adminApproved: true,
      );
      final result = await service.applyRetention(
        session: setup.session,
        paths: paths,
        adminApproved: true,
      );

      expect(result.deletedCount, 1);
      expect(oldAuto.existsSync(), isFalse);
      expect(newest.existsSync(), isTrue);
      expect(oldManual.existsSync(), isTrue);
    },
  );

  test('retensi tidak pernah menghapus satu-satunya cadangan', () async {
    final only = writeBackupFile(
      'posarus_20261201090000000_aaa.enc',
      DateTime.utc(2026, 12, 1, 9),
    );

    await settings.saveBackupRetention(
      session: setup.session,
      paths: paths,
      config: const BackupRetentionConfig(
        mode: BackupRetentionMode.days,
        value: 1,
      ),
      adminApproved: true,
    );
    final result = await service.applyRetention(
      session: setup.session,
      paths: paths,
      adminApproved: true,
    );

    expect(result.deletedCount, 0);
    expect(only.existsSync(), isTrue);
  });
}
