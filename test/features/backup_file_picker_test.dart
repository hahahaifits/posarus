import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/features/backup/backup_file_picker.dart';

import '_support.dart';

Matcher throwsPickerMessage(String message) => throwsA(
  isA<BackupFilePickerException>().having(
    (error) => error.message,
    'message',
    message,
  ),
);

void main() {
  late Directory directory;

  setUp(() {
    directory = createTestDirectory('posarus_picker');
  });

  tearDown(() {
    deleteTestDirectory(directory);
  });

  test('stream disalin ke berkas sementara dan ukuran byte dihitung', () async {
    final staged = await stageBackupStream(
      source: Stream<List<int>>.fromIterable(<List<int>>[
        <int>[1, 2, 3],
        <int>[4, 5, 6, 7],
      ]),
      directory: directory,
      fileName: 'cadangan.enc',
    );

    expect(staged.sizeBytes, 7);
    expect(staged.fileName, 'cadangan.enc');
    expect(File(staged.path).lengthSync(), 7);
    expect(File(staged.path).readAsBytesSync(), <int>[1, 2, 3, 4, 5, 6, 7]);

    await staged.delete();

    expect(staged.isDeleted, isTrue);
    expect(File(staged.path).existsSync(), isFalse);
    expect(directory.listSync(), isEmpty);
  });

  test(
    'stream melebihi 128 MiB langsung ditolak dan temp dibersihkan',
    () async {
      // 33 x 4 MiB = 132 MiB; chunk ke-33 ditolak sebelum ditulis sehingga
      // total tulisan berhenti di 128 MiB.
      final chunk = Uint8List(4 * 1024 * 1024);
      Stream<List<int>> huge() async* {
        for (var index = 0; index < 33; index++) {
          yield chunk;
        }
      }

      await expectLater(
        stageBackupStream(
          source: huge(),
          directory: directory,
          fileName: 'besar.enc',
        ),
        throwsPickerMessage(kBackupFileTooLargeMessage),
      );

      expect(directory.listSync(), isEmpty);
    },
  );

  test('batas ukuran default sama dengan validasi restore 128 MiB', () {
    expect(kMaxPickedBackupBytes, 128 * 1024 * 1024);
  });

  test('filter Windows memakai ekstensi enc, Android memakai */*', () {
    final windows = backupFileTypeGroup(TargetPlatform.windows);
    expect(windows.extensions, <String>['enc']);
    expect(windows.mimeTypes, isNull);

    final android = backupFileTypeGroup(TargetPlatform.android);
    expect(android.mimeTypes, <String>['*/*']);
    expect(android.extensions, isNull);
  });

  test(
    'berkas selain .enc ditolak tanpa menyisakan berkas sementara',
    () async {
      final picker = PlatformBackupFilePicker(
        platform: TargetPlatform.windows,
        openFile: (_) async => XFile.fromData(
          Uint8List.fromList(<int>[1, 2, 3]),
          path: r'C:\Cadangan\catatan.txt',
        ),
        temporaryDirectory: () async => directory,
      );

      await expectLater(
        picker.pickBackupFile(),
        throwsPickerMessage(kBackupFileWrongExtensionMessage),
      );

      expect(directory.listSync(), isEmpty);
    },
  );

  test('berkas .enc dari pemilih disalin ke folder sementara', () async {
    final picker = PlatformBackupFilePicker(
      platform: TargetPlatform.windows,
      openFile: (_) async => XFile.fromData(
        Uint8List.fromList(<int>[9, 8, 7]),
        path: r'C:\Cadangan\posarus_20261221.enc',
      ),
      temporaryDirectory: () async => directory,
    );

    final staged = await picker.pickBackupFile();

    expect(staged, isNotNull);
    expect(staged!.fileName, 'posarus_20261221.enc');
    expect(staged.sizeBytes, 3);
    expect(File(staged.path).readAsBytesSync(), <int>[9, 8, 7]);

    await staged.delete();

    // Folder staging khusus sudah dibersihkan; hanya folder induk kosong
    // buatan pemilih yang tersisa (bukan salinan `.enc`).
    final stagingRoot = Directory(
      '${directory.path}${Platform.pathSeparator}posarus_restore',
    );
    expect(stagingRoot.listSync(), isEmpty);
  });

  test(
    'membatalkan dialog mengembalikan null tanpa menyentuh folder',
    () async {
      final picker = PlatformBackupFilePicker(
        platform: TargetPlatform.android,
        openFile: (_) async => null,
        temporaryDirectory: () async => directory,
      );

      expect(await picker.pickBackupFile(), isNull);
      expect(directory.listSync(), isEmpty);
    },
  );

  group('Android SAF (content://)', () {
    // Plugin `file_selector_android` membangun `XFile.fromData` dengan path URI
    // `content://...`; `XFile.name` diambil dari segmen terakhir path itu
    // (parameter `name` diabaikan cross_file), jadi nama asli tidak tersedia.
    XFile safFile({
      required String path,
      List<int> bytes = const <int>[7, 7, 7],
    }) => XFile.fromData(
      Uint8List.fromList(bytes),
      name: 'posarus_backup.enc',
      path: path,
    );

    test('URI saf tanpa .enc tetap disalin ke berkas sementara .enc', () async {
      final picker = PlatformBackupFilePicker(
        platform: TargetPlatform.android,
        openFile: (_) async => safFile(
          path:
              'content://com.android.providers.downloads.documents/document/'
              'msf%3A1234',
        ),
        temporaryDirectory: () async => directory,
      );

      final staged = await picker.pickBackupFile();

      expect(staged, isNotNull);
      expect(staged!.path.toLowerCase(), endsWith('.enc'));
      expect(
        staged.path.split(Platform.pathSeparator).last,
        kStagedBackupFileName,
      );
      expect(staged.fileName, kStagedBackupFileName);
      expect(staged.sizeBytes, 3);
      expect(File(staged.path).readAsBytesSync(), <int>[7, 7, 7]);

      await staged.delete();

      expect(File(staged.path).existsSync(), isFalse);
      final stagingRoot = Directory(
        '${directory.path}${Platform.pathSeparator}posarus_restore',
      );
      expect(stagingRoot.listSync(), isEmpty);
    });

    test(
      'nama SAF tanpa .enc dan akhiran aneh tidak ditolak prematur',
      () async {
        final picker = PlatformBackupFilePicker(
          platform: TargetPlatform.android,
          openFile: (_) async => safFile(
            path:
                'content://com.android.externalstorage.documents/'
                'document/primary%3ADownload%2Fbackup.enc.bin',
          ),
          temporaryDirectory: () async => directory,
        );

        final staged = await picker.pickBackupFile();

        expect(staged, isNotNull);
        expect(staged!.path.toLowerCase(), endsWith('.enc'));
        expect(File(staged.path).existsSync(), isTrue);

        await staged.delete();
      },
    );

    test(
      'nama SAF ter-encode %2Eenc memakai nama yang sudah di-decode',
      () async {
        final picker = PlatformBackupFilePicker(
          platform: TargetPlatform.android,
          openFile: (_) async => safFile(
            path:
                'content://com.android.providers.downloads.documents/'
                'document/posarus_backup%2Eenc',
          ),
          temporaryDirectory: () async => directory,
        );

        final staged = await picker.pickBackupFile();

        expect(staged, isNotNull);
        expect(staged!.fileName, 'posarus_backup.enc');
        expect(staged.path.toLowerCase(), endsWith('.enc'));

        await staged.delete();
      },
    );

    test('nama SAF huruf besar .ENC diterima dan salinan .enc', () async {
      final picker = PlatformBackupFilePicker(
        platform: TargetPlatform.android,
        openFile: (_) async => safFile(
          path:
              'content://com.android.externalstorage.documents/'
              'document/primary%3ADownload%2FPOSARUS_BACKUP.ENC',
        ),
        temporaryDirectory: () async => directory,
      );

      final staged = await picker.pickBackupFile();

      expect(staged, isNotNull);
      expect(staged!.fileName, 'POSARUS_BACKUP.ENC');
      expect(staged.path.toLowerCase(), endsWith('.enc'));

      await staged.delete();
    });

    test('dua pilihan berturut-turut tidak saling menimpa', () async {
      final picker = PlatformBackupFilePicker(
        platform: TargetPlatform.android,
        openFile: (_) async =>
            safFile(path: 'content://com.android.providers.media/document/1'),
        temporaryDirectory: () async => directory,
      );

      final first = await picker.pickBackupFile();
      final second = await picker.pickBackupFile();

      expect(first, isNotNull);
      expect(second, isNotNull);
      expect(first!.path, isNot(second!.path));

      await first.delete();
      await second.delete();

      expect(File(first.path).existsSync(), isFalse);
      expect(File(second.path).existsSync(), isFalse);
      final stagingRoot = Directory(
        '${directory.path}${Platform.pathSeparator}posarus_restore',
      );
      expect(stagingRoot.listSync(), isEmpty);
    });

    test(
      'isi bukan cadangan tetap gagal ramah dan staging dibersihkan',
      () async {
        // Alur restore yang sebenarnya memvalidasi header `.enc`. Di sini
        // dipastikan pemilih tidak menolak lebih dulu dan folder staging bersih
        // setelah berkas sementara dihapus pemanggil (blok `finally`).
        final picker = PlatformBackupFilePicker(
          platform: TargetPlatform.android,
          openFile: (_) async => safFile(
            path: 'content://media/external/file/56',
            bytes: <int>[1],
          ),
          temporaryDirectory: () async => directory,
        );

        final staged = await picker.pickBackupFile();

        expect(staged, isNotNull);
        await staged!.delete();

        final stagingRoot = Directory(
          '${directory.path}${Platform.pathSeparator}posarus_restore',
        );
        expect(stagingRoot.listSync(), isEmpty);
      },
    );

    test('batas ukuran tetap berlaku untuk pilihan SAF', () async {
      final picker = PlatformBackupFilePicker(
        platform: TargetPlatform.android,
        maxBytes: 4,
        openFile: (_) async => safFile(
          path: 'content://media/external/file/56',
          bytes: <int>[1, 2, 3, 4, 5],
        ),
        temporaryDirectory: () async => directory,
      );

      await expectLater(
        picker.pickBackupFile(),
        throwsPickerMessage(kBackupFileTooLargeMessage),
      );

      final stagingRoot = Directory(
        '${directory.path}${Platform.pathSeparator}posarus_restore',
      );
      expect(stagingRoot.listSync(), isEmpty);
    });
  });

  test('path lokal Windows tetap wajib berakhiran .enc (peka huruf)', () async {
    final picker = PlatformBackupFilePicker(
      platform: TargetPlatform.windows,
      openFile: (_) async => XFile.fromData(
        Uint8List.fromList(<int>[4, 4]),
        path: r'C:\Cadangan\posarus_20261221.ENC',
      ),
      temporaryDirectory: () async => directory,
    );

    final staged = await picker.pickBackupFile();

    expect(staged, isNotNull);
    expect(staged!.fileName, 'posarus_20261221.ENC');

    await staged.delete();
    expect(File(staged.path).existsSync(), isFalse);
  });

  test('klasifikasi pilihan longgar hanya untuk SAF/URI, bukan path lokal', () {
    expect(
      isLoosePickedSelection(
        TargetPlatform.android,
        r'C:\Cadangan\posarus_20261221.enc',
      ),
      isTrue,
    );
    expect(
      isLoosePickedSelection(
        TargetPlatform.windows,
        'content://com.android.providers.downloads.documents/document/msf%3A1',
      ),
      isTrue,
    );
    expect(
      isLoosePickedSelection(
        TargetPlatform.windows,
        r'C:\Cadangan\catatan.txt',
      ),
      isFalse,
    );
    expect(isLoosePickedSelection(TargetPlatform.windows, ''), isFalse);
  });
}
