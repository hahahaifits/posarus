import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/kdf.dart';
import 'package:kasir_app/core/crypto/pin_service.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/core/utils/id_gen.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/diagnostic_log_service.dart';
import 'package:kasir_app/domain/services/staff_pin_service.dart';
import 'package:kasir_app/domain/services/store_settings_service.dart';
import 'package:kasir_app/features/settings/settings_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

class _FastPinService extends PinService {
  const _FastPinService();

  static const int _iterations = 20;

  @override
  Future<PinRecord> createPin(String pin) async {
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

  testWidgets('memuat profil toko, device_id, dan info sistem', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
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

    final nameField = tester.widget<TextField>(
      find.byKey(const Key('settings-store-name')),
    );
    expect(nameField.controller?.text, 'Warung Tes');
    expect(find.text('Profil Toko'), findsOneWidget);
    expect(find.text('Keamanan Admin'), findsOneWidget);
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
      "WHERE role = 'admin'",
      ['2026-12-20T12:00:00.000Z'],
    );
    await tester.tap(find.byTooltip('Muat ulang'));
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

  testWidgets('ekspor diagnostik tersanitasi tanpa data toko/rahasia', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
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

  testWidgets('info sistem menampilkan versi aplikasi 0.8.5-alpha', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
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
    expect(version.data, '0.8.5-alpha');
  });

  testWidgets('ganti kata sandi salah tampil ramah, yang benar berhasil', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(screen());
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
}
