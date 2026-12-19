import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/backup/backup_errors.dart';
import 'package:kasir_app/domain/backup/backup_io.dart';

import '_support.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('posarus_backup_io_');
  });

  tearDown(() async {
    try {
      if (await root.exists()) {
        await root.delete(recursive: true);
      }
    } on FileSystemException {
      // Best-effort.
    }
  });

  test(
    'replaceFile mempertahankan file rollback saat rename-balik gagal',
    () async {
      final target = File(joinPath(root.path, 'active.db'));
      final source = File(joinPath(root.path, 'staged.db'));
      await target.writeAsString('data-lama', flush: true);
      await source.writeAsString('data-baru', flush: true);

      String? rollbackPath;
      Future<File> failingRenamer(File from, String newPath) async {
        if (rollbackPath == null) {
          // Rename pertama (target -> rollback) sengaja dibiarkan sukses.
          rollbackPath = newPath;
          return from.rename(newPath);
        }
        throw FileSystemException('Simulasi kegagalan rename', from.path);
      }

      await expectLater(
        replaceFile(source, target, renamer: failingRenamer),
        throwsA(isA<BackupException>()),
      );

      final rollback = File(rollbackPath!);
      expect(rollback.existsSync(), isTrue);
      expect(await rollback.readAsString(), 'data-lama');
      expect(await target.exists(), isFalse);
      expect(await source.exists(), isTrue);
      expect(
        (await source.readAsString()),
        'data-baru',
        reason: 'Sumber yang gagal dipindah tidak boleh ikut terhapus.',
      );

      // Direktori hanya memuat sumber + berkas rollback yang dipertahankan.
      final names = [
        for (final entity in root.listSync()) entity.uri.pathSegments.last,
      ];
      expect(names, hasLength(2));
      expect(names.where((name) => name.contains('.old-')), hasLength(1));
    },
  );

  test(
    'sidecar yang sudah dipindah dikembalikan saat pemindahan gagal di tengah',
    () async {
      final dbPath = joinPath(root.path, 'active.db');
      final rollbackBase = '$dbPath.restore-old-tetap';
      await File(dbPath).writeAsString('db-lama', flush: true);
      await File('$dbPath-wal').writeAsString('wal-lama', flush: true);
      await File('$dbPath-shm').writeAsString('shm-lama', flush: true);
      // File tujuan sidecar `-shm` sudah ada -> pemindahan gagal di tengah,
      // setelah `-wal` terlanjur dipindah.
      await File('$rollbackBase-shm').writeAsString('penghalang', flush: true);

      final movedSidecars = <String>[];
      expect(
        () => moveDbSidecars(dbPath, rollbackBase, movedSidecars),
        throwsA(isA<BackupException>()),
      );
      expect(movedSidecars, equals(['-wal']));
      expect(File('$dbPath-wal').existsSync(), isFalse);
      expect(File('$rollbackBase-wal').existsSync(), isTrue);

      final restored = restoreDbSidecars(movedSidecars, rollbackBase, dbPath);
      expect(restored, isTrue);

      // Sidecar yang sempat dipindah kembali ke lokasi asal.
      expect(File('$dbPath-wal').existsSync(), isTrue);
      expect(await File('$dbPath-wal').readAsString(), 'wal-lama');
      // Tidak ada sidecar yatim tertinggal di basis rollback.
      expect(File('$rollbackBase-wal').existsSync(), isFalse);
      expect(File('$dbPath-shm').existsSync(), isTrue);
      expect(await File(dbPath).readAsString(), 'db-lama');
    },
  );
}
