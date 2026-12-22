import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/aead.dart';
import 'package:kasir_app/core/crypto/auth_meta.dart';
import 'package:kasir_app/domain/backup/backup_manifest.dart';
import 'package:kasir_app/domain/backup/backup_package.dart';
import 'package:kasir_app/domain/services/store_backup_service.dart';
import 'package:kasir_app/features/backup/backup_export_saver.dart';

import '_support.dart';

String joinPath(Directory directory, String name) =>
    '${directory.path}${Platform.pathSeparator}$name';

/// Membuat paket `.enc` asli (header + body terenkripsi) dengan KDF kecil.
Future<File> writeBackupPackage(
  Directory directory, {
  String name = 'posarus_20261220100000_abcd.enc',
  int snapshotBytes = 64,
}) async {
  final dek = const Aead().generateKey();
  final authMeta = await const AuthMetaService().create(
    adminPassword: 'password-uji-123',
    recoveryKey: 'recovery-uji-123',
    dek: dek,
    iterations: 10,
  );
  final manifest = BackupManifest(
    userVersion: 2,
    appVersion: '0.10.0-alpha',
    snapshotSha256: 'a' * 64,
    snapshotBytes: snapshotBytes,
    transactionCount: 0,
    cipherVersion: 'uji-cipher',
    createdAt: DateTime.utc(2026, 12, 20, 10).toIso8601String(),
  );
  final bytes = await const BackupPackageCodec().encode(
    dek: dek,
    authMeta: authMeta,
    manifest: manifest,
    snapshotBytes: List<int>.filled(snapshotBytes, 7),
  );
  final file = File(joinPath(directory, name));
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

Matcher throwsExportMessage(String message) => throwsA(
  isA<BackupExportException>().having(
    (error) => error.message,
    'message',
    message,
  ),
);

void main() {
  late Directory root;

  setUp(() {
    root = createTestDirectory('posarus_export');
  });

  tearDown(() {
    deleteTestDirectory(root);
  });

  group('validasi sebelum membuka dialog simpan', () {
    test('sumber hilang ditolak ramah tanpa memanggil dialog', () async {
      var desktopCalls = 0;
      var androidCalls = 0;
      final saver = PlatformBackupExportSaver(
        platform: TargetPlatform.windows,
        chooseSaveLocation: (_) async {
          desktopCalls++;
          return null;
        },
        androidSaveFile: (_) async {
          androidCalls++;
          return null;
        },
      );

      await expectLater(
        saver.saveEncryptedBackup(sourcePath: joinPath(root, 'hilang.enc')),
        throwsExportMessage(kBackupExportMissingMessage),
      );

      expect(desktopCalls, 0);
      expect(androidCalls, 0);
    });

    test('ukuran melebihi batas ditolak sebelum dialog', () async {
      final source = await writeBackupPackage(root, snapshotBytes: 4096);
      var desktopCalls = 0;
      final saver = PlatformBackupExportSaver(
        platform: TargetPlatform.windows,
        maxBytes: 1024,
        chooseSaveLocation: (_) async {
          desktopCalls++;
          return null;
        },
      );

      await expectLater(
        saver.saveEncryptedBackup(sourcePath: source.path),
        throwsExportMessage(kBackupExportTooLargeMessage),
      );

      expect(desktopCalls, 0);
    });

    test('header `.enc` rusak ditolak sebelum dialog', () async {
      final source = File(joinPath(root, 'rusak.enc'));
      await source.writeAsBytes(
        List<int>.generate(256, (index) => index),
        flush: true,
      );
      var androidCalls = 0;
      final saver = PlatformBackupExportSaver(
        platform: TargetPlatform.android,
        androidSaveFile: (_) async {
          androidCalls++;
          return null;
        },
      );

      await expectLater(
        saver.saveEncryptedBackup(sourcePath: source.path),
        throwsExportMessage(kBackupExportNotBackupMessage),
      );

      expect(androidCalls, 0);
    });

    test('batas default sama dengan batas paket cadangan 128 MiB', () {
      expect(kMaxBackupFileBytes, 128 * 1024 * 1024);
      expect(PlatformBackupExportSaver().maxBytes, kMaxBackupFileBytes);
    });
  });

  group('adapter Android SAF', () {
    test('memakai sourceFilePath (bukan data) dan batal tanpa error', () async {
      final source = await writeBackupPackage(root);
      SaveFileDialogParams? captured;
      final saver = PlatformBackupExportSaver(
        platform: TargetPlatform.android,
        androidSaveFile: (params) async {
          captured = params;
          return null;
        },
      );

      final result = await saver.saveEncryptedBackup(sourcePath: source.path);

      expect(result, isNull);
      expect(captured, isNotNull);
      expect(captured!.sourceFilePath, source.path);
      expect(captured!.data, isNull);
      expect(captured!.fileName, 'posarus_20261220100000_abcd.enc');
    });

    test('URI hasil dialog dipakai sebagai nama berkas bersih', () async {
      final source = await writeBackupPackage(root);
      final saver = PlatformBackupExportSaver(
        platform: TargetPlatform.android,
        androidSaveFile: (_) async => '/document/primary:Download/posarus.enc',
      );

      final result = await saver.saveEncryptedBackup(sourcePath: source.path);

      expect(result, isNotNull);
      expect(result!.fileName, 'posarus.enc');
    });

    test('URI tanpa nama .enc jatuh ke nama saran', () async {
      final source = await writeBackupPackage(root);
      final saver = PlatformBackupExportSaver(
        platform: TargetPlatform.android,
        androidSaveFile: (_) async => '/document/msf%3A1234',
      );

      final result = await saver.saveEncryptedBackup(sourcePath: source.path);

      expect(result!.fileName, 'posarus_20261220100000_abcd.enc');
    });

    const dialogMessages = <String, String>{
      'security_exception': kBackupExportSecurityMessage,
      'save_file_failed': kBackupExportSaveFailedMessage,
      'activity_not_found': kBackupExportActivityMessage,
      'already_active': kBackupExportBusyDialogMessage,
      'file_not_found': kBackupExportMissingMessage,
    };

    for (final entry in dialogMessages.entries) {
      test('kode ${entry.key} dipetakan ke pesan ramah', () async {
        final source = await writeBackupPackage(root);
        final saver = PlatformBackupExportSaver(
          platform: TargetPlatform.android,
          androidSaveFile: (_) async => throw PlatformException(
            code: entry.key,
            message:
                'java.lang.RuntimeException: /data/user/0/com.posarus.app/'
                'files/backups/rahasia.enc',
          ),
        );

        await expectLater(
          saver.saveEncryptedBackup(sourcePath: source.path),
          throwsExportMessage(entry.value),
        );

        expect(entry.value.contains('/data/'), isFalse);
        expect(entry.value.contains('RuntimeException'), isFalse);
      });
    }

    test('kesalahan tak dikenal tidak membocorkan teks exception', () async {
      final source = await writeBackupPackage(root);
      final saver = PlatformBackupExportSaver(
        platform: TargetPlatform.android,
        androidSaveFile: (_) async => throw PlatformException(
          code: 'kode_aneh',
          message: 'boom /data/user/0/com.posarus.app/files/backups/x.enc',
        ),
      );

      try {
        await saver.saveEncryptedBackup(sourcePath: source.path);
        fail('ekspor seharusnya gagal');
      } on BackupExportException catch (error) {
        expect(error.message, kBackupExportSaveFailedMessage);
        expect(error.message.contains('/data/'), isFalse);
        expect(error.message.contains('kode_aneh'), isFalse);
        expect(error.message.contains('boom'), isFalse);
      }
    });

    test('exception non-platform juga dipetakan ramah', () async {
      final source = await writeBackupPackage(root);
      final saver = PlatformBackupExportSaver(
        platform: TargetPlatform.android,
        androidSaveFile: (_) async =>
            throw StateError('gagal di /data/user/0/com.posarus.app'),
      );

      await expectLater(
        saver.saveEncryptedBackup(sourcePath: source.path),
        throwsExportMessage(kBackupExportSaveFailedMessage),
      );
    });
  });

  group('adapter Windows (file_selector)', () {
    test('salinan streaming byte-identik dan sumber tetap utuh', () async {
      final source = await writeBackupPackage(root, snapshotBytes: 64 * 1024);
      final before = await source.readAsBytes();
      final targetDirectory = Directory(joinPath(root, 'tujuan'));
      await targetDirectory.create();
      final target = joinPath(targetDirectory, 'salinan.enc');
      String? suggested;
      final saver = PlatformBackupExportSaver(
        platform: TargetPlatform.windows,
        chooseSaveLocation: (name) async {
          suggested = name;
          return target;
        },
      );

      final result = await saver.saveEncryptedBackup(sourcePath: source.path);

      expect(suggested, 'posarus_20261220100000_abcd.enc');
      expect(result, isNotNull);
      expect(result!.fileName, 'salinan.enc');
      expect(await source.readAsBytes(), before);
      final exported = await File(target).readAsBytes();
      expect(exported.length, before.length);
      expect(exported, before);
    });

    test('membatalkan dialog menyimpan null tanpa membuat berkas', () async {
      final source = await writeBackupPackage(root);
      final targetDirectory = Directory(joinPath(root, 'tujuan'));
      await targetDirectory.create();
      final saver = PlatformBackupExportSaver(
        platform: TargetPlatform.windows,
        chooseSaveLocation: (_) async => null,
      );

      final result = await saver.saveEncryptedBackup(sourcePath: source.path);

      expect(result, isNull);
      expect(targetDirectory.listSync(), isEmpty);
      expect(source.existsSync(), isTrue);
    });

    test(
      'path tujuan sama dengan sumber ditolak tanpa merusak sumber',
      () async {
        final source = await writeBackupPackage(root);
        final before = await source.readAsBytes();
        final saver = PlatformBackupExportSaver(
          platform: TargetPlatform.windows,
          chooseSaveLocation: (_) async => source.path,
        );

        await expectLater(
          saver.saveEncryptedBackup(sourcePath: source.path),
          throwsExportMessage(kBackupExportSamePathMessage),
        );

        expect(source.existsSync(), isTrue);
        expect(await source.readAsBytes(), before);
      },
    );

    test('path tujuan beda huruf di Windows tetap dianggap sama', () async {
      final source = await writeBackupPackage(root);
      final before = await source.readAsBytes();
      final saver = PlatformBackupExportSaver(
        platform: TargetPlatform.windows,
        chooseSaveLocation: (_) async => source.path.toUpperCase(),
      );

      if (Platform.isWindows) {
        await expectLater(
          saver.saveEncryptedBackup(sourcePath: source.path),
          throwsExportMessage(kBackupExportSamePathMessage),
        );
      } else {
        // Sistem berkas peka huruf: nama berbeda berarti berkas berbeda.
        final result = await saver.saveEncryptedBackup(sourcePath: source.path);
        expect(result, isNotNull);
        expect(File(source.path.toUpperCase()).existsSync(), isTrue);
        await File(source.path.toUpperCase()).delete();
      }

      expect(source.existsSync(), isTrue);
      expect(await source.readAsBytes(), before);
    });

    test('gagal tulis tidak mengklaim sukses dan sumber utuh', () async {
      final source = await writeBackupPackage(root);
      final before = await source.readAsBytes();
      final target = joinPath(
        Directory(joinPath(root, 'folder_hilang')),
        'salinan.enc',
      );
      final saver = PlatformBackupExportSaver(
        platform: TargetPlatform.windows,
        chooseSaveLocation: (_) async => target,
      );

      await expectLater(
        saver.saveEncryptedBackup(sourcePath: source.path),
        throwsExportMessage(kBackupExportSaveFailedMessage),
      );

      expect(File(target).existsSync(), isFalse);
      expect(source.existsSync(), isTrue);
      expect(await source.readAsBytes(), before);
    });

    test(
      'hanya berkas .enc sumber yang diekspor, bukan metadata sensitif',
      () async {
        final source = await writeBackupPackage(root, name: 'cadangan.enc');
        await File(
          joinPath(root, 'fast_unlock_offer_state.json'),
        ).writeAsString('{"offer":"pending","device":"rahasia"}', flush: true);
        await File(joinPath(root, 'device_vault_record.bin'))
            .writeAsBytes(Uint8List.fromList(<int>[1, 2, 3, 4]), flush: true);
        final targetDirectory = Directory(joinPath(root, 'tujuan'));
        await targetDirectory.create();
        final target = joinPath(targetDirectory, 'cadangan.enc');
        final saver = PlatformBackupExportSaver(
          platform: TargetPlatform.windows,
          chooseSaveLocation: (_) async => target,
        );

        final result = await saver.saveEncryptedBackup(sourcePath: source.path);

        expect(result!.fileName, 'cadangan.enc');
        expect(
          targetDirectory.listSync().map((entity) => entity.path).toList(),
          <String>[target],
        );
        expect(await File(target).readAsBytes(), await source.readAsBytes());
      },
    );
  });

  group('nama berkas', () {
    test('nama saran memakai basename .enc sumber', () {
      expect(
        backupExportSuggestedName(
          r'C:\data\posarus\backups\posarus_202612.enc',
        ),
        'posarus_202612.enc',
      );
      expect(
        backupExportSuggestedName(
          '/data/user/0/com.posarus.app/files/backups/auto_1.enc',
        ),
        'auto_1.enc',
      );
      expect(
        backupExportSuggestedName(r'C:\data\catatan.txt'),
        kBackupExportFallbackName,
      );
      expect(backupExportSuggestedName(''), kBackupExportFallbackName);
    });

    test('nama hasil dibersihkan dari URI/path mentah', () {
      expect(
        backupExportResultName(
          '/document/primary:Download/posarus.enc',
          kBackupExportFallbackName,
        ),
        'posarus.enc',
      );
      expect(
        backupExportResultName(
          'primary%3ADownload%2Fposarus.enc',
          kBackupExportFallbackName,
        ),
        'posarus.enc',
      );
      expect(
        backupExportResultName(
          r'D:\Cadangan\posarus.enc',
          kBackupExportFallbackName,
        ),
        'posarus.enc',
      );
      expect(
        backupExportResultName(
          '/document/msf%3A1234',
          kBackupExportFallbackName,
        ),
        kBackupExportFallbackName,
      );
      expect(
        backupExportResultName('', kBackupExportFallbackName),
        kBackupExportFallbackName,
      );
    });
  });
}
