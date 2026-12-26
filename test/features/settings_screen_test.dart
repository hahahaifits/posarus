import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/device_key_vault.dart';
import 'package:kasir_app/core/crypto/kdf.dart';
import 'package:kasir_app/core/crypto/pin_service.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/core/utils/id_gen.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/diagnostic_log_service.dart';
import 'package:kasir_app/domain/services/receipt_template.dart';
import 'package:kasir_app/domain/services/staff_directory_service.dart';
import 'package:kasir_app/domain/services/staff_pin_service.dart';
import 'package:kasir_app/domain/services/staff_roles.dart';
import 'package:kasir_app/domain/services/store_settings_service.dart';
import 'package:kasir_app/features/auth/fast_unlock_offer_dialog.dart';
import 'package:kasir_app/features/common/loading_texts.dart';
import 'package:kasir_app/features/settings/settings_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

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

/// Layanan uji yang menahan tiap tahap agar teks loading dapat diperiksa.
class _GatedPinSettingsService extends StoreSettingsService {
  _GatedPinSettingsService({
    required super.staffPinService,
    required super.diagnostics,
    required super.clock,
  });

  final Completer<void> verifyGate = Completer<void>();
  final Completer<void> saveGate = Completer<void>();

  @override
  Future<void> setAdminPin({
    required AppSession session,
    required AppDataPaths paths,
    required String pin,
    String? adminPassword,
    void Function(AdminPinSaveStage stage)? onStage,
  }) async {
    onStage?.call(AdminPinSaveStage.verifyingPassword);
    await verifyGate.future;
    onStage?.call(AdminPinSaveStage.savingPin);
    await saveGate.future;
  }
}

