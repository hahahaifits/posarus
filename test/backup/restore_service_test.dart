import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/aead.dart';
import 'package:kasir_app/core/crypto/auth_meta.dart';
import 'package:kasir_app/core/db/database.dart';
import 'package:kasir_app/core/db/migrations/migrator.dart';
import 'package:kasir_app/core/db/migrations/rebuild.dart';
import 'package:kasir_app/core/db/migrations/v001_init.dart';
import 'package:kasir_app/core/db/migrations/v002_product_price.dart';
import 'package:kasir_app/domain/backup/backup_errors.dart';
import 'package:kasir_app/domain/backup/backup_io.dart';
import 'package:kasir_app/domain/backup/backup_package.dart';
import 'package:kasir_app/domain/backup/backup_service.dart';
import 'package:kasir_app/domain/backup/restore_service.dart';
import 'package:sqlite3/sqlite3.dart';

import '_support.dart';

void main() {
  test('restore penuh mengembalikan data, user_version, jumlah transaksi, '
      'dan integrity_check', () async {
    final fixture = await BackupFixture.create(label: 'full');
    addTearDown(fixture.dispose);
    final packagePath = await fixture.createBackup(name: 'full.enc');
    final expected = await logicalState(fixture.dbPath, fixture.dekHex);
    await fixture.closeDb();

    final modified = openDb(fixture.dbPath, dekHex: fixture.dekHex);
    addExtraSale(
      modified,
      transactionId: '01900000-0000-7000-8000-000000000004',
      invoiceNumber: 'AB12-261219-0002',
      qty: 1,
      unitPrice: 8000,
    );
    addExtraSale(
      modified,
      transactionId: '01900000-0000-7000-8000-000000000005',
      invoiceNumber: 'AB12-261219-0003',
      qty: 1,
      unitPrice: 9000,
    );
    modified.close();
    final beforeRestore = await logicalState(fixture.dbPath, fixture.dekHex);
    expect(beforeRestore['transaction_count'], 3);

    final tempRoot = await Directory(joinPath(fixture.root.path, 'temp'))
        .create();
    final result = await RestoreService(clock: fixtureClock()).restore(
      packagePath: packagePath,
      databasePath: fixture.dbPath,
      authMetaPath: fixture.authMetaPath,
      packagePassword: fixture.adminPassword,
      activeDbDekHex: fixture.dekHex,
      tempRoot: tempRoot,
    );

    expect(result.userVersion, currentSchemaVersion);
    expect(result.transactionCount, 1);
    expect(result.cipherVersion, isNotEmpty);
    expect(result.autoBackupPath, isNotNull);
    expect(File(result.autoBackupPath!).existsSync(), isTrue);
    expect(tempRoot.listSync(), isEmpty);
    expect(hasBackupTempFiles(fixture.root), isFalse);

    final restored = await logicalState(fixture.dbPath, fixture.dekHex);
    expect(restored['transactions'], equals(expected['transactions']));
    expect(
      restored['transaction_items'],
      equals(expected['transaction_items']),
    );
    expect(restored['stock_movements'], equals(expected['stock_movements']));
    expect(restored['audit_log'], equals(expected['audit_log']));
    expect(restored['products'], equals(expected['products']));
    expect(restored['user_version'], currentSchemaVersion);
    expect(restored['integrity'], ['ok']);
    expect(restored['foreign_keys'], isEmpty);

    final oldState = await logicalState(result.autoBackupPath!, fixture.dekHex);
    expect(oldState['transaction_count'], 3);

    final packageBytes = await File(packagePath).readAsBytes();
    final contents = await const BackupPackageCodec().open(
      packageBytes: packageBytes,
      packageDekHex: fixture.dekHex,
    );
    expect(
      await readAuthMetaString(fixture.authMetaPath),
      contents.header.authMeta.toJsonString(),
    );
  });

  test(
    'backup otomatis DB lama dibuat dengan kunci lama saat DEK berbeda',
    () async {
      final source = await BackupFixture.create(label: 'source');
      final target = await BackupFixture.create(label: 'target');
      addTearDown(source.dispose);
      addTearDown(target.dispose);

      addExtraSale(
        target.db,
        transactionId: '01900000-0000-7000-8000-000000000006',
        invoiceNumber: 'AB12-261219-0002',
        qty: 1,
        unitPrice: 7500,
      );
      expect(
        (await logicalState(source.dbPath, source.dekHex))['transaction_count'],
        1,
      );
      expect(
        (await logicalState(target.dbPath, target.dekHex))['transaction_count'],
        2,
      );

      final packagePath = await source.createBackup(name: 'source.enc');
      final sourceState = await logicalState(source.dbPath, source.dekHex);
      await source.closeDb();
      await target.closeDb();

      final result = await RestoreService(clock: fixtureClock()).restore(
        packagePath: packagePath,
        databasePath: target.dbPath,
        authMetaPath: target.authMetaPath,
        packageDekHex: source.dekHex,
        activeDbDekHex: target.dekHex,
      );

      expect(result.autoBackupPath, isNotNull);
      final restored = await logicalState(target.dbPath, source.dekHex);
      expect(restored['transactions'], equals(sourceState['transactions']));
      expect(
        restored['stock_movements'],
        equals(sourceState['stock_movements']),
      );

      final oldTarget = await logicalState(
        result.autoBackupPath!,
        target.dekHex,
      );
      expect(oldTarget['transaction_count'], 2);
    },
  );

  test('restore batal dan DB lama utuh saat password salah', () async {
    final fixture = await BackupFixture.create(label: 'wrong-password');
    addTearDown(fixture.dispose);
    final packagePath = await fixture.createBackup(name: 'password.enc');
    await fixture.closeDb();
    final baseline = await logicalState(fixture.dbPath, fixture.dekHex);
    final authBefore = await readAuthMetaString(fixture.authMetaPath);
    final tempRoot = await Directory(joinPath(fixture.root.path, 'temp'))
        .create();

    await expectLater(
      RestoreService(clock: fixtureClock()).restore(
        packagePath: packagePath,
        databasePath: fixture.dbPath,
        authMetaPath: fixture.authMetaPath,
        packagePassword: 'password-palsu',
        tempRoot: tempRoot,
      ),
      throwsA(isA<RestoreAuthenticationException>()),
    );

    expect(
      await logicalState(fixture.dbPath, fixture.dekHex),
      equals(baseline),
    );
    expect(await readAuthMetaString(fixture.authMetaPath), authBefore);
    expect(hasAutoBackupFile(fixture.root), isFalse);
    expect(tempRoot.listSync(), isEmpty);
  });

  test('restore batal dan DB lama utuh saat kunci DEK salah', () async {
    final fixture = await BackupFixture.create(label: 'wrong-key');
    addTearDown(fixture.dispose);
    final packagePath = await fixture.createBackup(name: 'key.enc');
    await fixture.closeDb();
    final baseline = await logicalState(fixture.dbPath, fixture.dekHex);

    await expectLater(
      RestoreService(clock: fixtureClock()).restore(
        packagePath: packagePath,
        databasePath: fixture.dbPath,
        authMetaPath: fixture.authMetaPath,
        packageDekHex: '0' * 64,
      ),
      throwsA(isA<RestoreAuthenticationException>()),
    );

    expect(
      await logicalState(fixture.dbPath, fixture.dekHex),
      equals(baseline),
    );
    expect(hasAutoBackupFile(fixture.root), isFalse);
  });

  test('restore batal dan DB lama utuh saat file .enc dimodifikasi', () async {
    final fixture = await BackupFixture.create(label: 'corrupt');
    addTearDown(fixture.dispose);
    final packagePath = await fixture.createBackup(name: 'valid.enc');
    await fixture.closeDb();
    final baseline = await logicalState(fixture.dbPath, fixture.dekHex);

    final bytes = await File(packagePath).readAsBytes();
    final corrupted = Uint8List.fromList(bytes);
    corrupted[corrupted.length - 10] ^= 0xFF;
    final corruptedPath = joinPath(fixture.root.path, 'corrupt.enc');
    await writePackageBytes(corruptedPath, corrupted);

    final tempRoot = await Directory(joinPath(fixture.root.path, 'temp'))
        .create();
    await expectLater(
      RestoreService(clock: fixtureClock()).restore(
        packagePath: corruptedPath,
        databasePath: fixture.dbPath,
        authMetaPath: fixture.authMetaPath,
        packageDekHex: fixture.dekHex,
        tempRoot: tempRoot,
      ),
      throwsA(isA<RestoreAuthenticationException>()),
    );

    expect(
      await logicalState(fixture.dbPath, fixture.dekHex),
      equals(baseline),
    );
    expect(hasAutoBackupFile(fixture.root), isFalse);
    expect(tempRoot.listSync(), isEmpty);
  });

  test(
    'cross-header transplant: header A + body B ditolak tanpa swap',
    () async {
      final fixture = await BackupFixture.create(label: 'cross-header');
      addTearDown(fixture.dispose);

      final packageAPath = await fixture.createBackup(name: 'backup-a.enc');
      addExtraSale(
        fixture.db,
        transactionId: '01900000-0000-7000-8000-000000000007',
        invoiceNumber: 'AB12-261219-0002',
        qty: 1,
        unitPrice: 7000,
      );

      // Header B harus berbeda, tetapi password dan DEK tetap sama. Dengan
      // demikian penolakan body B membuktikan AAD mengikat header, bukan DEK beda.
      final dek = hexToBytes(fixture.dekHex);
      try {
        final authMetaB = await const AuthMetaService().create(
          adminPassword: fixture.adminPassword,
          recoveryKey: fixture.recoveryKey,
          dek: dek,
          iterations: 1000,
        );
        await saveAuthMetaAtomically(fixture.authMetaPath, authMetaB);
      } finally {
        dek.fillRange(0, dek.length, 0);
      }
      final packageBPath = await fixture.createBackup(name: 'backup-b.enc');
      await fixture.closeDb();

      final bytesA = await File(packageAPath).readAsBytes();
      final bytesB = await File(packageBPath).readAsBytes();
      const fixedHeaderLength = 13; // magic(8) + versi(1) + headerLen(4)

      int parseBodyOffset(Uint8List bytes) {
        expect(bytes.length, greaterThan(fixedHeaderLength + 12 + 16));
        expect(ascii.decode(bytes.sublist(0, 8)), kBackupPackageMagic);
        expect(bytes[8], kBackupPackageFormatVersion);
        final headerLength = ByteData.sublistView(bytes)
            .getUint32(9, Endian.big);
        final bodyOffset = fixedHeaderLength + headerLength;
        expect(bodyOffset + 12 + 16, lessThan(bytes.length));

        final decoded = jsonDecode(
          utf8.decode(bytes.sublist(fixedHeaderLength, bodyOffset)),
        );
        expect(decoded, isA<Map>());
        final headerJson = Map<String, Object?>.from(decoded as Map);
        expect(headerJson['format'], kBackupPackageHeaderFormat);
        expect(headerJson['format_version'], kBackupPackageFormatVersion);
        expect(headerJson['auth_meta'], isA<Map>());
        return bodyOffset;
      }

      final bodyOffsetA = parseBodyOffset(bytesA);
      final bodyOffsetB = parseBodyOffset(bytesB);
      final headerA = Uint8List.fromList(bytesA.sublist(0, bodyOffsetA));
      final headerB = Uint8List.fromList(bytesB.sublist(0, bodyOffsetB));
      final bodyB = Uint8List.fromList(bytesB.sublist(bodyOffsetB));
      expect(headerA, isNot(orderedEquals(headerB)));

      // Kedua sumber harus benar-benar valid dan berisi kondisi DB berbeda.
      const codec = BackupPackageCodec();
      final contentsA = await codec.open(
        packageBytes: bytesA,
        packagePassword: fixture.adminPassword,
      );
      final contentsB = await codec.open(
        packageBytes: bytesB,
        packagePassword: fixture.adminPassword,
      );
      try {
        expect(contentsA.manifest.transactionCount, 1);
        expect(contentsB.manifest.transactionCount, 2);
      } finally {
        contentsA.dek.fillRange(0, contentsA.dek.length, 0);
        contentsB.dek.fillRange(0, contentsB.dek.length, 0);
      }

      final malicious = Uint8List(headerA.length + bodyB.length)
        ..setAll(0, headerA)
        ..setAll(headerA.length, bodyB);
      expect(
        ByteData.sublistView(malicious).getUint32(9, Endian.big),
        ByteData.sublistView(bytesA).getUint32(9, Endian.big),
      );
      expect(malicious.sublist(headerA.length), orderedEquals(bodyB));
      final maliciousPath = joinPath(fixture.root.path, 'cross-header.enc');
      await writePackageBytes(maliciousPath, malicious);

      final baseline = await logicalState(fixture.dbPath, fixture.dekHex);
      final authBefore = await readAuthMetaString(fixture.authMetaPath);
      expect(baseline['transaction_count'], 2);
      final tempRoot = await Directory(joinPath(fixture.root.path, 'temp'))
          .create();

      await expectLater(
        RestoreService(clock: fixtureClock()).restore(
          packagePath: maliciousPath,
          databasePath: fixture.dbPath,
          authMetaPath: fixture.authMetaPath,
          packagePassword: fixture.adminPassword,
          tempRoot: tempRoot,
        ),
        throwsA(
          anyOf(
            isA<RestoreAuthenticationException>(),
            isA<RestoreFormatException>(),
          ),
        ),
      );

      final after = await logicalState(fixture.dbPath, fixture.dekHex);
      expect(after['transaction_count'], 2);
      expect(after, equals(baseline));
      expect(await readAuthMetaString(fixture.authMetaPath), authBefore);
      expect(hasAutoBackupFile(fixture.root), isFalse);
      expect(tempRoot.listSync(), isEmpty);
      expect(hasBackupTempFiles(fixture.root), isFalse);
    },
  );

  test(
    'restore batal saat hash snapshot tidak cocok dengan manifest',
    () async {
      final fixture = await BackupFixture.create(label: 'hash');
      addTearDown(fixture.dispose);
      final packagePath = await fixture.createBackup(name: 'hash.enc');
      await fixture.closeDb();
      final baseline = await logicalState(fixture.dbPath, fixture.dekHex);
      final contents = await const BackupPackageCodec().open(
        packageBytes: await File(packagePath).readAsBytes(),
        packageDekHex: fixture.dekHex,
      );
      final tamperedPath = joinPath(fixture.root.path, 'hash-tampered.enc');
      await writeRebuiltPackage(
        path: tamperedPath,
        contents: contents,
        manifest: contents.manifest.copyWith(snapshotSha256: '0' * 64),
      );

      await expectLater(
        RestoreService(clock: fixtureClock()).restore(
          packagePath: tamperedPath,
          databasePath: fixture.dbPath,
          authMetaPath: fixture.authMetaPath,
          packageDekHex: fixture.dekHex,
        ),
        throwsA(
          isA<ManifestMismatchException>().having(
            (error) => error.field,
            'field',
            'snapshot_sha256',
          ),
        ),
      );

      expect(
        await logicalState(fixture.dbPath, fixture.dekHex),
        equals(baseline),
      );
      expect(hasAutoBackupFile(fixture.root), isFalse);
    },
  );

  test('restore batal saat jumlah transaksi manifest tidak cocok', () async {
    final fixture = await BackupFixture.create(label: 'count');
    addTearDown(fixture.dispose);
    final packagePath = await fixture.createBackup(name: 'count.enc');
    await fixture.closeDb();
    final baseline = await logicalState(fixture.dbPath, fixture.dekHex);
    final contents = await const BackupPackageCodec().open(
      packageBytes: await File(packagePath).readAsBytes(),
      packageDekHex: fixture.dekHex,
    );
    final tamperedPath = joinPath(fixture.root.path, 'count-tampered.enc');
    await writeRebuiltPackage(
      path: tamperedPath,
      contents: contents,
      manifest: contents.manifest.copyWith(transactionCount: 99),
    );

    await expectLater(
      RestoreService(clock: fixtureClock()).restore(
        packagePath: tamperedPath,
        databasePath: fixture.dbPath,
        authMetaPath: fixture.authMetaPath,
        packageDekHex: fixture.dekHex,
      ),
      throwsA(
        isA<ManifestMismatchException>().having(
          (error) => error.field,
          'field',
          'transaction_count',
        ),
      ),
    );

    expect(
      await logicalState(fixture.dbPath, fixture.dekHex),
      equals(baseline),
    );
    expect(hasAutoBackupFile(fixture.root), isFalse);
  });

  test('restore batal saat user_version manifest tidak cocok', () async {
    final fixture = await BackupFixture.create(label: 'schema');
    addTearDown(fixture.dispose);
    final packagePath = await fixture.createBackup(name: 'schema.enc');
    await fixture.closeDb();
    final baseline = await logicalState(fixture.dbPath, fixture.dekHex);
    final contents = await const BackupPackageCodec().open(
      packageBytes: await File(packagePath).readAsBytes(),
      packageDekHex: fixture.dekHex,
    );
    final tamperedPath = joinPath(fixture.root.path, 'schema-tampered.enc');
    await writeRebuiltPackage(
      path: tamperedPath,
      contents: contents,
      manifest: contents.manifest.copyWith(userVersion: 0),
    );

    await expectLater(
      RestoreService(clock: fixtureClock()).restore(
        packagePath: tamperedPath,
        databasePath: fixture.dbPath,
        authMetaPath: fixture.authMetaPath,
        packageDekHex: fixture.dekHex,
      ),
      throwsA(
        isA<ManifestMismatchException>().having(
          (error) => error.field,
          'field',
          'user_version',
        ),
      ),
    );

    expect(
      await logicalState(fixture.dbPath, fixture.dekHex),
      equals(baseline),
    );
    expect(hasAutoBackupFile(fixture.root), isFalse);
  });

  test(
    'restore menolak versi skema backup yang lebih baru dari aplikasi',
    () async {
      final fixture = await BackupFixture.create(label: 'downgrade');
      addTearDown(fixture.dispose);
      final packagePath = await fixture.createBackup(name: 'downgrade.enc');
      await fixture.closeDb();
      final baseline = await logicalState(fixture.dbPath, fixture.dekHex);
      final contents = await const BackupPackageCodec().open(
        packageBytes: await File(packagePath).readAsBytes(),
        packageDekHex: fixture.dekHex,
      );
      final tamperedPath = joinPath(
        fixture.root.path,
        'downgrade-tampered.enc',
      );
      await writeRebuiltPackage(
        path: tamperedPath,
        contents: contents,
        manifest: contents.manifest.copyWith(
          userVersion: currentSchemaVersion + 1,
        ),
      );

      await expectLater(
        RestoreService(clock: fixtureClock()).restore(
          packagePath: tamperedPath,
          databasePath: fixture.dbPath,
          authMetaPath: fixture.authMetaPath,
          packageDekHex: fixture.dekHex,
        ),
        throwsA(isA<RestoreException>()),
      );

      expect(
        await logicalState(fixture.dbPath, fixture.dekHex),
        equals(baseline),
      );
      expect(hasAutoBackupFile(fixture.root), isFalse);
    },
  );

  test('restore batal dan DB lama utuh saat integrity_check gagal', () async {
    final fixture = await BackupFixture.create(label: 'integrity');
    addTearDown(fixture.dispose);
    final packagePath = await fixture.createBackup(name: 'integrity.enc');
    await fixture.closeDb();
    final baseline = await logicalState(fixture.dbPath, fixture.dekHex);
    final contents = await const BackupPackageCodec().open(
      packageBytes: await File(packagePath).readAsBytes(),
      packageDekHex: fixture.dekHex,
    );
    final corruptedSnapshot = corruptSnapshotData(contents.snapshotBytes);
    final tamperedPath = joinPath(fixture.root.path, 'integrity-tampered.enc');
    final tempRoot = await Directory(joinPath(fixture.root.path, 'temp'))
        .create();
    await writeRebuiltPackage(
      path: tamperedPath,
      contents: contents,
      manifest: contents.manifest.copyWith(
        snapshotSha256: await sha256Hex(corruptedSnapshot),
        snapshotBytes: corruptedSnapshot.length,
      ),
      snapshotBytes: corruptedSnapshot,
    );

    await expectLater(
      RestoreService(clock: fixtureClock()).restore(
        packagePath: tamperedPath,
        databasePath: fixture.dbPath,
        authMetaPath: fixture.authMetaPath,
        packageDekHex: fixture.dekHex,
        tempRoot: tempRoot,
      ),
      throwsA(isA<RestoreIntegrityException>()),
    );

    expect(
      await logicalState(fixture.dbPath, fixture.dekHex),
      equals(baseline),
    );
    expect(hasAutoBackupFile(fixture.root), isFalse);
    expect(tempRoot.listSync(), isEmpty);
  });

  test('restore menolak permintaan tanpa password atau kunci DEK', () async {
    final fixture = await BackupFixture.create(label: 'no-key');
    addTearDown(fixture.dispose);
    final packagePath = await fixture.createBackup(name: 'no-key.enc');
    await fixture.closeDb();
    final baseline = await logicalState(fixture.dbPath, fixture.dekHex);

    await expectLater(
      RestoreService(clock: fixtureClock()).restore(
        packagePath: packagePath,
        databasePath: fixture.dbPath,
        authMetaPath: fixture.authMetaPath,
      ),
      throwsA(isA<RestoreException>()),
    );

    expect(
      await logicalState(fixture.dbPath, fixture.dekHex),
      equals(baseline),
    );
    expect(hasAutoBackupFile(fixture.root), isFalse);
  });

  test('restore paket skema v002 lalu buka sesi memigrasi ke skema terbaru, '
      'menormalkan nomor pelanggan, dan memetakan role ke owner', () async {
    // Paket lama: DB v002 (v001 + ALTER sell_price) dengan nomor HP mentah.
    final sourceRoot = await Directory.systemTemp.createTemp(
      'posarus_v2_package_',
    );
    addTearDown(() async {
      if (await sourceRoot.exists()) {
        await sourceRoot.delete(recursive: true);
      }
    });
    final sourceDbPath = joinPath(sourceRoot.path, 'v2.db');
    final sourceAuthMetaPath = joinPath(sourceRoot.path, 'auth_meta.json');
    final dek = const Aead().generateKey();
    final dekHex = bytesToHex(dek);
    const packagePassword = 'admin-pass-123';

    final legacy = openDb(sourceDbPath, dekHex: dekHex);
    for (final statement in v001Statements) {
      legacy.execute(statement);
    }
    for (final statement in v002Statements) {
      legacy.execute(statement);
    }
    legacy.userVersion = 2;
    seedBackupData(legacy, staffRole: 'admin', staffName: 'Admin');
    legacy.execute(
      'INSERT INTO customers (id, name, phone, is_active, created_at, '
      'updated_at) VALUES (?, ?, ?, 1, ?, ?)',
      ['c1', 'Bu Sri', '0812-3456-7890', fixtureTime, fixtureTime],
    );
    await saveAuthMetaAtomically(
      sourceAuthMetaPath,
      await const AuthMetaService().create(
        adminPassword: packagePassword,
        recoveryKey: 'recovery-secret-123',
        dek: dek,
        iterations: 1000,
      ),
    );
    final packagePath = joinPath(sourceRoot.path, 'v2.enc');
    final backup = await BackupService(clock: fixtureClock()).createBackup(
      db: legacy,
      dekHex: dekHex,
      authMetaPath: sourceAuthMetaPath,
      outputPath: packagePath,
      appVersion: '0.10.0-alpha+9',
    );
    expect(backup.manifest.userVersion, 2);
    legacy.close();

    final target = await BackupFixture.create(label: 'v2-restore');
    addTearDown(target.dispose);
    await target.closeDb();
    final tempRoot = await Directory(joinPath(target.root.path, 'temp'))
        .create();

    final restored = await RestoreService(clock: fixtureClock()).restore(
      packagePath: packagePath,
      databasePath: target.dbPath,
      authMetaPath: target.authMetaPath,
      packagePassword: packagePassword,
      activeDbDekHex: target.dekHex,
      tempRoot: tempRoot,
    );
    // Paket dipulihkan apa adanya; migrasi berjalan saat sesi dibuka. DB hasil
    // restore memakai kunci paket (auth_meta ikut dipulihkan).
    expect(restored.userVersion, 2);

    final reopened = openDb(target.dbPath, dekHex: dekHex);
    addTearDown(reopened.close);
    expect(readUserVersion(reopened), 2);

    migrate(reopened);

    expect(readUserVersion(reopened), currentSchemaVersion);
    expect(
      reopened
          .select("SELECT phone FROM customers WHERE id = 'c1'")
          .single['phone'],
      '6281234567890',
    );
    // Migrasi v004 ikut menyembuhkan paket lama: `admin` menjadi `owner`.
    final healedStaff = reopened
        .select("SELECT name, role FROM staff_users WHERE id = 's1'")
        .single;
    expect(healedStaff['name'], 'Pemilik');
    expect(healedStaff['role'], 'owner');
    expect(foreignKeyViolations(reopened), isEmpty);
    expect(
      () => reopened.execute(
        'INSERT INTO customers (id, name, phone, created_at, updated_at) '
        "VALUES ('c2', 'Duplikat', '6281234567890', ?, ?)",
        [fixtureTime, fixtureTime],
      ),
      throwsA(isA<SqliteException>()),
    );
  });
}
