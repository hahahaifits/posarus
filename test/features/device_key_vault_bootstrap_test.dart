import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/auth_meta.dart';
import 'package:kasir_app/core/crypto/device_key_vault.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/diagnostic_log_service.dart';
import 'package:kasir_app/domain/services/store_backup_service.dart';

import '_support.dart';

/// Menghitung pemanggilan [unwrapDek] (jalur PBKDF2 600k).
class CountingAuthMetaService extends AuthMetaService {
  int unwrapCalls = 0;

  @override
  Future<Uint8List> unwrapDek({
    required AuthMeta meta,
    required String slot,
    required String secret,
  }) {
    unwrapCalls++;
    return super.unwrapDek(meta: meta, slot: slot, secret: secret);
  }
}

void main() {
  late Directory directory;
  late AppDataPaths paths;
  late FakeDeviceVault vault;
  late CountingAuthMetaService authMeta;
  late AppBootstrap bootstrap;
  late SetupResult setup;

  setUp(() async {
    directory = createTestDirectory('posarus_vault_bootstrap');
    paths = testPaths(directory);
    vault = FakeDeviceVault();
    authMeta = CountingAuthMetaService();
    bootstrap = AppBootstrap(deviceVault: vault, authMetaService: authMeta);
    setup = await bootstrap.createStore(
      paths: paths,
      request: const SetupRequest(
        storeName: 'Warung Vault',
        storeTimezone: kDefaultStoreTimezone,
        adminPassword: 'password-uji-123',
        kdfIterations: 20,
      ),
    );
  });

  tearDown(() {
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    deleteTestDirectory(directory);
  });

  test('login password menyimpan DEK, buka cepat tanpa PBKDF2', () async {
    final log = DiagnosticLogService(directory: directory);
    final loggedBootstrap = AppBootstrap(
      deviceVault: vault,
      authMetaService: authMeta,
      diagnostics: log,
    );
    await loggedBootstrap.setDeviceVaultEnabled(enabled: true);
    setup.session.lock();

    final passwordSession = await loggedBootstrap.unlockWithPassword(
      paths: paths,
      password: 'password-uji-123',
    );
    expect(vault.binding, isNotNull);
    expect(vault.storeCount, 1);
    expect(await vault.hasEntry(), isTrue);
    passwordSession.lock();
    authMeta.unwrapCalls = 0;

    final outcome = await loggedBootstrap.unlockWithDeviceVault(paths: paths);

    expect(authMeta.unwrapCalls, 0);
    expect(outcome.session.isOpen, isTrue);
    expect(
      outcome.session.database.select(
        'SELECT value FROM settings WHERE "key" = ?',
        ['store_name'],
      ).first['value'],
      'Warung Vault',
    );
    expect(outcome.durationMs, greaterThanOrEqualTo(0));
    outcome.session.lock();

    final snapshot = await log.read(limit: 10);
    expect(
      snapshot.entries.map((entry) => entry.eventCode),
      contains('vault_unlock_timing'),
    );
  });

  test(
    'login kata sandi tidak menulis ulang entri vault bila binding cocok',
    () async {
      await bootstrap.setDeviceVaultEnabled(enabled: true);
      setup.session.lock();

      final first = await bootstrap.unlockWithPassword(
        paths: paths,
        password: 'password-uji-123',
      );
      expect(vault.storeCount, 1);
      expect(await vault.hasEntry(), isTrue);
      first.lock();

      // Login kata sandi berikutnya dengan entri + fingerprint yang sama:
      // tidak ada prompt/penulisan ulang.
      final second = await bootstrap.unlockWithPassword(
        paths: paths,
        password: 'password-uji-123',
      );
      expect(vault.storeCount, 1);
      expect(await vault.hasEntry(), isTrue);
      expect(await vault.storedBinding(), vault.binding);
      second.lock();

      // Fingerprint berbeda (mis. auth_meta berubah dari luar alur): entri
      // lama tidak cocok, jadi DEK ditulis ulang.
      vault.binding = 'c' * 64;
      final third = await bootstrap.unlockWithPassword(
        paths: paths,
        password: 'password-uji-123',
      );
      expect(vault.storeCount, 2);
      third.lock();
    },
  );

  test(
    'fingerprint tidak cocok menghapus entri lalu kembali ke password',
    () async {
      await bootstrap.setDeviceVaultEnabled(enabled: true);
      setup.session.lock();
      final session = await bootstrap.unlockWithPassword(
        paths: paths,
        password: 'password-uji-123',
      );
      session.lock();
      expect(await vault.hasEntry(), isTrue);

      // Simulasi perubahan auth_meta (mis. ganti kata sandi dari luar alur).
      final file = File(paths.authMetaPath);
      await file.writeAsString('${await file.readAsString()}\n');
      final clearsBefore = vault.clearCount;

      await expectLater(
        bootstrap.unlockWithDeviceVault(paths: paths),
        throwsA(isA<BootstrapAuthException>()),
      );
      expect(vault.clearCount, greaterThan(clearsBefore));
      expect(await vault.hasEntry(), isFalse);

      final fallback = await bootstrap.unlockWithPassword(
        paths: paths,
        password: 'password-uji-123',
      );
      expect(fallback.isOpen, isTrue);
      fallback.lock();
    },
  );

  test(
    'vault gagal dibaca: entri dihapus, login password tetap mulus',
    () async {
      await bootstrap.setDeviceVaultEnabled(enabled: true);
      setup.session.lock();
      final session = await bootstrap.unlockWithPassword(
        paths: paths,
        password: 'password-uji-123',
      );
      session.lock();
      vault.failRead = true;

      await expectLater(
        bootstrap.unlockWithDeviceVault(paths: paths),
        throwsA(isA<BootstrapAuthException>()),
      );
      expect(await vault.hasEntry(), isFalse);

      vault.failRead = false;
      final fallback = await bootstrap.unlockWithPassword(
        paths: paths,
        password: 'password-uji-123',
      );
      expect(fallback.isOpen, isTrue);
      // Opt-in tetap aktif, jadi login password berikutnya mengisi lagi.
      expect(await vault.hasEntry(), isTrue);
      fallback.lock();
    },
  );

  test(
    'ganti kata sandi admin menghapus entri vault agar tidak basi',
    () async {
      await bootstrap.setDeviceVaultEnabled(enabled: true);
      setup.session.lock();
      final session = await bootstrap.unlockWithPassword(
        paths: paths,
        password: 'password-uji-123',
      );
      session.lock();
      expect(await vault.hasEntry(), isTrue);

      await bootstrap.changeAdminPassword(
        paths: paths,
        oldPassword: 'password-uji-123',
        newPassword: 'password-baru-456',
      );
      expect(await vault.hasEntry(), isFalse);

      await expectLater(
        bootstrap.unlockWithPassword(
          paths: paths,
          password: 'password-uji-123',
        ),
        throwsA(isA<BootstrapAuthException>()),
      );
      final opened = await bootstrap.unlockWithPassword(
        paths: paths,
        password: 'password-baru-456',
      );
      expect(opened.isOpen, isTrue);
      opened.lock();
    },
  );

  test('reset dengan kunci pemulihan juga menghapus entri vault', () async {
    await bootstrap.setDeviceVaultEnabled(enabled: true);
    setup.session.lock();
    final session = await bootstrap.unlockWithPassword(
      paths: paths,
      password: 'password-uji-123',
    );
    session.lock();
    expect(await vault.hasEntry(), isTrue);

    await bootstrap.resetAdminPasswordWithRecoveryKey(
      paths: paths,
      recoveryKey: setup.recoveryKey,
      newPassword: 'password-pulih-789',
    );
    expect(await vault.hasEntry(), isFalse);
  });

  test('setup toko baru membersihkan entri vault lama tanpa menulis/meminta prompt', () async {
    vault
      ..optedIn = true
      ..binding = 'c' * 64
      ..dek = Uint8List.fromList(List<int>.filled(32, 9));
    final clearsBefore = vault.clearCount;
    final storesBefore = vault.storeCount;

    final otherDirectory = createTestDirectory('posarus_vault_baru');
    addTearDown(() => deleteTestDirectory(otherDirectory));
    final newSetup = await bootstrap.createStore(
      paths: testPaths(otherDirectory),
      request: const SetupRequest(
        storeName: 'Toko Baru',
        storeTimezone: kDefaultStoreTimezone,
        adminPassword: 'password-baru-456',
        kdfIterations: 20,
      ),
    );
    addTearDown(newSetup.session.lock);

    expect(vault.clearCount, greaterThan(clearsBefore));
    expect(await vault.hasEntry(), isFalse);
    // Setup/PIN tidak boleh menulis DEK (sumber prompt biometrik prematur).
    expect(vault.storeCount, storesBefore);
    expect(vault.optedIn, isFalse);
  });

  test('auth_meta.json tetap persis sama dan tanpa field baru', () async {
    final before = await File(paths.authMetaPath).readAsString();

    await bootstrap.setDeviceVaultEnabled(enabled: true);
    setup.session.lock();
    final session = await bootstrap.unlockWithPassword(
      paths: paths,
      password: 'password-uji-123',
    );
    session.lock();
    expect(await vault.hasEntry(), isTrue);

    final after = await File(paths.authMetaPath).readAsString();
    expect(after, before);
    final json = Map<String, Object?>.from(jsonDecode(after) as Map);
    expect(json.keys.toSet(), <String>{
      'schema_version',
      'kdf_algo',
      'kdf_iterations',
      'kdf_salt',
      'key_slots',
    });
    expect(
      Map<String, Object?>.from(json['key_slots'] as Map).keys.toSet(),
      <String>{'admin', 'recovery'},
    );
    expect(json['kdf_iterations'], 20);
  });

  test('restore cadangan .enc menghapus entri vault lama', () async {
    final service = StoreBackupService(deviceVault: vault);
    final backup = await service.createBackup(
      session: setup.session,
      paths: paths,
    );
    await bootstrap.setDeviceVaultEnabled(enabled: true);
    setup.session.lock();
    final session = await bootstrap.unlockWithPassword(
      paths: paths,
      password: 'password-uji-123',
    );
    session.lock();
    expect(await vault.hasEntry(), isTrue);

    final preparation = await service.prepareRestore(
      packagePath: backup.file.path,
      adminPassword: 'password-uji-123',
    );
    await service.executeRestoreWithoutSession(
      paths: paths,
      preparation: preparation,
      activeAdminPassword: 'password-uji-123',
    );

    expect(await vault.hasEntry(), isFalse);
    expect(vault.optedIn, isFalse);
    expect(await File(paths.authMetaPath).exists(), isTrue);

    // Simulasi restart setelah restore: status dibaca ulang tanpa memeriksa
    // namespace biometrik, jadi tidak ada prompt liar di layar Login.
    vault.hasEntryCount = 0;
    final restarted = AppBootstrap(
      deviceVault: vault,
      authMetaService: authMeta,
    );
    final status = await restarted.deviceVaultStatus();
    expect(status.supported, isTrue);
    expect(status.optedIn, isFalse);
    expect(status.hasEntry, isFalse);
    expect(status.canFastUnlock, isFalse);
    expect(vault.hasEntryCount, 0);
  });

  test('tanpa opt-in status tidak memeriksa entri vault', () async {
    vault
      ..optedIn = false
      ..binding = 'a' * 64
      ..dek = Uint8List.fromList(List<int>.filled(32, 4));
    vault.hasEntryCount = 0;

    final status = await bootstrap.deviceVaultStatus();

    expect(status.supported, isTrue);
    expect(status.optedIn, isFalse);
    expect(status.hasEntry, isFalse);
    expect(status.canFastUnlock, isFalse);
    expect(vault.hasEntryCount, 0);
  });

  test(
    'platform tanpa dukungan (Windows/host) aman dan password normal',
    () async {
      final desktopBootstrap = AppBootstrap(authMetaService: authMeta);
      setup.session.lock();

      final status = await desktopBootstrap.deviceVaultStatus();
      expect(status.supported, isFalse);
      expect(status.canFastUnlock, isFalse);
      expect(status.unavailableCode, DeviceVaultUnavailableCode.platform);

      await expectLater(
        desktopBootstrap.unlockWithDeviceVault(paths: paths),
        throwsA(isA<BootstrapAuthException>()),
      );

      final session = await desktopBootstrap.unlockWithPassword(
        paths: paths,
        password: 'password-uji-123',
      );
      expect(session.isOpen, isTrue);
      session.lock();
    },
  );

  test('status Buka Cepat mengikuti opt-in dan ketersediaan entri', () async {
    expect((await bootstrap.deviceVaultStatus()).supported, isTrue);
    expect((await bootstrap.deviceVaultStatus()).canFastUnlock, isFalse);

    await bootstrap.setDeviceVaultEnabled(enabled: true);
    var status = await bootstrap.deviceVaultStatus();
    expect(status.optedIn, isTrue);
    expect(status.hasEntry, isFalse);

    setup.session.lock();
    final session = await bootstrap.unlockWithPassword(
      paths: paths,
      password: 'password-uji-123',
    );
    session.lock();

    status = await bootstrap.deviceVaultStatus();
    expect(status.hasEntry, isTrue);
    expect(status.canFastUnlock, isTrue);

    await bootstrap.setDeviceVaultEnabled(enabled: false);
    status = await bootstrap.deviceVaultStatus();
    expect(status.optedIn, isFalse);
    expect(status.hasEntry, isFalse);
    expect(status.canFastUnlock, isFalse);
    expect(vault.dek, isNull);
    expect(vault.clearCount, greaterThan(0));
  });

  test(
    'pembatalan prompt tidak menghapus entri dan menjadi exception khusus',
    () async {
      await bootstrap.setDeviceVaultEnabled(enabled: true);
      setup.session.lock();
      final session = await bootstrap.unlockWithPassword(
        paths: paths,
        password: 'password-uji-123',
      );
      session.lock();
      expect(await vault.hasEntry(), isTrue);
      final clearsBefore = vault.clearCount;

      vault.cancelRead = true;
      await expectLater(
        bootstrap.unlockWithDeviceVault(paths: paths),
        throwsA(isA<FastUnlockCancelledException>()),
      );

      expect(vault.clearCount, clearsBefore);
      expect(await vault.hasEntry(), isTrue);
      vault.cancelRead = false;

      final outcome = await bootstrap.unlockWithDeviceVault(paths: paths);
      expect(outcome.session.isOpen, isTrue);
      outcome.session.lock();
    },
  );

  test(
    'gagal buka DB/fingerprint: entri dihapus dan buffer DEK di-zero',
    () async {
      await bootstrap.setDeviceVaultEnabled(enabled: true);
      setup.session.lock();
      final session = await bootstrap.unlockWithPassword(
        paths: paths,
        password: 'password-uji-123',
      );
      session.lock();
      final clearsBefore = vault.clearCount;

      // Rusak database agar openDb (termasuk verifikasi cipher_version) gagal.
      await File(paths.databasePath).writeAsBytes('bukan database'.codeUnits);
      await expectLater(
        bootstrap.unlockWithDeviceVault(paths: paths),
        throwsA(isA<BootstrapAuthException>()),
      );

      expect(vault.clearCount, greaterThan(clearsBefore));
      expect(await vault.hasEntry(), isFalse);
      final returned = vault.lastReturnedDek;
      expect(returned, isNotNull);
      expect(returned!.every((byte) => byte == 0), isTrue);
    },
  );

  test(
    'ON/OFF Buka Cepat dengan kata sandi tidak mengubah auth_meta atau .enc',
    () async {
      final service = StoreBackupService(deviceVault: vault);
      final backup = await service.createBackup(
        session: setup.session,
        paths: paths,
      );
      final metaBefore = await File(paths.authMetaPath).readAsString();
      final encBefore = await File(backup.file.path).readAsBytes();

      await bootstrap.setFastUnlockWithPassword(
        paths: paths,
        password: 'password-uji-123',
        enabled: true,
      );
      expect(await vault.hasEntry(), isTrue);
      expect(vault.optedIn, isTrue);

      await bootstrap.setFastUnlockWithPassword(
        paths: paths,
        password: 'password-uji-123',
        enabled: false,
      );
      expect(await vault.hasEntry(), isFalse);
      expect(vault.optedIn, isFalse);
      expect(vault.dek, isNull);

      expect(await File(paths.authMetaPath).readAsString(), metaBefore);
      expect(await File(backup.file.path).readAsBytes(), encBefore);
    },
  );

  test('status invalid tidak menawarkan buka cepat', () {
    const status = DeviceVaultStatus(
      supported: true,
      optedIn: true,
      hasEntry: true,
      entryInvalid: true,
    );
    expect(status.canFastUnlock, isFalse);
  });

  test('kode alasan dari probe diteruskan ke status, tidak dibuang', () async {
    vault
      ..supported = false
      ..unavailableCode = DeviceVaultUnavailableCode.noEnrollment;

    final status = await bootstrap.deviceVaultStatus();

    expect(status.supported, isFalse);
    expect(status.canFastUnlock, isFalse);
    expect(status.unavailableCode, DeviceVaultUnavailableCode.noEnrollment);
  });

  test('kegagalan hasEntry memakai kode aman, bukan platform', () async {
    vault.optedIn = true;
    vault.hasEntryError = const DeviceVaultUnavailableException(
      'Penyimpanan aman perangkat tidak dapat diperiksa.',
      unavailableCode: DeviceVaultUnavailableCode.keystoreInvalidated,
    );

    final status = await bootstrap.deviceVaultStatus();

    expect(status.supported, isFalse);
    expect(
      status.unavailableCode,
      DeviceVaultUnavailableCode.keystoreInvalidated,
    );
  });

  test('galat tak dikenal tetap memakai kode unknown (bukan mentah)', () async {
    vault.optedIn = true;
    vault.hasEntryError = StateError('detail rahasia perangkat 488');

    final status = await bootstrap.deviceVaultStatus();

    expect(status.supported, isFalse);
    expect(status.unavailableCode, DeviceVaultUnavailableCode.unknown);
  });
}
