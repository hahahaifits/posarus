import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/db/migrations/migrator.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/backup/backup_manifest.dart';
import 'package:kasir_app/domain/backup/backup_service.dart';
import 'package:kasir_app/domain/backup/restore_service.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/diagnostic_log_service.dart';
import 'package:kasir_app/domain/services/staff_directory_service.dart';
import 'package:kasir_app/domain/services/staff_roles.dart';
import 'package:kasir_app/domain/services/store_backup_service.dart';
import 'package:kasir_app/domain/services/store_settings_service.dart';
import 'package:kasir_app/features/backup/backup_export_saver.dart';
import 'package:kasir_app/features/backup/backup_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

/// Layanan palsu: semua I/O sudah disiapkan di luar zona fake-async tes.
class _FakeStoreBackupService extends StoreBackupService {
  _FakeStoreBackupService({
    required this.files,
    required this.created,
    required this.prepared,
    this.failSafetyBackup = false,
    this.prepareError,
    this.createError,
    StoreSettingsService? settings,
  }) : super(settings: settings ?? const StoreSettingsService());

  final List<BackupFileInfo> files;
  final StoreBackupOutcome created;
  final RestorePreparation prepared;
  final bool failSafetyBackup;
  final StoreBackupException? prepareError;
  final StoreBackupException? createError;

  /// Path terakhir yang diterima alur restore.
  String? lastPackagePath;

  @override
  Future<List<BackupFileInfo>> listBackupFiles(AppDataPaths paths) async =>
      List<BackupFileInfo>.of(files);

  @override
  Future<StoreBackupOutcome> createBackup({
    required AppSession session,
    required AppDataPaths paths,
    bool preRestore = false,
    String? prefix,
  }) async {
    final error = createError;
    if (error != null) {
      throw error;
    }
    if (!files.any((file) => file.name == created.file.name)) {
      files.insert(0, created.file);
    }
    await settings.recordBackup(
      session: session,
      createdAtUtc: DateTime.parse(created.result.manifest.createdAt),
      fileName: created.file.name,
    );
    return created;
  }

  @override
  Future<RestorePreparation> prepareRestore({
    required String packagePath,
    String? adminPassword,
    String? recoveryKey,
    AppDataPaths? paths,
    AppSession? session,
  }) async {
    lastPackagePath = packagePath;
    final error = prepareError;
    if (error != null) {
      throw error;
    }
    return prepared;
  }

  @override
  Future<StoreRestoreOutcome> executeRestore({
    required AppSession session,
    required AppDataPaths paths,
    required RestorePreparation preparation,
    bool skipSafetyBackup = false,
  }) async {
    if (failSafetyBackup && !skipSafetyBackup) {
      throw const SafetyBackupFailedException(
        'Cadangan pengaman gagal dibuat: ruang penyimpanan penuh.',
        DiagnosticErrorCode.ioFailed,
      );
    }
    preparation.dispose();
    session.lock();
    return StoreRestoreOutcome(
      result: RestoreResult(
        databasePath: paths.databasePath,
        authMetaPath: paths.authMetaPath,
        userVersion: currentSchemaVersion,
        transactionCount: 0,
        cipherVersion: 'uji-cipher',
        autoBackupPath: null,
      ),
      safetyBackupPath: skipSafetyBackup
          ? null
          : '${paths.backupDirectoryPath}${Platform.pathSeparator}'
                'pre_restore_uji.enc',
      durationMs: 42,
    );
  }
}

StoreBackupOutcome _outcome(String name) {
  final manifest = BackupManifest(
    userVersion: currentSchemaVersion,
    appVersion: '1.0.0',
    snapshotSha256: 'a' * 64,
    snapshotBytes: 128,
    transactionCount: 0,
    cipherVersion: 'uji-cipher',
    createdAt: formatUtcIso8601(DateTime.utc(2026, 12, 20, 10)),
  );
  final file = BackupFileInfo(
    name: name,
    path: '${Directory.systemTemp.path}${Platform.pathSeparator}$name',
    sizeBytes: 4096,
    modifiedAt: DateTime.utc(2026, 12, 20, 10),
  );
  return StoreBackupOutcome(
    result: BackupResult(
      packagePath: file.path,
      manifest: manifest,
      packageBytes: file.sizeBytes,
    ),
    file: file,
    updatedLastBackup: true,
  );
}

