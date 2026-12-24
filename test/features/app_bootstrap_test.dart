import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/recovery_key.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/diagnostic_log_service.dart';

import '_support.dart';

void main() {
  const bootstrap = AppBootstrap();
  late Directory directory;
  late AppDataPaths paths;

  setUp(() {
    directory = createTestDirectory('posarus_bootstrap');
    paths = testPaths(directory);
  });

  tearDown(() {
    deleteTestDirectory(directory);
  });

  test(
    'setup membuat auth_meta, database, gudang default, dan settings',
    () async {
      expect(await bootstrap.hasAuthMeta(paths), isFalse);

      final result = await fastSetup(paths);

      expect(await bootstrap.hasAuthMeta(paths), isTrue);
      expect(File(paths.authMetaPath).existsSync(), isTrue);
      expect(File(paths.databasePath).existsSync(), isTrue);
      expect(result.storeName, 'Warung Tes');
      expect(result.storeTimezone, '+07:00');
      expect(isRecoveryKeyValid(result.recoveryKey), isTrue);
      expect(result.session.isOpen, isTrue);

      final db = result.session.database;
      final warehouses = db.select(
        'SELECT id, name, is_default FROM warehouses',
      );
      expect(warehouses.length, 1);
      expect(warehouses.first['name'], kDefaultWarehouseName);
      expect(warehouses.first['is_default'], 1);
      expect(warehouses.first['id'], result.warehouseId);

      final settings = <String, String>{
        for (final row in db.select('SELECT "key", value FROM settings'))
          row['key'] as String: row['value'] as String,
      };
      expect(settings['store_name'], 'Warung Tes');
      expect(settings['store_timezone'], '+07:00');
      expect(settings['device_code'], matches(RegExp(r'^[0-9A-Za-z]{4}$')));
      expect(settings['last_invoice_seq'], '0');

      final admin = db.select(
        "SELECT id, name, role, pin_hash, pin_salt FROM staff_users "
        "WHERE role = 'owner'",
      );
      expect(admin.length, 1);
      expect(admin.first['id'], result.adminStaffId);
      expect(admin.first['name'], 'Pemilik');
      expect(admin.first['pin_hash'], '');
      expect(admin.first['pin_salt'], '');

      result.session.lock();
      expect(result.session.isOpen, isFalse);
      expect(
        () => result.session.database,
        throwsA(isA<BootstrapStateException>()),
      );
    },
  );

  test(
    'kata sandi salah ditolak ramah, kata sandi benar membuka sesi',
    () async {
      final setup = await fastSetup(paths);
      setup.session.lock();

      await expectLater(
        bootstrap.unlockWithPassword(paths: paths, password: 'salah-sekali'),
        throwsA(isA<BootstrapAuthException>()),
      );

      final session = await bootstrap.unlockWithPassword(
        paths: paths,
        password: 'password-uji-123',
      );
      expect(session.isOpen, isTrue);
      expect(session.storeName, 'Warung Tes');
      expect(
        session.database.select('SELECT COUNT(*) c FROM warehouses').first['c'],
        1,
      );
      session.lock();
    },
  );

  test('login mencatat kdf_pwd_timing di log diagnostik allowlist', () async {
    final setup = await fastSetup(paths);
    setup.session.lock();

    await expectLater(
      bootstrap.unlockWithPassword(paths: paths, password: 'salah-sekali'),
      throwsA(isA<BootstrapAuthException>()),
    );
    final session = await bootstrap.unlockWithPassword(
      paths: paths,
      password: 'password-uji-123',
    );
    session.lock();

    final snapshot = await DiagnosticLogService(directory: directory).read();
    final timings = snapshot.entries
        .where((entry) => entry.eventCode == 'kdf_pwd_timing')
        .toList();
    expect(timings, hasLength(2));
    expect(timings.first.errorCode, DiagnosticErrorCode.authFailed.code);
    expect(timings.last.errorCode, isNull);
    expect(
      timings.every(
        (entry) => entry.durationMs != null && entry.durationMs! >= 0,
      ),
      isTrue,
    );
    final encoded = timings
        .map((entry) => entry.toJson().toString())
        .join('\n');
    expect(encoded, isNot(contains('salah-sekali')));
    expect(encoded, isNot(contains('password-uji-123')));
    expect(encoded, isNot(contains('Warung Tes')));
  });

  test('ganti kata sandi tidak mengenkripsi ulang database', () async {
    final setup = await fastSetup(paths);
    setup.session.lock();

    await bootstrap.changeAdminPassword(
      paths: paths,
      oldPassword: 'password-uji-123',
      newPassword: 'password-baru-456',
    );

    await expectLater(
      bootstrap.unlockWithPassword(paths: paths, password: 'password-uji-123'),
      throwsA(isA<BootstrapAuthException>()),
    );

    final session = await bootstrap.unlockWithPassword(
      paths: paths,
      password: 'password-baru-456',
    );
    expect(
      session.database.select('SELECT COUNT(*) c FROM warehouses').first['c'],
      1,
    );
    session.lock();
  });

  test('lupa kata sandi: recovery key memasang kata sandi baru', () async {
    final setup = await fastSetup(paths);
    setup.session.lock();

    await bootstrap.resetAdminPasswordWithRecoveryKey(
      paths: paths,
      recoveryKey: setup.recoveryKey,
      newPassword: 'password-pulih-789',
    );

    await expectLater(
      bootstrap.unlockWithPassword(paths: paths, password: 'password-uji-123'),
      throwsA(isA<BootstrapAuthException>()),
    );

    final session = await bootstrap.unlockWithPassword(
      paths: paths,
      password: 'password-pulih-789',
    );
    expect(
      session.database.select('SELECT COUNT(*) c FROM warehouses').first['c'],
      1,
    );
    session.lock();

    final recoverySession = await bootstrap.unlockWithRecoveryKey(
      paths: paths,
      recoveryKey: setup.recoveryKey,
    );
    expect(recoverySession.isOpen, isTrue);
    recoverySession.lock();
  });

  test('recovery key salah tidak mengubah auth_meta', () async {
    final setup = await fastSetup(paths);
    setup.session.lock();
    final before = File(paths.authMetaPath).readAsStringSync();

    await expectLater(
      bootstrap.resetAdminPasswordWithRecoveryKey(
        paths: paths,
        recoveryKey: 'ABCDE-FGHJK-LMNPQ-RSTUV-WXYZ2',
        newPassword: 'password-pulih-789',
      ),
      throwsA(isA<BootstrapAuthException>()),
    );

    expect(File(paths.authMetaPath).readAsStringSync(), before);
  });

  test('setup kedua ditolak dan zona waktu dinormalkan', () async {
    final first = await fastSetup(paths, timezone: 'wib');
    first.session.lock();
    await expectLater(
      fastSetup(paths),
      throwsA(isA<BootstrapStateException>()),
    );

    final otherDirectory = createTestDirectory('posarus_bootstrap_tz');
    addTearDown(() => deleteTestDirectory(otherDirectory));
    final otherPaths = testPaths(otherDirectory);
    final result = await fastSetup(otherPaths, timezone: 'Asia/Makassar');
    expect(result.storeTimezone, '+08:00');
    result.session.lock();
  });
}