void main() {
  final fixedNow = DateTime.utc(2026, 12, 20, 10);
  late Directory directory;
  late Directory exportDirectory;
  late AppDataPaths paths;
  late SetupResult setup;
  late DiagnosticLogService diagnostics;
  late StoreSettingsService service;

  setUp(() async {
    directory = createTestDirectory('posarus_settings_screen');
    exportDirectory = Directory(
      '${directory.path}${Platform.pathSeparator}unduhan',
    );
    paths = testPaths(directory);
    setup = await fastSetup(paths);
    diagnostics = DiagnosticLogService(
      directory: paths.directory,
      clock: Clock.fixed(fixedNow),
      exportDirectory: exportDirectory,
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

  Widget screen() => MaterialApp(
    home: SettingsScreen(
      session: setup.session,
      paths: paths,
      service: service,
      diagnostics: diagnostics,
      clock: Clock.fixed(fixedNow),
    ),
  );

  Future<void> pumpUntilIo(
    WidgetTester tester,
    bool Function() condition, {
    int maxTries = 200,
  }) async {
    for (var attempt = 0; attempt < maxTries; attempt++) {
      if (condition()) {
        return;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  }

  /// Menuntaskan animasi rute tanpa pumpAndSettle.
  ///
  /// Indikator proses di halaman bisa terus beranimasi selama pemuatan, jadi
  /// pumpAndSettle tidak aman di sini; beberapa bingkai tetap cukup untuk
  /// menyelesaikan transisi dan pelepasan rute.
  Future<void> settleRoute(WidgetTester tester) async {
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Membuka salah satu sub-halaman Pengaturan.
  Future<void> openSection(WidgetTester tester, String name) async {
    final finder = find.byKey(Key('settings-section-$name'));
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await settleRoute(tester);
  }

  /// Kembali dari sub-halaman ke daftar kartu Pengaturan.
  Future<void> backToSections(WidgetTester tester) async {
    await tester.pageBack();
    await settleRoute(tester);
  }

  testWidgets('memuat profil toko, device_id, dan info sistem', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
    await pumpUntilIo(
      tester,
      () => find
          .byKey(const Key('settings-section-identity'))
          .evaluate()
          .isNotEmpty,
    );
    expect(find.text('Identitas & Struk'), findsOneWidget);
    expect(find.text('Keamanan & Akses'), findsOneWidget);

    await openSection(tester, 'identity');
    await pumpUntilIo(
      tester,
      () =>
          tester
              .widget<TextField>(find.byKey(const Key('settings-store-name')))
              .controller
              ?.text ==
          'Warung Tes',
    );
    expect(find.text('Profil Toko'), findsOneWidget);

    await backToSections(tester);
    await openSection(tester, 'security');
    expect(find.text('Keamanan Admin'), findsOneWidget);

    await backToSections(tester);
    await openSection(tester, 'diagnostics');
    await pumpUntilIo(tester, () {
      final found = find
          .byKey(const Key('settings-device-id'))
          .evaluate()
          .toList();
      if (found.isEmpty) {
        return false;
      }
      final widget = found.single.widget;
      return widget is Text && widget.data != 'Belum terbaca';
    });
    expect(find.textContaining('Folder data'), findsOneWidget);
    expect(find.textContaining('Folder cadangan'), findsOneWidget);

    final profile = await service.readProfile(
      session: setup.session,
      paths: paths,
    );
    expect(isUuidV7(profile.deviceId), isTrue);
    final deviceId = tester.widget<Text>(
      find.byKey(const Key('settings-device-id')),
    );
    expect(deviceId.data, profile.deviceId);
  });

  testWidgets('menyimpan nama/zona waktu dan langsung memperbarui sesi', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
    await openSection(tester, 'identity');
    await pumpUntilIo(
      tester,
      () => find.byKey(const Key('settings-save-store')).evaluate().isNotEmpty,
    );

    await tester.enterText(
      find.byKey(const Key('settings-store-name')),
      'Toko Baru',
    );
    await tester.tap(find.byKey(const Key('settings-save-store')));
    await pumpUntilIo(
      tester,
      () =>
          setup.session.storeName == 'Toko Baru' &&
          find.text('Profil toko sudah disimpan.').evaluate().isNotEmpty,
    );

    expect(setup.session.storeName, 'Toko Baru');
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('settings-store-name')))
          .controller
          ?.text,
      'Toko Baru',
    );
    expect(find.text('Profil toko sudah disimpan.'), findsOneWidget);
  });

  testWidgets('identitas struk menormalkan nomor HP dan menolak input salah', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
    await openSection(tester, 'identity');
    await pumpUntilIo(
      tester,
      () =>
          find.byKey(const Key('settings-save-receipt')).evaluate().isNotEmpty,
    );

    await tester.enterText(
      find.byKey(const Key('settings-store-phone')),
      '0812-3456-7890',
    );
    await tester.enterText(
      find.byKey(const Key('settings-receipt-footer')),
      'Terima kasih sudah berbelanja.',
    );
    await tester.tap(find.byKey(const Key('settings-save-receipt')));
    await pumpUntilIo(
      tester,
      () =>
          setup.session.isOpen &&
          find.text('Identitas struk sudah disimpan.').evaluate().isNotEmpty,
    );

    expect(
      tester
          .widget<TextField>(find.byKey(const Key('settings-store-phone')))
          .controller
          ?.text,
      '6281234567890',
    );
    final profile = await service.readProfile(
      session: setup.session,
      paths: paths,
    );
    expect(profile.storePhone, '6281234567890');
    expect(profile.receiptFooter, 'Terima kasih sudah berbelanja.');

    await tester.enterText(
      find.byKey(const Key('settings-store-phone')),
      '12345',
    );
    await tester.tap(find.byKey(const Key('settings-save-receipt')));
    await pumpUntilIo(
      tester,
      () => find
          .textContaining('Nomor HP toko harus diawali')
          .evaluate()
          .isNotEmpty,
    );
    expect(find.textContaining('Nomor HP toko harus diawali'), findsOneWidget);

    final unchanged = await service.readProfile(
      session: setup.session,
      paths: paths,
    );
    expect(unchanged.storePhone, '6281234567890');
  });

  testWidgets('atur PIN lalu buka kunci lewat tombol pengaturan', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
    await openSection(tester, 'security');
    await pumpUntilIo(
      tester,
      () => find.textContaining('PIN belum diatur.').evaluate().isNotEmpty,
    );
    expect(find.textContaining('PIN belum diatur.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('settings-pin')), '1234');
    await tester.tap(find.byKey(const Key('settings-save-pin')));
    await pumpUntilIo(
      tester,
      () => find.textContaining('PIN sudah diatur.').evaluate().isNotEmpty,
    );
    expect(find.textContaining('PIN sudah diatur.'), findsOneWidget);

    setup.session.database.execute(
      "UPDATE staff_users SET failed_attempts = 4, locked_until = ? "
      "WHERE role = 'owner'",
      ['2026-12-20T12:00:00.000Z'],
    );
    await backToSections(tester);
    await tester.tap(find.byTooltip('Muat ulang'));
    await openSection(tester, 'security');
    await pumpUntilIo(
      tester,
      () => find.textContaining('Terkunci sampai').evaluate().isNotEmpty,
    );
    expect(find.textContaining('Terkunci sampai'), findsOneWidget);

    await tester.tap(find.byKey(const Key('settings-unlock-pin')));
    await pumpUntilIo(
      tester,
      () => find.textContaining('Tidak terkunci.').evaluate().isNotEmpty,
    );
    expect(find.textContaining('Tidak terkunci.'), findsOneWidget);
    expect(find.textContaining('Percobaan gagal: 0.'), findsOneWidget);
  });

  testWidgets('isian PIN baru tidak auto-submit walau 6 digit', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
    await openSection(tester, 'security');
    await pumpUntilIo(
      tester,
      () => find.textContaining('PIN belum diatur.').evaluate().isNotEmpty,
    );

    await tester.enterText(find.byKey(const Key('settings-pin')), '123456');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));

    expect(find.textContaining('PIN sudah diatur.'), findsNothing);
    final status = await service.readAdminPinStatus(session: setup.session);
    expect(status.hasPin, isFalse);
  });

  testWidgets('ganti PIN wajib kata sandi admin; salah tidak mengubah PIN', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.runAsync(
      () => service.setAdminPin(
        session: setup.session,
        paths: paths,
        pin: '1234',
      ),
    );
    await tester.pumpWidget(screen());
    await openSection(tester, 'security');
    await pumpUntilIo(
      tester,
      () => find.textContaining('PIN sudah diatur.').evaluate().isNotEmpty,
    );

    await tester.enterText(find.byKey(const Key('settings-pin')), '5678');
    await tester.tap(find.byKey(const Key('settings-save-pin')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('settings-pin-password-dialog')),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const Key('settings-pin-password')),
      'kata-sandi-salah',
    );
    await tester.tap(find.byKey(const Key('settings-pin-password-submit')));
    await pumpUntilIo(
      tester,
      () => find
          .byKey(const Key('settings-pin-password-error'))
          .evaluate()
          .isNotEmpty,
    );
    final pinErrorFinder = find.byKey(const Key('settings-pin-password-error'));
    expect(pinErrorFinder, findsOneWidget);
    expect(
      tester.widget<Text>(pinErrorFinder).data,
      contains('Kata sandi admin salah'),
    );
    expect(
      find.byKey(const Key('settings-pin-password-dialog')),
      findsOneWidget,
    );
    final unchanged = await tester.runAsync(
      () => service.verifyAdminPin(session: setup.session, pin: '1234'),
    );
    expect(unchanged?.isVerified, isTrue);

    await tester.enterText(
      find.byKey(const Key('settings-pin-password')),
      'password-uji-123',
    );
    await tester.tap(find.byKey(const Key('settings-pin-password-submit')));
    await pumpUntilIo(
      tester,
      () => find
          .byKey(const Key('settings-pin-password-dialog'))
          .evaluate()
          .isEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings-pin-password-dialog')), findsNothing);

    final changed = await tester.runAsync(
      () => service.verifyAdminPin(session: setup.session, pin: '5678'),
    );
    expect(changed?.isVerified, isTrue);
  });

  testWidgets('dialog ganti PIN menampilkan teks loading tiap tahap', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.runAsync(
      () => service.setAdminPin(
        session: setup.session,
        paths: paths,
        pin: '1234',
      ),
    );
    final gated = _GatedPinSettingsService(
      staffPinService: const StaffPinService(pinService: _FastPinService()),
      diagnostics: diagnostics,
      clock: Clock.fixed(fixedNow),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          session: setup.session,
          paths: paths,
          service: gated,
          diagnostics: diagnostics,
          clock: Clock.fixed(fixedNow),
        ),
      ),
    );
    await openSection(tester, 'security');
    await pumpUntilIo(
      tester,
      () => find.textContaining('PIN sudah diatur.').evaluate().isNotEmpty,
    );

    await tester.enterText(find.byKey(const Key('settings-pin')), '5678');
    await tester.tap(find.byKey(const Key('settings-save-pin')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('settings-pin-password')),
      'password-uji-123',
    );
    await tester.tap(find.byKey(const Key('settings-pin-password-submit')));
    await tester.pump();

    expect(find.text(kVerifyPasswordText), findsOneWidget);
    expect(find.text(kSavePinText), findsNothing);

    gated.verifyGate.complete();
    await tester.pump();
    await tester.pump();

    expect(find.text(kVerifyPasswordText), findsNothing);
    expect(find.text(kSavePinText), findsOneWidget);

    gated.saveGate.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings-pin-password-dialog')), findsNothing);
  });

  testWidgets('ekspor diagnostik tersanitasi tanpa data toko/rahasia', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
    await openSection(tester, 'diagnostics');
    await pumpUntilIo(
      tester,
      () => find
          .byKey(const Key('settings-export-diagnostics'))
          .evaluate()
          .isNotEmpty,
    );

    final profile = await service.readProfile(
      session: setup.session,
      paths: paths,
    );
    await tester.tap(find.byKey(const Key('settings-export-diagnostics')));
    await pumpUntilIo(
      tester,
      () => find.byKey(const Key('settings-export-path')).evaluate().isNotEmpty,
    );

    final files = exportDirectory
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.json'))
        .toList();
    expect(files, isNotEmpty);
    final content = files.last.readAsStringSync();
    expect(content, contains('posarus.diagnostic.export'));
    expect(content, contains(profile.deviceId));
    expect(content, isNot(contains('Warung Tes')));
    expect(content, isNot(contains('password-uji-123')));
    expect(content, isNot(contains('auth_meta')));

    // Path yang tampil persis sama dengan berkas yang benar-benar ditulis.
    final shownPath = tester.widget<SelectableText>(
      find.byKey(const Key('settings-export-path')),
    );
    expect(shownPath.data, files.last.path);

    final clipboardCalls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardCalls.add(call);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.tap(find.byKey(const Key('settings-copy-export-path')));
    await pumpUntilIo(
      tester,
      () => find.text('Path disalin ke papan klip.').evaluate().isNotEmpty,
    );

    expect(find.text('Path disalin ke papan klip.'), findsOneWidget);
    expect(clipboardCalls.single.arguments['text'], files.last.path);
  });

  testWidgets('info sistem menampilkan versi aplikasi 1.4.1', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
    await openSection(tester, 'diagnostics');
    await pumpUntilIo(
      tester,
      () => find.byKey(const Key('settings-app-version')).evaluate().isNotEmpty,
    );

    final version = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const Key('settings-app-version')),
        matching: find.text(kAppVersion),
      ),
    );
    expect(version.data, '1.4.1');
  });

  testWidgets('info sistem menampilkan sidik jari kunci tanda tangan O&A', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    const fingerprint = '1a2b-3c4d-5e6f-7a8b-9c0d-1e2f-3a4b-5c6d';
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          session: setup.session,
          paths: paths,
          service: service,
          diagnostics: diagnostics,
          clock: Clock.fixed(fixedNow),
          loadOwnerSigningFingerprint: () async => fingerprint,
        ),
      ),
    );
    await openSection(tester, 'diagnostics');
    await pumpUntilIo(
      tester,
      () =>
          find.byKey(const Key('settings-owner-fingerprint')).evaluate().isNotEmpty,
    );

    expect(
      find.descendant(
        of: find.byKey(const Key('settings-owner-fingerprint')),
        matching: find.text(fingerprint),
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('setiap perangkat C&W perlu dipasangkan ulang'),
      findsOneWidget,
    );
  });

  testWidgets('sidik jari O&A belum dibuat ditampilkan jujur', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          session: setup.session,
          paths: paths,
          service: service,
          diagnostics: diagnostics,
          clock: Clock.fixed(fixedNow),
          loadOwnerSigningFingerprint: () async => null,
        ),
      ),
    );
    await openSection(tester, 'diagnostics');
    await pumpUntilIo(
      tester,
      () =>
          find.byKey(const Key('settings-owner-fingerprint')).evaluate().isNotEmpty,
    );

    expect(
      find.descendant(
        of: find.byKey(const Key('settings-owner-fingerprint')),
        matching: find.text('Belum dibuat'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('ganti kata sandi salah tampil ramah, yang benar berhasil', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
    await openSection(tester, 'security');
    await pumpUntilIo(
      tester,
      () => find
          .byKey(const Key('settings-change-password'))
          .evaluate()
          .isNotEmpty,
    );

    await tester.tap(find.byKey(const Key('settings-change-password')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('settings-old-password')),
      'salah-sekali',
    );
    await tester.enterText(
      find.byKey(const Key('settings-new-password')),
      'password-baru-456',
    );
    await tester.enterText(
      find.byKey(const Key('settings-confirm-password')),
      'password-baru-456',
    );
    await tester.tap(find.byKey(const Key('settings-password-submit')));
    await pumpUntilIo(
      tester,
      () => find.textContaining('Kata sandi lama salah').evaluate().isNotEmpty,
    );
    expect(find.textContaining('Kata sandi lama salah'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('settings-old-password')),
      'password-uji-123',
    );
    await tester.tap(find.byKey(const Key('settings-password-submit')));
    await pumpUntilIo(
      tester,
      () => find.text('Kata sandi admin sudah diganti.').evaluate().isNotEmpty,
    );
    expect(find.text('Kata sandi admin sudah diganti.'), findsOneWidget);

    setup.session.lock();
    final reopened = await tester.runAsync(
      () => const AppBootstrap().unlockWithPassword(
        paths: paths,
        password: 'password-baru-456',
      ),
    );
    expect(reopened, isNotNull);
    expect(reopened!.storeName, 'Warung Tes');
    reopened.lock();
  });

  testWidgets(
    'kartu Buka Cepat: mematikan menghapus entri, tanpa tombol atur ulang',
    (WidgetTester tester) async {
      useTallViewport(tester);
      final vault = FakeDeviceVault()
        ..optedIn = true
        ..binding = 'a' * 64
        ..dek = Uint8List.fromList(List<int>.filled(32, 9));
      final bootstrap = AppBootstrap(deviceVault: vault);

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            session: setup.session,
            paths: paths,
            service: service,
            diagnostics: diagnostics,
            clock: Clock.fixed(fixedNow),
            loadDeviceVaultStatus: bootstrap.deviceVaultStatus,
            onSetDeviceVaultEnabled: (enabled, password) =>
                bootstrap.setFastUnlockWithPassword(
                  paths: paths,
                  password: password,
                  enabled: enabled,
                ),
          ),
        ),
      );
      await openSection(tester, 'security');
      await pumpUntilIo(
        tester,
        () => find
            .byKey(const Key('settings-fast-unlock-toggle'))
            .evaluate()
            .isNotEmpty,
      );
      await pumpUntilIo(
        tester,
        () => find
            .textContaining('Kunci harian tersimpan di perangkat ini saja.')
            .evaluate()
            .isNotEmpty,
      );

      expect(find.text(kFastUnlockLimitationText), findsOneWidget);
      final toggleFinder = find.byKey(const Key('settings-fast-unlock-toggle'));
      await tester.ensureVisible(toggleFinder);
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('settings-fast-unlock-password-dialog')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('settings-fast-unlock-password-loading')),
        findsNothing,
      );
      await tester.enterText(
        find.byKey(const Key('settings-fast-unlock-password')),
        'password-uji-123',
      );
      await tester.tap(
        find.byKey(const Key('settings-fast-unlock-password-submit')),
      );
      await pumpUntilIo(tester, () => vault.dek == null);
      await tester.pump();

      expect(vault.clearCount, greaterThan(0));
      expect(vault.optedIn, isFalse);
      expect(vault.dek, isNull);
      expect(await vault.hasEntry(), isFalse);
      expect(
        find.textContaining('Buka Cepat dimatikan dan kunci harian'),
        findsOneWidget,
      );

      // Penonaktifan hanya lewat toggle berkonfirmasi kata sandi; tombol
      // "Atur Ulang Buka Cepat" manual beserta dialognya sudah dihapus.
      expect(find.byKey(const Key('settings-fast-unlock-reset')), findsNothing);
      expect(
        find.byKey(const Key('settings-fast-unlock-reset-dialog')),
        findsNothing,
      );
      expect(find.text('Atur Ulang Buka Cepat'), findsNothing);
    },
  );

  testWidgets('Buka Cepat Android belum siap: teks jujur + baris kode alasan', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    final vault = FakeDeviceVault(supported: false)
      ..unavailableCode = DeviceVaultUnavailableCode.noDeviceLock;
    final bootstrap = AppBootstrap(deviceVault: vault);

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          session: setup.session,
          paths: paths,
          service: service,
          diagnostics: diagnostics,
          clock: Clock.fixed(fixedNow),
          loadDeviceVaultStatus: bootstrap.deviceVaultStatus,
        ),
      ),
    );
    await openSection(tester, 'security');
    await pumpUntilIo(
      tester,
      () => find
          .byKey(const Key('settings-fast-unlock-code'))
          .evaluate()
          .isNotEmpty,
    );

    expect(find.textContaining('belum punya kunci layar'), findsOneWidget);
    expect(find.text('Kode: no_device_lock'), findsOneWidget);
    expect(find.textContaining('Hanya tersedia di Android'), findsNothing);
    final toggle = tester.widget<SwitchListTile>(
      find.byKey(const Key('settings-fast-unlock-toggle')),
    );
    expect(toggle.onChanged, isNull);
  });

  testWidgets(
    'Buka Cepat galat acak hanya menampilkan kode unknown tanpa pesan mentah',
    (WidgetTester tester) async {
      useTallViewport(tester);
      final vault = FakeDeviceVault(supported: false)
        ..unavailableCode = 'pesan rahasia perangkat 488';
      final bootstrap = AppBootstrap(deviceVault: vault);

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            session: setup.session,
            paths: paths,
            service: service,
            diagnostics: diagnostics,
            clock: Clock.fixed(fixedNow),
            loadDeviceVaultStatus: bootstrap.deviceVaultStatus,
          ),
        ),
      );
      await openSection(tester, 'security');
      await pumpUntilIo(
        tester,
        () => find
            .byKey(const Key('settings-fast-unlock-code'))
            .evaluate()
            .isNotEmpty,
      );

      expect(find.text('Kode: unknown'), findsOneWidget);
      expect(find.textContaining('pesan rahasia'), findsNothing);
      expect(find.textContaining('488'), findsNothing);
      expect(
        find.textContaining('Buka Cepat (biometrik) belum tersedia'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Buka Cepat desktop tetap "Hanya tersedia di Android" tanpa baris kode',
    (WidgetTester tester) async {
      useTallViewport(tester);
      // Vault asli: platform host (Windows) melaporkan kode `platform`.
      final bootstrap = AppBootstrap();

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            session: setup.session,
            paths: paths,
            service: service,
            diagnostics: diagnostics,
            clock: Clock.fixed(fixedNow),
            loadDeviceVaultStatus: bootstrap.deviceVaultStatus,
          ),
        ),
      );
      await openSection(tester, 'security');
      await pumpUntilIo(
        tester,
        () => find
            .textContaining('Hanya tersedia di Android')
            .evaluate()
            .isNotEmpty,
      );

      expect(find.textContaining('Hanya tersedia di Android'), findsOneWidget);
      expect(find.byKey(const Key('settings-fast-unlock-code')), findsNothing);
    },
  );

  testWidgets(
    'Buka Cepat ON: batal dialog dan kata sandi salah tidak mengubah state',
    (WidgetTester tester) async {
      useTallViewport(tester);
      final vault = FakeDeviceVault();
      final bootstrap = AppBootstrap(deviceVault: vault);

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            session: setup.session,
            paths: paths,
            service: service,
            diagnostics: diagnostics,
            clock: Clock.fixed(fixedNow),
            loadDeviceVaultStatus: bootstrap.deviceVaultStatus,
            onSetDeviceVaultEnabled: (enabled, password) =>
                bootstrap.setFastUnlockWithPassword(
                  paths: paths,
                  password: password,
                  enabled: enabled,
                ),
          ),
        ),
      );
      final toggleFinder = find.byKey(const Key('settings-fast-unlock-toggle'));
      await openSection(tester, 'security');
      await pumpUntilIo(tester, () => toggleFinder.evaluate().isNotEmpty);
      await pumpUntilIo(
        tester,
        () => tester.widget<SwitchListTile>(toggleFinder).onChanged != null,
      );

      // Batal lewat tombol dialog: toggle, opt-in, dan vault tidak berubah.
      await tester.ensureVisible(toggleFinder);
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('settings-fast-unlock-password-cancel')),
      );
      await tester.pumpAndSettle();
      expect(vault.storeCount, 0);
      expect(vault.optedIn, isFalse);
      expect(tester.widget<SwitchListTile>(toggleFinder).value, isFalse);

      // Kata sandi salah: pesan ramah, dialog tetap terbuka untuk mencoba lagi.
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('settings-fast-unlock-password')),
        'kata-sandi-salah',
      );
      await tester.tap(
        find.byKey(const Key('settings-fast-unlock-password-submit')),
      );
      await pumpUntilIo(
        tester,
        () => find
            .byKey(const Key('settings-fast-unlock-password-error'))
            .evaluate()
            .isNotEmpty,
      );
      expect(find.textContaining('Kata sandi admin salah'), findsOneWidget);
      expect(
        find.byKey(const Key('settings-fast-unlock-password-dialog')),
        findsOneWidget,
      );
      expect(vault.storeCount, 0);
      expect(vault.optedIn, isFalse);
      expect(vault.binding, isNull);
    },
  );

  testWidgets(
    'Buka Cepat ON: kata sandi benar langsung siap untuk login berikutnya',
    (WidgetTester tester) async {
      useTallViewport(tester);
      final vault = FakeDeviceVault();
      final bootstrap = AppBootstrap(deviceVault: vault);

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            session: setup.session,
            paths: paths,
            service: service,
            diagnostics: diagnostics,
            clock: Clock.fixed(fixedNow),
            loadDeviceVaultStatus: bootstrap.deviceVaultStatus,
            onSetDeviceVaultEnabled: (enabled, password) =>
                bootstrap.setFastUnlockWithPassword(
                  paths: paths,
                  password: password,
                  enabled: enabled,
                ),
          ),
        ),
      );
      final toggleFinder = find.byKey(const Key('settings-fast-unlock-toggle'));
      await openSection(tester, 'security');
      await pumpUntilIo(tester, () => toggleFinder.evaluate().isNotEmpty);
      await pumpUntilIo(
        tester,
        () => tester.widget<SwitchListTile>(toggleFinder).onChanged != null,
      );

      await tester.ensureVisible(toggleFinder);
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();
      // Indikator loading berbahasa Indonesia muncul selama PBKDF2.
      await tester.enterText(
        find.byKey(const Key('settings-fast-unlock-password')),
        'password-uji-123',
      );
      await tester.tap(
        find.byKey(const Key('settings-fast-unlock-password-submit')),
      );
      await tester.pump();
      expect(
        find.byKey(const Key('settings-fast-unlock-password-loading')),
        findsOneWidget,
      );
      await pumpUntilIo(tester, () => vault.binding != null);
      await pumpUntilIo(tester, () => vault.optedIn);

      expect(vault.storeCount, 1);
      expect(await vault.hasEntry(), isTrue);
      await pumpUntilIo(
        tester,
        () => find
            .textContaining('Buka Cepat diaktifkan. Kunci harian')
            .evaluate()
            .isNotEmpty,
      );
      expect(
        find.textContaining('Buka Cepat diaktifkan. Kunci harian'),
        findsOneWidget,
      );

      // Tanpa login kata sandi tambahan, buka cepat langsung membuka sesi.
      setup.session.lock();
      final outcome = await tester.runAsync(
        () => bootstrap.unlockWithDeviceVault(paths: paths),
      );
      expect(outcome, isNotNull);
      expect(outcome!.session.isOpen, isTrue);
      outcome.session.lock();
    },
  );

  testWidgets(
    'Admin: tanpa Ganti Kata Sandi/Kelola Staf, tetap Profil/PIN/Buka Cepat',
    (WidgetTester tester) async {
      useTallViewport(tester);
      final admin = await StaffDirectoryService(
        session: setup.session,
        staffPinService: const StaffPinService(pinService: TestPinService()),
      ).createStaff(name: 'Rina', role: StaffRole.admin, pin: '1234');
      setup.session.activateStaff(staffId: admin.id);
      final vault = FakeDeviceVault();
      final bootstrap = AppBootstrap(deviceVault: vault);

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            session: setup.session,
            paths: paths,
            service: service,
            diagnostics: diagnostics,
            clock: Clock.fixed(fixedNow),
            loadDeviceVaultStatus: bootstrap.deviceVaultStatus,
            onSetDeviceVaultEnabled: (enabled, password) async {},
          ),
        ),
      );
      await pumpUntilIo(
        tester,
        () => find
            .byKey(const Key('settings-section-security'))
            .evaluate()
            .isNotEmpty,
      );
      expect(
        find.byKey(const Key('settings-section-identity')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('settings-section-security')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('settings-section-staff')), findsNothing);
      expect(find.text('Kelola Staf'), findsNothing);

      await openSection(tester, 'security');
      await pumpUntilIo(
        tester,
        () =>
            find.byKey(const Key('settings-pin-status')).evaluate().isNotEmpty,
      );
      expect(find.byKey(const Key('settings-change-password')), findsNothing);
      expect(find.byKey(const Key('settings-manage-staff')), findsNothing);
      expect(find.text('Ganti Kata Sandi Admin'), findsNothing);
      expect(find.byKey(const Key('settings-pin')), findsOneWidget);
      expect(find.text('PIN Saya'), findsOneWidget);
      expect(
        find.byKey(const Key('settings-fast-unlock-toggle')),
        findsOneWidget,
      );

      await backToSections(tester);
      await openSection(tester, 'identity');
      expect(find.byKey(const Key('settings-store-name')), findsOneWidget);
      expect(find.byKey(const Key('settings-save-receipt')), findsOneWidget);

      await backToSections(tester);
      await openSection(tester, 'diagnostics');
      expect(
        find.byKey(const Key('settings-export-diagnostics')),
        findsOneWidget,
      );
    },
  );

  testWidgets('Pemilik melihat pintu masuk Kelola Staf', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
    await openSection(tester, 'staff');
    await pumpUntilIo(
      tester,
      () =>
          find.byKey(const Key('settings-manage-staff')).evaluate().isNotEmpty,
    );

    expect(find.byKey(const Key('settings-manage-staff')), findsOneWidget);
    expect(find.text('Kelola Staf'), findsWidgets);

    await backToSections(tester);
    await openSection(tester, 'security');
    await pumpUntilIo(
      tester,
      () => find.byKey(const Key('settings-pin-status')).evaluate().isNotEmpty,
    );
    expect(find.byKey(const Key('settings-change-password')), findsOneWidget);
  });

  testWidgets('kustomisasi struk menyimpan warna, judul, dan urutan baris', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
    await openSection(tester, 'identity');
    await pumpUntilIo(
      tester,
      () => find
          .byKey(const Key('settings-save-receipt-style'))
          .evaluate()
          .isNotEmpty,
    );

    await tester.enterText(
      find.byKey(const Key('settings-receipt-title')),
      'NOTA WARUNG',
    );
    final green = find.byKey(const Key('settings-receipt-accent-2e7d32'));
    await tester.ensureVisible(green);
    await tester.tap(green);
    await tester.pump();

    final cashierFirst = find.text('Kasir lalu no. struk');
    await tester.ensureVisible(cashierFirst);
    await tester.tap(cashierFirst);
    await tester.pump();

    final removeAddress = find.byKey(
      const Key('settings-header-remove-store_address'),
    );
    await tester.ensureVisible(removeAddress);
    await tester.tap(removeAddress);
    await tester.pump();

    final addFooterPhone = find.byKey(
      const Key('settings-footer-add-store_phone'),
    );
    await tester.ensureVisible(addFooterPhone);
    await tester.tap(addFooterPhone);
    await tester.pump();

    final save = find.byKey(const Key('settings-save-receipt-style'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await pumpUntilIo(
      tester,
      () =>
          find.text('Kustomisasi struk sudah disimpan.').evaluate().isNotEmpty,
    );

    final profile = await service.readProfile(
      session: setup.session,
      paths: paths,
    );
    expect(profile.receiptTemplate.title, 'NOTA WARUNG');
    expect(profile.receiptTemplate.accentColor, 0xFF2E7D32);
    expect(profile.receiptTemplate.metaOrder, ReceiptMetaOrder.cashierFirst);
    expect(profile.receiptTemplate.headerFields, [
      ReceiptHeaderField.storeName,
      ReceiptHeaderField.storePhone,
      ReceiptHeaderField.transactionDate,
    ]);
    expect(profile.receiptTemplate.footerFields, [
      ReceiptFooterField.note,
      ReceiptFooterField.storePhone,
    ]);
    expect(setup.session.receiptTemplate.title, 'NOTA WARUNG');
    expect(setup.session.receiptTemplate.accentColor, 0xFF2E7D32);
  });

  testWidgets('perubahan kustomisasi struk langsung terlihat di kartu', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
    await openSection(tester, 'identity');
    await pumpUntilIo(
      tester,
      () => find
          .byKey(const Key('settings-save-receipt-style'))
          .evaluate()
          .isNotEmpty,
    );

    expect(find.byKey(const Key('settings-receipt-dirty')), findsNothing);

    final advanced = find.text('Tampilan lanjutan (opsional)');
    await tester.ensureVisible(advanced);
    await tester.tap(advanced);
    await tester.pumpAndSettle();

    final alignment = find.byKey(const Key('settings-receipt-alignment'));
    await tester.ensureVisible(alignment);
    await tester.tap(
      find.descendant(of: alignment, matching: find.text('Tengah')),
    );
    await tester.pump();

    final button = tester.widget<SegmentedButton<ReceiptAlignment>>(
      alignment,
    );
    expect(button.selected, {ReceiptAlignment.center});
    expect(find.byKey(const Key('settings-receipt-dirty')), findsOneWidget);

    final bold = find.byKey(const Key('settings-receipt-bold'));
    await tester.ensureVisible(bold);
    await tester.tap(bold);
    await tester.pump();

    final toggle = tester.widget<SwitchListTile>(bold);
    expect(toggle.value, isTrue);
  });

  testWidgets('kustomisasi struk menolak judul kosong', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
    await openSection(tester, 'identity');
    await pumpUntilIo(
      tester,
      () => find
          .byKey(const Key('settings-save-receipt-style'))
          .evaluate()
          .isNotEmpty,
    );

    await tester.enterText(
      find.byKey(const Key('settings-receipt-title')),
      '   ',
    );
    final save = find.byKey(const Key('settings-save-receipt-style'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await pumpUntilIo(
      tester,
      () => find
          .textContaining('Judul struk tidak boleh kosong')
          .evaluate()
          .isNotEmpty,
    );

    expect(find.textContaining('Judul struk tidak boleh kosong'), findsWidgets);
    final profile = await service.readProfile(
      session: setup.session,
      paths: paths,
    );
    expect(profile.receiptTemplate.title, kReceiptDefaultTitle);
  });

  testWidgets('pratinjau struk memakai template yang sedang diatur', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          session: setup.session,
          paths: paths,
          service: service,
          diagnostics: diagnostics,
          clock: Clock.fixed(fixedNow),
          receiptImageRenderer: (_) async => base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8'
            'z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
          ),
        ),
      ),
    );
    await openSection(tester, 'identity');
    await pumpUntilIo(
      tester,
      () => find
          .byKey(const Key('settings-receipt-preview'))
          .evaluate()
          .isNotEmpty,
    );

    final preview = find.byKey(const Key('settings-receipt-preview'));
    await tester.ensureVisible(preview);
    await tester.tap(preview);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('receipt-preview-dialog')), findsOneWidget);
    expect(find.byKey(const Key('receipt-preview-png')), findsOneWidget);

    await tester.tap(find.byKey(const Key('receipt-preview-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('receipt-preview-dialog')), findsNothing);
  });

  testWidgets('kasir tidak melihat bagian kustomisasi struk', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    final cashier = await StaffDirectoryService(
      session: setup.session,
      staffPinService: const StaffPinService(pinService: TestPinService()),
    ).createStaff(name: 'Siti', role: StaffRole.cashier, pin: '1234');
    setup.session.activateStaff(staffId: cashier.id);

    await tester.pumpWidget(screen());
    await pumpUntilIo(
      tester,
      () => find.byKey(const Key('settings-denied')).evaluate().isNotEmpty,
    );

    expect(find.text('Kustomisasi Struk'), findsNothing);
    expect(find.byKey(const Key('settings-save-receipt-style')), findsNothing);
    expect(find.byKey(const Key('settings-save-receipt')), findsNothing);
  });
}