void main() {
  final clock = Clock.fixed(DateTime.utc(2026, 12, 20, 10));
  late Directory directory;
  late AppDataPaths paths;
  late SetupResult setup;
  late RestorePreparation prepared;
  late _FakeStoreBackupService service;

  setUp(() async {
    directory = createTestDirectory('posarus_backup_screen');
    paths = testPaths(directory);
    setup = await fastSetup(paths);

    // Paket asli + pratinjau asli disiapkan di luar fake-async.
    final real = StoreBackupService(
      clock: clock,
      settings: const StoreSettingsService(),
    );
    final backup = await setup.session.withDekHex(
      (dekHex) => BackupService(clock: clock).createBackup(
        db: setup.session.database,
        dekHex: dekHex,
        authMetaPath: paths.authMetaPath,
        outputPath:
            '${paths.backupDirectoryPath}${Platform.pathSeparator}source.enc',
        appVersion: '1.0.0',
      ),
    );
    prepared = await real.prepareRestore(
      packagePath: backup.packagePath,
      adminPassword: 'password-uji-123',
    );
    service = _FakeStoreBackupService(
      files: <BackupFileInfo>[
        BackupFileInfo(
          name: 'source.enc',
          path: backup.packagePath,
          sizeBytes: 4096,
          modifiedAt: DateTime.utc(2026, 12, 20, 10),
        ),
      ],
      created: _outcome('posarus_20261220100000_abcd.enc'),
      prepared: prepared,
      settings: const StoreSettingsService(),
      failSafetyBackup: false,
    );
  });

  tearDown(() {
    if (!prepared.isDisposed) {
      prepared.dispose();
    }
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    deleteTestDirectory(directory);
  });

  Widget screen({
    VoidCallback? onRestoreComplete,
    FakeBackupFilePicker? filePicker,
    FakeBackupExportSaver? exportSaver,
  }) => MaterialApp(
    home: BackupScreen(
      session: setup.session,
      paths: paths,
      service: service,
      clock: clock,
      filePicker: filePicker,
      exportSaver: exportSaver,
      onRestoreComplete: onRestoreComplete ?? () {},
    ),
  );

  final restoreButtons = find.byKey(const Key('backup-restore-source.enc'));

  /// Membuka salah satu sub-halaman Backup.
  Future<void> openSection(WidgetTester tester, String name) async {
    await tester.tap(find.byKey(Key('backup-section-$name')));
    await tester.pumpAndSettle();
  }

  testWidgets('layar kosong memperingatkan dan membuat cadangan pertama', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    service.files.clear();
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();

    expect(find.text('Belum pernah membuat cadangan.'), findsOneWidget);
    expect(find.byKey(const Key('backup-last-status')), findsOneWidget);

    await tester.tap(find.byKey(const Key('backup-create')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('backup-feedback-dialog')), findsOneWidget);
    expect(find.text('Cadangan Berhasil'), findsOneWidget);
    expect(find.byKey(const Key('backup-cloud-check')), findsOneWidget);
    expect(find.textContaining('Folder:'), findsOneWidget);
    await tester.tap(find.byKey(const Key('backup-feedback-close')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Waktu:'), findsOneWidget);
    expect(find.text('Belum pernah membuat cadangan.'), findsNothing);
    expect(
      find.textContaining('posarus_20261220100000_abcd.enc'),
      findsOneWidget,
    );
  });

  testWidgets(
    'cadangan gagal tampil sebagai popup dan aplikasi tetap terbuka',
    (WidgetTester tester) async {
      useTallViewport(tester);
      service = _FakeStoreBackupService(
        files: service.files,
        created: service.created,
        prepared: prepared,
        createError: const StoreBackupException(
          'Cadangan gagal dibuat: ruang penyimpanan penuh.',
          DiagnosticErrorCode.ioFailed,
        ),
      );
      await tester.pumpWidget(screen());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('backup-create')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('backup-feedback-dialog')), findsOneWidget);
      expect(find.text('Cadangan Gagal'), findsOneWidget);
      expect(find.byKey(const Key('backup-cloud-cross')), findsOneWidget);
      expect(find.textContaining('ruang penyimpanan penuh'), findsOneWidget);

      await tester.tap(find.byKey(const Key('backup-feedback-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('backup-feedback-dialog')), findsNothing);
      expect(find.byKey(const Key('backup-create')), findsOneWidget);
    },
  );

  testWidgets('password salah ditolak tanpa membuka pratinjau data', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    service = _FakeStoreBackupService(
      files: service.files,
      created: service.created,
      prepared: prepared,
      prepareError: const StoreBackupException(
        'Kata sandi atau kunci pemulihan salah. Periksa lalu coba lagi.',
        DiagnosticErrorCode.authFailed,
      ),
      settings: const StoreSettingsService(),
    );
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();

    await openSection(tester, 'restore');
    await tester.tap(restoreButtons);
    await tester.pumpAndSettle();
    expect(find.text('Buka Kunci Cadangan'), findsOneWidget);

    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'password-salah',
    );
    await tester.tap(find.byKey(const Key('restore-secret-submit')));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Kata sandi atau kunci pemulihan salah'),
      findsOneWidget,
    );
    expect(find.text('Ganti Data Toko?'), findsNothing);
    expect(find.textContaining('password-salah'), findsNothing);
  });

  testWidgets('pratinjau manifest dan konfirmasi tegas wajib dicentang', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();

    await openSection(tester, 'restore');
    await tester.tap(restoreButtons);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'password-uji-123',
    );
    await tester.tap(find.byKey(const Key('restore-secret-submit')));
    await tester.pumpAndSettle();

    expect(find.text('Ganti Data Toko?'), findsOneWidget);
    expect(find.textContaining('Jumlah transaksi:'), findsOneWidget);
    expect(find.textContaining('Versi data:'), findsOneWidget);

    var submit = tester.widget<FilledButton>(
      find.byKey(const Key('restore-confirm-submit')),
    );
    expect(submit.onPressed, isNull);

    await tester.tap(find.byKey(const Key('restore-confirm-checkbox')));
    await tester.pump();
    submit = tester.widget<FilledButton>(
      find.byKey(const Key('restore-confirm-submit')),
    );
    expect(submit.onPressed, isNotNull);

    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    expect(find.text('Ganti Data Toko?'), findsNothing);
    expect(setup.session.isOpen, isTrue);
  });

  testWidgets('cadangan pengaman gagal wajib centang sadar sebelum lanjut', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    service = _FakeStoreBackupService(
      files: service.files,
      created: service.created,
      prepared: prepared,
      failSafetyBackup: true,
      settings: const StoreSettingsService(),
    );
    var restored = false;
    await tester.pumpWidget(screen(onRestoreComplete: () => restored = true));
    await tester.pumpAndSettle();

    await openSection(tester, 'restore');
    await tester.tap(restoreButtons);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'password-uji-123',
    );
    await tester.tap(find.byKey(const Key('restore-secret-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('restore-confirm-checkbox')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('restore-confirm-submit')));
    await tester.pumpAndSettle();

    expect(find.text('Cadangan Pengaman Gagal'), findsOneWidget);
    var proceed = tester.widget<FilledButton>(
      find.byKey(const Key('safety-proceed')),
    );
    expect(proceed.onPressed, isNull);

    await tester.tap(find.byKey(const Key('safety-acknowledge')));
    await tester.pump();
    proceed = tester.widget<FilledButton>(
      find.byKey(const Key('safety-proceed')),
    );
    expect(proceed.onPressed, isNotNull);

    await tester.tap(find.byKey(const Key('safety-proceed')));
    await tester.pumpAndSettle();

    expect(find.text('Data Berhasil Dipulihkan'), findsOneWidget);
    await tester.tap(find.text('Masuk Kembali'));
    await tester.pumpAndSettle();

    expect(restored, isTrue);
    expect(setup.session.isOpen, isFalse);
  });

  testWidgets('pilih berkas .enc masuk ke alur restore lalu temp dihapus', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    service = _FakeStoreBackupService(
      files: service.files,
      created: service.created,
      prepared: prepared,
      prepareError: const StoreBackupException(
        'Kata sandi atau kunci pemulihan salah. Periksa lalu coba lagi.',
        DiagnosticErrorCode.authFailed,
      ),
      settings: const StoreSettingsService(),
    );
    final staged = stageFakeBackupFile(directory);
    final picker = FakeBackupFilePicker(staged: staged);
    await tester.pumpWidget(screen(filePicker: picker));
    await tester.pumpAndSettle();

    await openSection(tester, 'restore');
    await tester.tap(find.byKey(const Key('backup-pick-file')));
    await tester.pumpAndSettle();

    expect(picker.pickCount, 1);
    expect(find.text('Buka Kunci Cadangan'), findsOneWidget);

    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'password-uji-123',
    );
    await tester.tap(find.byKey(const Key('restore-secret-submit')));
    await tester.pumpAndSettle();

    expect(service.lastPackagePath, staged.path);
    expect(
      find.textContaining('Kata sandi atau kunci pemulihan salah'),
      findsOneWidget,
    );
    expect(File(staged.path).existsSync(), isFalse);
    expect(staged.isDeleted, isTrue);
  });

  testWidgets('berkas pilihan tanpa akhiran .enc tetap masuk alur restore', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    service = _FakeStoreBackupService(
      files: service.files,
      created: service.created,
      prepared: prepared,
      prepareError: const StoreBackupException(
        'Berkas ini bukan paket cadangan posarus.',
        DiagnosticErrorCode.formatInvalid,
      ),
      settings: const StoreSettingsService(),
    );
    // Nama dari pemilih Android SAF tidak berakhiran `.enc`; layar cadangan
    // tidak boleh menolak sendiri.
    final staged = stageFakeBackupFile(
      directory,
      name: 'backup.enc.bin',
      bytes: <int>[0, 1, 2],
    );
    final picker = FakeBackupFilePicker(staged: staged);
    await tester.pumpWidget(screen(filePicker: picker));
    await tester.pumpAndSettle();

    await openSection(tester, 'restore');
    await tester.tap(find.byKey(const Key('backup-pick-file')));
    await tester.pumpAndSettle();

    expect(find.text('Buka Kunci Cadangan'), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'password-uji-123',
    );
    await tester.tap(find.byKey(const Key('restore-secret-submit')));
    await tester.pumpAndSettle();

    expect(service.lastPackagePath, staged.path);
    expect(
      find.text('Berkas ini bukan paket cadangan posarus.'),
      findsOneWidget,
    );
    expect(staged.isDeleted, isTrue);
    expect(File(staged.path).existsSync(), isFalse);
  });

  testWidgets('batal memilih berkas tidak mengubah state dan tanpa error', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    final picker = FakeBackupFilePicker();
    await tester.pumpWidget(screen(filePicker: picker));
    await tester.pumpAndSettle();

    await openSection(tester, 'restore');
    await tester.tap(find.byKey(const Key('backup-pick-file')));
    await tester.pumpAndSettle();

    expect(picker.pickCount, 1);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.textContaining('tidak dapat dibaca'), findsNothing);
    expect(find.textContaining('melebihi batas'), findsNothing);
    expect(find.textContaining('bukan berkas cadangan'), findsNothing);
    expect(setup.session.isOpen, isTrue);
  });

  testWidgets('tata letak desktop 1280x720 tidak overflow', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(screen(filePicker: FakeBackupFilePicker()));
    await tester.pumpAndSettle();

    await openSection(tester, 'restore');
    await tester.scrollUntilVisible(
      find.byKey(const Key('backup-pick-file')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('backup-pick-file')), findsOneWidget);
    expect(find.byKey(const Key('backup-manual-restore')), findsOneWidget);
    expect(find.byKey(const Key('backup-manual-path')), findsOneWidget);
  });

  group('ekspor .enc ke luar folder aplikasi', () {
    final exportButton = find.byKey(const Key('backup-export-source.enc'));

    testWidgets('tombol ekspor tampil pada daftar cadangan', (
      WidgetTester tester,
    ) async {
      useTallViewport(tester);
      final saver = FakeBackupExportSaver();
      await tester.pumpWidget(screen(exportSaver: saver));
      await tester.pumpAndSettle();
      await openSection(tester, 'restore');

      expect(exportButton, findsOneWidget);
      expect(find.text('Ekspor (.enc)'), findsWidgets);
    });

    testWidgets('sukses menampilkan nama berkas tujuan', (
      WidgetTester tester,
    ) async {
      useTallViewport(tester);
      final saver = FakeBackupExportSaver(
        result: const BackupExportResult(fileName: 'posarus_salinan.enc'),
      );
      await tester.pumpWidget(screen(exportSaver: saver));
      await tester.pumpAndSettle();

      await openSection(tester, 'restore');
      await tester.tap(exportButton);
      await tester.pumpAndSettle();

      expect(saver.saveCount, 1);
      expect(saver.lastSourcePath, service.files.first.path);
      expect(find.textContaining('posarus_salinan.enc'), findsOneWidget);
      expect(find.textContaining('/data/'), findsNothing);
    });

    testWidgets('batal ekspor tenang tanpa snackbar error', (
      WidgetTester tester,
    ) async {
      useTallViewport(tester);
      final saver = FakeBackupExportSaver();
      await tester.pumpWidget(screen(exportSaver: saver));
      await tester.pumpAndSettle();

      await openSection(tester, 'restore');
      await tester.tap(exportButton);
      await tester.pumpAndSettle();

      expect(saver.saveCount, 1);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.textContaining('gagal'), findsNothing);
      expect(find.textContaining('tidak dapat'), findsNothing);
      expect(setup.session.isOpen, isTrue);
    });

    testWidgets('gagal ekspor memakai pesan ramah tanpa detail mentah', (
      WidgetTester tester,
    ) async {
      useTallViewport(tester);
      final saver = FakeBackupExportSaver(
        error: const BackupExportException(kBackupExportNotBackupMessage),
      );
      await tester.pumpWidget(screen(exportSaver: saver));
      await tester.pumpAndSettle();

      await openSection(tester, 'restore');
      await tester.tap(exportButton);
      await tester.pumpAndSettle();

      expect(find.text(kBackupExportNotBackupMessage), findsOneWidget);
      expect(find.textContaining('Exception'), findsNothing);
      expect(find.textContaining('/data/'), findsNothing);
    });

    testWidgets('state sibuk mencegah klik ganda saat menyalin', (
      WidgetTester tester,
    ) async {
      useTallViewport(tester);
      final gate = Completer<BackupExportResult?>();
      final saver = FakeBackupExportSaver(gate: gate);
      await tester.pumpWidget(screen(exportSaver: saver));
      await tester.pumpAndSettle();

      await openSection(tester, 'restore');
      await tester.tap(exportButton);
      await tester.pump();

      expect(saver.saveCount, 1);
      final busyButton = tester.widget<OutlinedButton>(exportButton);
      expect(busyButton.onPressed, isNull);
      expect(find.text(kBackupExportBusyText), findsOneWidget);

      await tester.tap(exportButton);
      await tester.pump();
      expect(saver.saveCount, 1);

      gate.complete(const BackupExportResult(fileName: 'posarus_salinan.enc'));
      await tester.pumpAndSettle();

      expect(saver.saveCount, 1);
      final idleButton = tester.widget<OutlinedButton>(exportButton);
      expect(idleButton.onPressed, isNotNull);
      expect(find.textContaining('posarus_salinan.enc'), findsOneWidget);
    });
  });

  testWidgets('Admin tanpa Pulihkan/Retensi, tetap Buat/Ekspor/Jadwal', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    final admin = await StaffDirectoryService(session: setup.session)
        .createStaff(name: 'Rina', role: StaffRole.admin);
    setup.session.activateStaff(staffId: admin.id);

    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('backup-section-retention')), findsNothing);
    expect(find.text('Buat Cadangan Sekarang'), findsOneWidget);
    expect(find.text('Pulihkan & Ekspor Cadangan'), findsOneWidget);

    await openSection(tester, 'restore');
    expect(find.byKey(const Key('backup-pick-file')), findsNothing);
    expect(find.byKey(const Key('backup-manual-path')), findsNothing);
    expect(find.byKey(const Key('backup-restore-source.enc')), findsNothing);
    expect(find.byKey(const Key('backup-export-source.enc')), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await openSection(tester, 'automation');
    expect(find.byKey(const Key('auto-backup-save')), findsOneWidget);
    expect(find.byKey(const Key('auto-backup-mode')), findsOneWidget);
  });

  testWidgets('dialog retensi memakai label Pemilik', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();

    await openSection(tester, 'retention');
    final save = find.byKey(const Key('retention-save'));
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(find.text('Konfirmasi Pemilik'), findsOneWidget);
    expect(find.text('Saya Pemilik, Lanjutkan'), findsOneWidget);
    expect(find.textContaining('PIN admin belum diatur'), findsNothing);
    expect(find.textContaining('Sebagai admin'), findsNothing);
  });
}
