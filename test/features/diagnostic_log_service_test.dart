import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/services/diagnostic_log_service.dart';

import '_support.dart';

void main() {
  const deviceId = '0192f0a0-1111-7abc-8def-0123456789ab';
  late Directory directory;
  late DiagnosticLogService service;

  setUp(() {
    directory = createTestDirectory('posarus_diagnostics');
    service = DiagnosticLogService(
      directory: directory,
      clock: Clock.fixed(DateTime.utc(2026, 12, 20, 10)),
    );
  });

  tearDown(() {
    deleteTestDirectory(directory);
  });

  test('mencatat event allowlist dengan field terbatas', () async {
    await service.record(
      eventCode: 'backup_ok',
      schemaVersion: 2,
      durationMs: 120,
    );
    await service.record(
      eventCode: 'restore_fail',
      schemaVersion: 2,
      errorCode: DiagnosticErrorCode.authFailed,
    );

    final snapshot = await service.read();
    expect(snapshot.total, 2);
    expect(snapshot.entries.first.eventCode, 'backup_ok');
    expect(snapshot.entries.first.durationMs, 120);
    expect(snapshot.entries.first.os, Platform.operatingSystem);
    expect(snapshot.entries.last.errorCode, 'auth_failed');

    final json = snapshot.entries.first.toJson();
    expect(json.keys, [
      'timestamp',
      'event_code',
      'schema_version',
      'os',
      'duration_ms',
    ]);
  });

  test('menolak event di luar allowlist dan input durasi negatif', () async {
    await expectLater(
      service.record(eventCode: 'password_admin', schemaVersion: 2),
      throwsA(isA<ArgumentError>()),
    );
    await expectLater(
      service.record(eventCode: 'backup_ok', schemaVersion: 2, durationMs: -1),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('rotasi menjaga ukuran berkas aktif dan arsip', () async {
    service = DiagnosticLogService(
      directory: directory,
      maxBytes: 1024,
      clock: Clock.fixed(DateTime.utc(2026, 12, 20, 10)),
    );

    for (var index = 0; index < 40; index++) {
      await service.record(
        eventCode: 'settings_updated',
        schemaVersion: 2,
        durationMs: index,
      );
    }

    expect(await service.rotatedFile.exists(), isTrue);
    expect(await service.logFile.length(), lessThanOrEqualTo(1024));
    expect(await service.rotatedFile.length(), lessThanOrEqualTo(1024));
  });

  test('baris rusak/asing diabaikan dan ekspor tetap tersanitasi', () async {
    await service.record(eventCode: 'backup_ok', schemaVersion: 2);

    // Baris rusak, event asing, dan baris valid dengan field ekstra rahasia.
    await service.logFile.writeAsString(
      'bukan json\n'
      '{"timestamp":"2026-12-20T10:00:00.000Z",'
      '"event_code":"password_admin","schema_version":2,"os":"windows"}\n'
      '{"timestamp":"2026-12-20T10:00:00.000Z",'
      '"event_code":"backup_ok","schema_version":2,"os":"windows",'
      '"secret":"rahasia-pelanggan","store":"Warung Tes"}\n',
      mode: FileMode.append,
    );

    final snapshot = await service.read();
    expect(snapshot.total, 2);
    expect(
      snapshot.entries.every((entry) => entry.eventCode == 'backup_ok'),
      isTrue,
    );

    final result = await service.export(
      backupDirectory: Directory(
        '${directory.path}${Platform.pathSeparator}backups',
      ),
      exportDirectory: Directory(
        '${directory.path}${Platform.pathSeparator}unduhan',
      ),
      schemaVersion: 2,
      deviceId: deviceId,
    );

    final content = await File(result.path).readAsString();
    expect(content, contains('posarus.diagnostic.export'));
    expect(content, contains(deviceId));
    expect(content, contains('"event_code": "backup_ok"'));
    expect(content, isNot(contains('rahasia-pelanggan')));
    expect(content, isNot(contains('Warung Tes')));
    expect(result.entryCount, 2);
    expect(result.bytes, greaterThan(0));
  });

  test('ekspor menolak device_id yang tidak valid', () async {
    await expectLater(
      service.export(
        backupDirectory: directory,
        schemaVersion: 2,
        deviceId: 'bukan-uuid',
      ),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('folder ekspor bawaan mengikuti platform', () {
    final fallback = Directory(
      '${directory.path}${Platform.pathSeparator}fallback',
    );

    final android = DiagnosticLogService(
      directory: directory,
      platform: 'android',
    );
    expect(
      android.defaultExportDirectory(fallback: fallback).path,
      '/storage/emulated/0/Download/posarus',
    );

    final windows = DiagnosticLogService(
      directory: directory,
      platform: 'windows',
    );
    final profile = Platform.environment['USERPROFILE']?.trim();
    final windowsPath = windows.defaultExportDirectory(fallback: fallback).path;
    if (profile == null || profile.isEmpty) {
      expect(windowsPath, fallback.path);
    } else {
      expect(windowsPath, contains('Documents'));
      expect(
        windowsPath,
        endsWith('posarus${Platform.pathSeparator}diagnostics'),
      );
    }

    final other = DiagnosticLogService(directory: directory, platform: 'linux');
    expect(
      other.defaultExportDirectory(fallback: fallback).path,
      fallback.path,
    );
  });

  test('ekspor jatuh ke folder aplikasi bila folder pilihan gagal', () async {
    final blocked = File('${directory.path}${Platform.pathSeparator}blocked');
    await blocked.writeAsString('bukan folder');

    final result = await service.export(
      backupDirectory: Directory(
        '${directory.path}${Platform.pathSeparator}backups',
      ),
      exportDirectory: Directory(blocked.path),
      schemaVersion: 2,
      deviceId: deviceId,
    );

    final fallbackDirectory = Directory(
      '${directory.path}${Platform.pathSeparator}backups'
      '${Platform.pathSeparator}diagnostics',
    );
    expect(result.path, startsWith(fallbackDirectory.path));
    expect(await File(result.path).exists(), isTrue);
    final content = await File(result.path).readAsString();
    expect(content, contains('posarus.diagnostic.export'));
    expect(content, isNot(contains('Warung Tes')));
  });

  test('urutan read mengikuti berkas rotasi lalu aktif', () async {
    service = DiagnosticLogService(
      directory: directory,
      maxBytes: 1024,
      clock: Clock.fixed(DateTime.utc(2026, 12, 20, 10)),
    );
    for (var index = 0; index < 20; index++) {
      await service.record(
        eventCode: 'backup_ok',
        schemaVersion: 2,
        durationMs: index,
      );
    }

    final snapshot = await service.read();
    expect(snapshot.total, greaterThan(0));
    expect(snapshot.entries.map((entry) => entry.eventCode).toSet(), {
      'backup_ok',
    });
    expect(
      jsonEncode(snapshot.entries.last.toJson()),
      isNot(contains('secret')),
    );
  });
}
