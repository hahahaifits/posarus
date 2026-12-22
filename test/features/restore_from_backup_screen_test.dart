import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/diagnostic_log_service.dart';
import 'package:kasir_app/domain/services/store_backup_service.dart';
import 'package:kasir_app/features/backup/backup_file_picker.dart';
import 'package:kasir_app/features/backup/restore_from_backup_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

/// Layanan palsu: tidak pernah menyentuh berkas atau DB asli.
class _FakeStoreBackupService extends StoreBackupService {
  _FakeStoreBackupService({this.prepareError});

  final StoreBackupException? prepareError;

  /// Path terakhir yang diterima alur restore.
  String? lastPackagePath;

  @override
  Future<List<BackupFileInfo>> listBackupFiles(AppDataPaths paths) async =>
      const <BackupFileInfo>[];

  @override
  Future<RestorePreparation> prepareRestore({
    required String packagePath,
    String? adminPassword,
    String? recoveryKey,
    AppDataPaths? paths,
    AppSession? session,
  }) async {
    lastPackagePath = packagePath;
    throw prepareError ??
        const StoreBackupException(
          'Cadangan tidak dapat diperiksa. Pilih berkas lain.',
          DiagnosticErrorCode.formatInvalid,
        );
  }
}

void main() {
  late Directory directory;
  late AppDataPaths paths;

  setUp(() {
    directory = createTestDirectory('posarus_pre_restore_screen');
    paths = testPaths(directory);
  });

  tearDown(() {
    deleteTestDirectory(directory);
  });

  Widget screen({
    required _FakeStoreBackupService service,
    required FakeBackupFilePicker picker,
  }) => MaterialApp(
    home: RestoreFromBackupScreen(
      paths: paths,
      service: service,
      filePicker: picker,
      onRestored: () {},
    ),
  );

  testWidgets('pilih berkas .enc mengisi path dan masuk ke alur restore', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    final staged = stageFakeBackupFile(directory);
    final picker = FakeBackupFilePicker(staged: staged);
    final service = _FakeStoreBackupService(
      prepareError: const StoreBackupException(
        'Kata sandi atau kunci pemulihan salah. Periksa lalu coba lagi.',
        DiagnosticErrorCode.authFailed,
      ),
    );
    await tester.pumpWidget(screen(service: service, picker: picker));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('pre-restore-pick-file')));
    await tester.pumpAndSettle();

    expect(picker.pickCount, 1);
    final pathField = tester.widget<TextField>(
      find.byKey(const Key('pre-restore-path')),
    );
    expect(pathField.controller!.text, staged.path);

    await tester.enterText(
      find.byKey(const Key('pre-restore-secret')),
      'password-uji-123',
    );
    await tester.tap(find.byKey(const Key('pre-restore-submit')));
    await tester.pumpAndSettle();

    expect(service.lastPackagePath, staged.path);
    expect(
      find.textContaining('Kata sandi atau kunci pemulihan salah'),
      findsOneWidget,
    );
    expect(staged.isDeleted, isTrue);
    expect(File(staged.path).existsSync(), isFalse);
  });

  testWidgets(
    'berkas pilihan tanpa akhiran .enc tetap masuk validasi header restore',
    (WidgetTester tester) async {
      useTallViewport(tester);
      // Nama berkas dari pemilih (mis. Android SAF) tidak berakhiran `.enc`;
      // layar tidak boleh menolaknya sendiri, cukup meneruskan ke
      // `prepareRestore` yang memeriksa header/isi paket.
      final staged = stageFakeBackupFile(
        directory,
        name: 'backup.enc.bin',
        bytes: <int>[0, 0, 0, 0],
      );
      final picker = FakeBackupFilePicker(staged: staged);
      final service = _FakeStoreBackupService(
        prepareError: const StoreBackupException(
          'Berkas ini bukan paket cadangan posarus.',
          DiagnosticErrorCode.formatInvalid,
        ),
      );
      await tester.pumpWidget(screen(service: service, picker: picker));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('pre-restore-pick-file')));
      await tester.pumpAndSettle();

      final pathField = tester.widget<TextField>(
        find.byKey(const Key('pre-restore-path')),
      );
      expect(pathField.controller!.text, staged.path);
      expect(find.byKey(const Key('pre-restore-error')), findsNothing);

      await tester.enterText(
        find.byKey(const Key('pre-restore-secret')),
        'password-uji-123',
      );
      await tester.tap(find.byKey(const Key('pre-restore-submit')));
      await tester.pumpAndSettle();

      expect(service.lastPackagePath, staged.path);
      expect(
        find.text('Berkas ini bukan paket cadangan posarus.'),
        findsOneWidget,
      );
      expect(staged.isDeleted, isTrue);
      expect(File(staged.path).existsSync(), isFalse);
    },
  );

  testWidgets('batal memilih berkas tidak mengubah path dan tanpa error', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    final picker = FakeBackupFilePicker();
    final service = _FakeStoreBackupService();
    await tester.pumpWidget(screen(service: service, picker: picker));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('pre-restore-pick-file')));
    await tester.pumpAndSettle();

    expect(picker.pickCount, 1);
    expect(find.byKey(const Key('pre-restore-error')), findsNothing);
    final pathField = tester.widget<TextField>(
      find.byKey(const Key('pre-restore-path')),
    );
    expect(pathField.controller!.text, isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('berkas melebihi batas ditolak dengan pesan ramah', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    final picker = FakeBackupFilePicker(
      error: const BackupFilePickerException(kBackupFileTooLargeMessage),
    );
    final service = _FakeStoreBackupService();
    await tester.pumpWidget(screen(service: service, picker: picker));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('pre-restore-pick-file')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pre-restore-error')), findsOneWidget);
    expect(find.text(kBackupFileTooLargeMessage), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });
}
