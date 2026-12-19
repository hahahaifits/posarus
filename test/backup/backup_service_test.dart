import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/db/database.dart';
import 'package:kasir_app/core/db/db_audit.dart';
import 'package:kasir_app/core/db/migrations/migrator.dart';
import 'package:kasir_app/domain/backup/backup_errors.dart';
import 'package:kasir_app/domain/backup/backup_service.dart';
import 'package:kasir_app/domain/backup/restore_service.dart';
import 'package:sqlite3/sqlite3.dart';

import '_support.dart';

void main() {
  test('backup dibatalkan bila audit cache stok tidak konsisten', () async {
    final fixture = await BackupFixture.create(label: 'audit');
    addTearDown(fixture.dispose);
    corruptStockCache(fixture.db);

    final tempRoot = await Directory(joinPath(fixture.root.path, 'temp'))
        .create();
    final output = joinPath(fixture.root.path, 'audit.enc');

    await expectLater(
      BackupService(clock: fixtureClock()).createBackup(
        db: fixture.db,
        dekHex: fixture.dekHex,
        authMetaPath: fixture.authMetaPath,
        outputPath: output,
        appVersion: '1.0.0',
        tempRoot: tempRoot,
      ),
      throwsA(isA<BackupAuditException>()),
    );

    expect(File(output).existsSync(), isFalse);
    expect(tempRoot.listSync(), isEmpty);
  });

  test('backup saat WAL aktif menyertakan transaksi terbaru', () async {
    final fixture = await BackupFixture.create(label: 'wal');
    addTearDown(fixture.dispose);
    addExtraSale(
      fixture.db,
      transactionId: '01900000-0000-7000-8000-000000000003',
      invoiceNumber: 'AB12-261219-0002',
      qty: 1,
      unitPrice: 7000,
    );

    final rawPath = joinPath(fixture.root.path, 'raw-copy.db');
    var rawCopied = true;
    try {
      File(fixture.dbPath).copySync(rawPath);
    } on FileSystemException {
      rawCopied = false;
    }

    final packagePath = await fixture.createBackup(name: 'wal.enc');
    final restoredPath = joinPath(fixture.root.path, 'restored.db');
    final restoredAuthMeta = joinPath(fixture.root.path, 'restored-auth.json');
    await RestoreService(clock: fixtureClock()).restore(
      packagePath: packagePath,
      databasePath: restoredPath,
      authMetaPath: restoredAuthMeta,
      packageDekHex: fixture.dekHex,
    );

    final restored = openDb(restoredPath, dekHex: fixture.dekHex);
    try {
      expect(countRowsForTest(restored, 'transactions'), 2);
      expect(
        restored.select("SELECT 1 FROM transactions WHERE invoice_number = ?", [
          'AB12-261219-0002',
        ]),
        isNotEmpty,
      );
      expect(isStockCacheConsistent(restored), isTrue);
    } finally {
      restored.close();
    }

    if (rawCopied) {
      var rawCount = -1;
      try {
        final raw = openDb(rawPath, dekHex: fixture.dekHex);
        try {
          rawCount = countRowsForTest(raw, 'transactions');
        } finally {
          raw.close();
        }
      } on Object {
        // Salinan mentah bisa gagal dibuka; justru itu yang dibuktikan.
        rawCount = -1;
      }
      if (rawCount >= 0) {
        expect(rawCount, lessThan(2));
      }
    }
  });

  test('paket .enc tidak memuat plaintext header/isi transaksi', () async {
    final fixture = await BackupFixture.create(label: 'opaque');
    addTearDown(fixture.dispose);

    const marker = 'MARKER-RAHASIA-12345';
    fixture.db.execute(
      'INSERT INTO audit_log (id, event_type, entity_type, entity_id, '
      'actor_id, approved_by, details, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [
        'al-marker',
        'test',
        'marker',
        'marker-1',
        's1',
        null,
        marker,
        fixtureTime,
      ],
    );

    final packagePath = await fixture.createBackup(name: 'opaque.enc');
    final bytes = await File(packagePath).readAsBytes();
    final result = await BackupService(clock: fixtureClock()).createBackup(
      db: fixture.db,
      dekHex: fixture.dekHex,
      authMetaPath: fixture.authMetaPath,
      outputPath: joinPath(fixture.root.path, 'opaque-2.enc'),
      appVersion: '9.9.9',
    );

    expect(result.manifest.userVersion, currentSchemaVersion);
    expect(result.manifest.transactionCount, 1);
    expect(result.manifest.appVersion, '9.9.9');
    expect(result.manifest.createdAt, fixtureTime);
    expect(result.manifest.cipherVersion, isNotEmpty);
    expect(
      RegExp(r'^[0-9a-f]{64}$').hasMatch(result.manifest.snapshotSha256),
      isTrue,
    );

    expect(containsBytes(bytes, textBytes('SQLite format 3')), isFalse);
    expect(containsBytes(bytes, textBytes(marker)), isFalse);
    expect(containsBytes(bytes, textBytes('AB12-261219-0001')), isFalse);
    expect(containsBytes(bytes, textBytes('Kopi')), isFalse);
    expect(bytes.sublist(0, 8), equals(ascii.encode('PSRBAK01')));
  });

  test('file temp/snapshot dibersihkan setelah backup sukses', () async {
    final fixture = await BackupFixture.create(label: 'clean-ok');
    addTearDown(fixture.dispose);
    final tempRoot = await Directory(joinPath(fixture.root.path, 'temp'))
        .create();

    final packagePath = await fixture.createBackup(
      name: 'clean.enc',
      tempRoot: tempRoot,
    );

    expect(File(packagePath).existsSync(), isTrue);
    expect(tempRoot.listSync(), isEmpty);
    expect(hasBackupTempFiles(fixture.root), isFalse);
  });

  test('file temp/snapshot dibersihkan setelah backup gagal', () async {
    final fixture = await BackupFixture.create(label: 'clean-fail');
    addTearDown(fixture.dispose);
    final tempRoot = await Directory(joinPath(fixture.root.path, 'temp'))
        .create();
    final output = joinPath(fixture.root.path, 'blocked.enc');
    await Directory(output).create();

    await expectLater(
      BackupService(clock: fixtureClock()).createBackup(
        db: fixture.db,
        dekHex: fixture.dekHex,
        authMetaPath: fixture.authMetaPath,
        outputPath: output,
        appVersion: '1.0.0',
        tempRoot: tempRoot,
      ),
      throwsA(isA<BackupWriteException>()),
    );

    expect(tempRoot.listSync(), isEmpty);
    expect(hasBackupTempFiles(fixture.root), isFalse);
  });

  test('paket mengganti file tujuan lama secara atomik', () async {
    final fixture = await BackupFixture.create(label: 'replace');
    addTearDown(fixture.dispose);
    final output = joinPath(fixture.root.path, 'replace.enc');
    await File(output).writeAsString('paket-lama', flush: true);

    final result = await BackupService(clock: fixtureClock()).createBackup(
      db: fixture.db,
      dekHex: fixture.dekHex,
      authMetaPath: fixture.authMetaPath,
      outputPath: output,
      appVersion: '1.0.0',
    );

    final bytes = await File(output).readAsBytes();
    expect(bytes.sublist(0, 8), equals(ascii.encode('PSRBAK01')));
    expect(bytes.length, result.packageBytes);
  });
}

/// Menghitung baris tabel untuk asersi tes.
int countRowsForTest(Database db, String table) =>
    db.select('SELECT COUNT(*) AS c FROM $table').first['c'] as int;
