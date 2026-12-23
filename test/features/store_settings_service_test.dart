import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/kdf.dart';
import 'package:kasir_app/core/crypto/pin_service.dart';
import 'package:kasir_app/core/db/migrations/migrator.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/core/utils/id_gen.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/diagnostic_log_service.dart';
import 'package:kasir_app/domain/services/staff_pin_service.dart';
import 'package:kasir_app/domain/services/store_settings_service.dart';

import '_support.dart';

/// Varian cepat: PBKDF2 20 iterasi, bukan 600.000.
class _FastPinService extends PinService {
  const _FastPinService();

  static const int _iterations = 20;

  @override
  Future<PinRecord> createPin(
    String pin, {
    int iterations = kPbkdf2DefaultIterations,
  }) async {
    requireValidPinFormat(pin);
    final salt = generateKdfSalt(length: kPinSaltLengthBytes);
    final hash = await deriveKeyFromPasswordInBackground(
      password: pin,
      salt: salt,
      iterations: _iterations,
      outputLength: kPinHashLengthBytes,
    );
    return PinRecord(salt: salt, hash: hash);
  }

  @override
  Future<bool> verifyPin({
    required String pin,
    required PinRecord record,
    DateTime? now,
    int iterations = kPbkdf2DefaultIterations,
  }) async {
    if (!isValidPinFormat(pin) || isLocked(record.backoff, now: now)) {
      return false;
    }
    final candidate = await deriveKeyFromPasswordInBackground(
      password: pin,
      salt: record.salt,
      iterations: _iterations,
      outputLength: kPinHashLengthBytes,
    );
    try {
      return constantTimeEquals(candidate, record.hash);
    } finally {
      candidate.fillRange(0, candidate.length, 0);
    }
  }
}

