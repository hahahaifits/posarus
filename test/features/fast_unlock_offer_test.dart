import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/fast_unlock_offer_store.dart';

import '_support.dart';

void main() {
  late Directory directory;
  late AppDataPaths paths;
  late FakeDeviceVault vault;
  late AppBootstrap bootstrap;
  late SetupResult setup;

  setUp(() async {
    directory = createTestDirectory('posarus_offer_state');
    paths = testPaths(directory);
    vault = FakeDeviceVault();
    bootstrap = AppBootstrap(deviceVault: vault);
    setup = await bootstrap.createStore(
      paths: paths,
      request: const SetupRequest(
        storeName: 'Warung Tawaran',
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

  test('tawaran #1 lewat, tawaran #2 muncul sekali di login lalu selesai', () async {
    final authMetaBefore = await File(paths.authMetaPath).readAsString();

    final first = await bootstrap.takeFastUnlockOffer(
      paths: paths,
      atSetup: true,
    );
    expect(first, isNotNull);
    expect(first!.stage, FastUnlockOfferStage.setup);
    await bootstrap.recordFastUnlockOfferChoice(
      paths: paths,
      offer: first,
      enabled: false,
    );
    expect(vault.optedIn, isFalse);

    // State bertahan setelah instance bootstrap baru (dan bukan di auth_meta).
    final reloaded = AppBootstrap(deviceVault: vault);
    expect(
      await reloaded.takeFastUnlockOffer(paths: paths, atSetup: true),
      isNull,
    );
    final second = await reloaded.takeFastUnlockOffer(
      paths: paths,
      atSetup: false,
    );
    expect(second, isNotNull);
    expect(second!.stage, FastUnlockOfferStage.login);
    await reloaded.recordFastUnlockOfferChoice(
      paths: paths,
      offer: second,
      enabled: false,
    );

    // Setelah memilih di #2, tidak pernah ditawarkan lagi.
    expect(
      await reloaded.takeFastUnlockOffer(paths: paths, atSetup: false),
      isNull,
    );
    expect(
      await reloaded.takeFastUnlockOffer(paths: paths, atSetup: true),
      isNull,
    );
    expect(vault.optedIn, isFalse);

    expect(await File(paths.authMetaPath).readAsString(), authMetaBefore);
    final offerFile = File(
      '${paths.directory.path}${Platform.pathSeparator}$kFastUnlockOfferFileName',
    );
    expect(await offerFile.exists(), isTrue);
    expect(offerFile.path, isNot(paths.authMetaPath));
    final stateJson = jsonDecode(await offerFile.readAsString()) as Map;
    expect(stateJson['offers_shown'], 2);
    expect(stateJson['done'], isTrue);
  });

  test('mengaktifkan di tawaran #1 langsung selesai permanen', () async {
    final first = await bootstrap.takeFastUnlockOffer(
      paths: paths,
      atSetup: true,
    );
    expect(first, isNotNull);
    await bootstrap.recordFastUnlockOfferChoice(
      paths: paths,
      offer: first!,
      enabled: true,
      session: setup.session,
    );
    expect(vault.optedIn, isTrue);
    expect(await vault.hasEntry(), isTrue);
    expect(vault.dek, isNotNull);

    // DEK langsung siap: login berikutnya tidak perlu satu kali kata sandi lagi.
    setup.session.lock();
    final outcome = await bootstrap.unlockWithDeviceVault(paths: paths);
    expect(outcome.session.isOpen, isTrue);
    outcome.session.lock();

    final reloaded = AppBootstrap(deviceVault: vault);
    expect(
      await reloaded.takeFastUnlockOffer(paths: paths, atSetup: true),
      isNull,
    );
    expect(
      await reloaded.takeFastUnlockOffer(paths: paths, atSetup: false),
      isNull,
    );
  });

  test('mengaktifkan di tawaran #2 selesai permanen', () async {
    final first = await bootstrap.takeFastUnlockOffer(
      paths: paths,
      atSetup: true,
    );
    await bootstrap.recordFastUnlockOfferChoice(
      paths: paths,
      offer: first!,
      enabled: false,
    );
    final second = await bootstrap.takeFastUnlockOffer(
      paths: paths,
      atSetup: false,
    );
    await bootstrap.recordFastUnlockOfferChoice(
      paths: paths,
      offer: second!,
      enabled: true,
      session: setup.session,
    );
    expect(vault.optedIn, isTrue);

    expect(
      await bootstrap.takeFastUnlockOffer(paths: paths, atSetup: false),
      isNull,
    );
  });

  test('perangkat tidak didukung: dilewati diam-diam tanpa dialog', () async {
    vault.supported = false;

    expect(
      await bootstrap.takeFastUnlockOffer(paths: paths, atSetup: true),
      isNull,
    );
    expect(
      await bootstrap.takeFastUnlockOffer(paths: paths, atSetup: false),
      isNull,
    );
    expect(vault.optedIn, isFalse);
  });

  test('tawaran login tidak muncul sebelum tawaran setup', () async {
    expect(
      await bootstrap.takeFastUnlockOffer(paths: paths, atSetup: false),
      isNull,
    );
  });

  test('berkas state rusak tidak membuat aplikasi gagal', () async {
    final offerFile = File(
      '${paths.directory.path}${Platform.pathSeparator}$kFastUnlockOfferFileName',
    );
    await offerFile.writeAsString('bukan json');

    final first = await bootstrap.takeFastUnlockOffer(
      paths: paths,
      atSetup: true,
    );
    expect(first, isNotNull);
    expect(first!.stage, FastUnlockOfferStage.setup);
  });

  test('mengaktifkan tanpa sesi terbuka ditolak tanpa menyimpan DEK', () async {
    final offer = await bootstrap.takeFastUnlockOffer(
      paths: paths,
      atSetup: true,
    );
    setup.session.lock();
    await expectLater(
      bootstrap.recordFastUnlockOfferChoice(
        paths: paths,
        offer: offer!,
        enabled: true,
      ),
      throwsA(isA<BootstrapStateException>()),
    );
    expect(vault.optedIn, isFalse);
    expect(vault.storeCount, 0);
    expect(await vault.hasEntry(), isFalse);
  });

  test(
    'reset Buka Cepat mematikan opt-in, menghapus entri, reset tawaran',
    () async {
      vault
        ..optedIn = false
        ..binding = 'd' * 64
        ..dek = Uint8List.fromList(List<int>.filled(32, 7));
      final offer = await bootstrap.takeFastUnlockOffer(
        paths: paths,
        atSetup: true,
      );
      await bootstrap.recordFastUnlockOfferChoice(
        paths: paths,
        offer: offer!,
        enabled: true,
        session: setup.session,
      );
      expect(vault.optedIn, isTrue);

      await bootstrap.resetDeviceVault(paths: paths);
      expect(vault.optedIn, isFalse);
      expect(await vault.hasEntry(), isFalse);
      expect(vault.dek, isNull);

      final again = await bootstrap.takeFastUnlockOffer(
        paths: paths,
        atSetup: true,
      );
      expect(again, isNotNull);
    },
  );
}
