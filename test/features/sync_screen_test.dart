import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/device_credential_guard.dart';
import 'package:kasir_app/domain/services/store_settings_service.dart';
import 'package:kasir_app/domain/sync/pairing.dart';
import 'package:kasir_app/features/sync/sync_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

void main() {
  late Directory directory;
  late AppDataPaths paths;
  late SetupResult setup;

  setUp(() async {
    directory = createTestDirectory('posarus_sync_screen');
    paths = testPaths(directory);
    setup = await fastSetup(paths);
    const t = '2026-12-22T00:00:00.000Z';
    setup.session.database.execute(
      'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
      'failed_attempts, locked_until, is_active, created_at, updated_at) '
      "VALUES ('st-ksr', 'Kasir Sore', 'cashier', 'h', 's', 0, NULL, 1, ?, ?)",
      [t, t],
    );
  });

  tearDown(() {
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    deleteTestDirectory(directory);
  });

  testWidgets('Sync Data menolak berkas undangan dengan galat + dialog', (
    WidgetTester tester,
  ) async {
    final warehouseId =
        setup.session.database
                .select('SELECT id FROM warehouses LIMIT 1')
                .first['id']
            as String;
    final invitation = await createPairingInvitation(
      setup.session.database,
      deviceCode: 'KSR9',
      allowedRole: 'cashier',
      warehouseId: warehouseId,
      pairingPin: '1357',
      staffId: 'st-ksr',
      pinService: const TestPinService(),
    );
    final staged = stageFakeBackupFile(
      directory,
      name: 'undangan.pair',
      bytes: invitation.fileBytes,
    );

    useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: SyncScreen(
          session: setup.session,
          paths: paths,
          packetPicker: FakeBackupFilePicker(staged: staged),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Sinkronisasi Data'), findsOneWidget);
    await tester.tap(find.byKey(const Key('sync-section-exchange')));
    await tester.pumpAndSettle();
    // Baca/hapus berkas sementara memakai IO nyata; jalankan alur impor di
    // zona async asli supaya Future IO benar-benar selesai.
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('sync-import-packet')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    expect(
      tester.widget<Text>(find.byKey(const Key('sync-error'))).data,
      allOf(contains('pairing'), contains('sudah terdaftar')),
    );
    expect(find.byKey(const Key('sync-pairing-file-dialog')), findsOneWidget);

    await tester.tap(find.text('Mengerti'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sync-pairing-file-dialog')), findsNothing);
  });

  testWidgets('Sync Data menampilkan batas sesi C&W dari Pengaturan', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: SyncScreen(session: setup.session, paths: paths),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('sync-section-session')), findsOneWidget);
    await tester.tap(find.byKey(const Key('sync-section-session')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('sync-session-card')), findsOneWidget);
    expect(find.textContaining('15 menit'), findsOneWidget);
    expect(find.byKey(const Key('sync-session-edit')), findsOneWidget);
  });

  testWidgets('Sync Data menyimpan batas sesi C&W', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    const settings = StoreSettingsService();
    await tester.pumpWidget(
      MaterialApp(
        home: SyncScreen(session: setup.session, paths: paths),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('sync-section-session')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sync-session-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('sync-session-minutes')), '30');
    await tester.tap(find.byKey(const Key('sync-session-save')));
    await tester.pumpAndSettle();

    expect(settings.readCwSessionTimeout(session: setup.session), 30);
  });

  testWidgets('Sync Data memutuskan perangkat setelah kredensial', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    final warehouseId =
        setup.session.database
                .select('SELECT id FROM warehouses LIMIT 1')
                .first['id']
            as String;
    const t = '2026-12-22T00:00:00.000Z';
    setup.session.database.execute(
      'INSERT INTO paired_devices (id, device_code, label, allowed_role, '
      'warehouse_id, sign_algo, sign_public_key, pairing_secret, paired_at, '
      'revoked_at, last_event_at, created_at, updated_at) '
      "VALUES ('dev-ksr', 'KSR1', 'Kasir', 'cashier', ?, 'ed25519', ?, ?, ?, "
      'NULL, NULL, ?, ?)',
      [warehouseId, 'a' * 64, 'a' * 64, t, t, t],
    );
    final guard = _FakeCredentialGuard();
    await tester.pumpWidget(
      MaterialApp(
        home: SyncScreen(
          session: setup.session,
          paths: paths,
          credentialGuard: guard,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('sync-section-devices')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sync-device-revoke-KSR1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pair-revoke-dialog')), findsOneWidget);

    await tester.tap(find.byKey(const Key('pair-revoke-confirm')));
    await tester.pumpAndSettle();

    expect(guard.calls, 1);
    expect(find.byKey(const Key('sync-device-revoked-KSR1')), findsOneWidget);
    expect(find.byKey(const Key('sync-device-revoke-KSR1')), findsNothing);
    expect(
      setup.session.database.select(
        'SELECT revoked_at FROM paired_devices WHERE id = ?',
        ['dev-ksr'],
      ).single['revoked_at'],
      isNotNull,
    );
  });
}

class _FakeCredentialGuard implements DeviceCredentialGuard {
  int calls = 0;

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<void> confirm() async {
    calls += 1;
  }
}