void main() {
  final fixedNow = DateTime.utc(2026, 12, 20, 10);
  late Directory directory;
  late AppDataPaths paths;
  late SetupResult setup;
  late DiagnosticLogService diagnostics;
  late StoreSettingsService service;

  setUp(() async {
    directory = createTestDirectory('posarus_settings');
    paths = testPaths(directory);
    setup = await fastSetup(paths);
    diagnostics = DiagnosticLogService(
      directory: paths.directory,
      clock: Clock.fixed(fixedNow),
    );
    service = StoreSettingsService(
      staffPinService: const StaffPinService(pinService: _FastPinService()),
      diagnostics: diagnostics,
      clock: Clock.fixed(fixedNow),
    );
  });

  tearDown(() {
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    deleteTestDirectory(directory);
  });

  test('profil toko terbaca dan device_id UUIDv7 stabil', () async {
    final profile = await service.readProfile(
      session: setup.session,
      paths: paths,
    );

    expect(profile.storeName, 'Warung Tes');
    expect(profile.storeTimezone, '+07:00');
    expect(profile.storePhone, isEmpty);
    expect(profile.receiptFooter, isEmpty);
    expect(profile.schemaVersion, currentSchemaVersion);
    expect(isUuidV7(profile.deviceId), isTrue);
    expect(profile.lastBackupAt, isNull);
    expect(profile.lastBackupFile, isNull);

    final again = await service.readProfile(
      session: setup.session,
      paths: paths,
    );
    expect(again.deviceId, profile.deviceId);
  });

  test(
    'updateStoreProfile mengubah sesi langsung dan menolak input salah',
    () async {
      final profile = await service.updateStoreProfile(
        session: setup.session,
        paths: paths,
        storeName: '  Toko Maju  ',
        storeTimezone: 'WITA',
      );

      expect(profile.storeName, 'Toko Maju');
      expect(profile.storeTimezone, '+08:00');
      expect(setup.session.storeName, 'Toko Maju');
      expect(setup.session.storeTimezone, '+08:00');

      await expectLater(
        service.updateStoreProfile(
          session: setup.session,
          paths: paths,
          storeName: '   ',
          storeTimezone: '+07:00',
        ),
        throwsA(isA<SettingsValidationException>()),
      );
      await expectLater(
        service.updateStoreProfile(
          session: setup.session,
          paths: paths,
          storeName: 'Toko',
          storeTimezone: 'bukan-zona',
        ),
        throwsA(isA<SettingsValidationException>()),
      );

      expect(setup.session.storeName, 'Toko Maju');
      expect(setup.session.storeTimezone, '+08:00');
    },
  );

  test(
    'identitas struk menormalkan nomor HP dan membatasi catatan kaki',
    () async {
      expect(normalizeStorePhone('0812-3456-7890'), '6281234567890');
      expect(normalizeStorePhone('+62 812 3456 7890'), '6281234567890');
      expect(normalizeStorePhone('   '), isEmpty);
      expect(
        () => normalizeStorePhone('12345'),
        throwsA(isA<SettingsValidationException>()),
      );

      final profile = await service.updateReceiptProfile(
        session: setup.session,
        paths: paths,
        storePhone: '+62 812-3456-7890',
        receiptFooter: '  Terima kasih sudah berbelanja.  ',
      );

      expect(profile.storePhone, '6281234567890');
      expect(profile.receiptFooter, 'Terima kasih sudah berbelanja.');
      expect(profile.hasStorePhone, isTrue);
      expect(profile.hasReceiptFooter, isTrue);

      await expectLater(
        service.updateReceiptProfile(
          session: setup.session,
          paths: paths,
          storePhone: '',
          receiptFooter: 'x' * (kReceiptFooterMaxLength + 1),
        ),
        throwsA(isA<SettingsValidationException>()),
      );

      final unchanged = await service.readProfile(
        session: setup.session,
        paths: paths,
      );
      expect(unchanged.receiptFooter, 'Terima kasih sudah berbelanja.');
    },
  );

  test('PIN admin bisa diatur, status dibaca, dan kunci dibuka', () async {
    await service.setAdminPin(
      session: setup.session,
      paths: paths,
      pin: '1234',
    );

    var status = await service.readAdminPinStatus(session: setup.session);
    expect(status.hasPin, isTrue);
    expect(status.failedAttempts, 0);
    expect(status.lockedUntil, isNull);

    setup.session.database.execute(
      "UPDATE staff_users SET failed_attempts = 3, locked_until = ? "
      "WHERE role = 'owner'",
      ['2026-12-20T12:00:00.000Z'],
    );

    status = await service.readAdminPinStatus(session: setup.session);
    expect(status.failedAttempts, 3);
    expect(status.isLockedAt(fixedNow), isTrue);

    await service.unlockAdminPin(session: setup.session, paths: paths);
    status = await service.readAdminPinStatus(session: setup.session);
    expect(status.hasPin, isTrue);
    expect(status.failedAttempts, 0);
    expect(status.lockedUntil, isNull);
    expect(status.isLockedAt(fixedNow), isFalse);

    await expectLater(
      service.setAdminPin(session: setup.session, paths: paths, pin: '12'),
      throwsA(isA<SettingsValidationException>()),
    );
  });

  test(
    'ganti PIN memverifikasi kata sandi dulu, derivasi PIN hanya setelah benar',
    () async {
      await service.setAdminPin(
        session: setup.session,
        paths: paths,
        pin: '1234',
      );
      final authMetaBefore = await File(paths.authMetaPath).readAsBytes();
      final stages = <AdminPinSaveStage>[];

      await expectLater(
        service.setAdminPin(
          session: setup.session,
          paths: paths,
          pin: '5678',
          adminPassword: 'kata-sandi-salah',
          onStage: stages.add,
        ),
        throwsA(isA<SettingsAuthorizationException>()),
      );
      // Kata sandi salah: PBKDF2 PIN baru tidak pernah dijalankan.
      expect(stages, <AdminPinSaveStage>[AdminPinSaveStage.verifyingPassword]);

      final stillOld = await service.verifyAdminPin(
        session: setup.session,
        pin: '1234',
      );
      expect(stillOld.isVerified, isTrue);

      stages.clear();
      await service.setAdminPin(
        session: setup.session,
        paths: paths,
        pin: '5678',
        adminPassword: 'password-uji-123',
        onStage: stages.add,
      );
      expect(stages, <AdminPinSaveStage>[
        AdminPinSaveStage.verifyingPassword,
        AdminPinSaveStage.savingPin,
      ]);

      final changed = await service.verifyAdminPin(
        session: setup.session,
        pin: '5678',
      );
      expect(changed.isVerified, isTrue);
      // PIN disimpan di database; pembungkus kunci toko tidak boleh berubah.
      expect(await File(paths.authMetaPath).readAsBytes(), authMetaBefore);
    },
  );

  test('ganti PIN tanpa kata sandi admin ditolak sebelum derivasi', () async {
    await service.setAdminPin(
      session: setup.session,
      paths: paths,
      pin: '1234',
    );
    final stages = <AdminPinSaveStage>[];

    await expectLater(
      service.setAdminPin(
        session: setup.session,
        paths: paths,
        pin: '5678',
        onStage: stages.add,
      ),
      throwsA(isA<SettingsAuthorizationException>()),
    );
    expect(stages, isEmpty);
  });

  test('status cadangan terakhir disimpan ke settings', () async {
    final createdAt = DateTime.utc(2026, 12, 20, 9, 30);
    await service.recordBackup(
      session: setup.session,
      createdAtUtc: createdAt,
      fileName: 'posarus_20261220093000_abcd.enc',
    );

    final profile = await service.readProfile(
      session: setup.session,
      paths: paths,
    );
    expect(profile.lastBackupAt, createdAt);
    expect(profile.lastBackupFile, 'posarus_20261220093000_abcd.enc');

    await expectLater(
      service.recordBackup(
        session: setup.session,
        createdAtUtc: createdAt,
        fileName: '   ',
      ),
      throwsA(isA<SettingsValidationException>()),
    );
  });

  test('log pengaturan/pin hanya berisi field allowlist', () async {
    await service.setAdminPin(
      session: setup.session,
      paths: paths,
      pin: '1234',
    );
    await service.unlockAdminPin(session: setup.session, paths: paths);

    final text = await diagnostics.logFile.readAsString();
    expect(text, contains('"event_code":"kdf_pin_timing"'));
    expect(text, contains('"event_code":"pin_unlocked"'));
    expect(text, contains('"schema_version":$currentSchemaVersion'));
    expect(text, isNot(contains('1234')));
    expect(text, isNot(contains('Warung Tes')));
    expect(text, isNot(contains('auth_meta')));
  });

  test('ganti kata sandi admin tercatat dan kunci baru berlaku', () async {
    await service.changeAdminPassword(
      session: setup.session,
      paths: paths,
      schemaVersion: currentSchemaVersion,
      oldPassword: 'password-uji-123',
      newPassword: 'password-baru-456',
    );

    final text = await diagnostics.logFile.readAsString();
    expect(text, contains('"event_code":"kdf_pwd_timing"'));
    expect(text, isNot(contains('password-uji-123')));
    expect(text, isNot(contains('password-baru-456')));

    setup.session.lock();
    final reopened = await const AppBootstrap().unlockWithPassword(
      paths: paths,
      password: 'password-baru-456',
    );
    expect(reopened.storeName, 'Warung Tes');
    reopened.lock();
  });
}
