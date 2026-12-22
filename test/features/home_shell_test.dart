import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/fast_unlock_offer_store.dart';
import 'package:kasir_app/features/auth/fast_unlock_offer_dialog.dart';
import 'package:kasir_app/features/auth/home_shell.dart';
import 'package:kasir_app/features/backup/backup_screen.dart';
import 'package:kasir_app/features/reports/reports_screen.dart';
import 'package:kasir_app/features/settings/settings_screen.dart';
import 'package:kasir_app/features/stock/stock_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

Future<void> _noopChangePassword(
  String oldPassword,
  String newPassword,
) async {}

Widget _shell(SetupResult setup, AppDataPaths paths) => MaterialApp(
  home: HomeShell(
    session: setup.session,
    paths: paths,
    onLock: () {},
    onChangePassword: _noopChangePassword,
    onRestoreComplete: () {},
  ),
);

void main() {
  late Directory directory;
  late AppDataPaths paths;
  late SetupResult setup;

  setUp(() async {
    directory = createTestDirectory('posarus_home_shell');
    paths = testPaths(directory);
    setup = await fastSetup(paths);
  });

  tearDown(() {
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    deleteTestDirectory(directory);
  });

  testWidgets('menu Stok & Gudang membuka layar stok', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(_shell(setup, paths));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Stok & Gudang'));
    await tester.pumpAndSettle();

    expect(find.byType(StockScreen), findsOneWidget);
    expect(find.text('Riwayat'), findsOneWidget);
  });

  testWidgets('menu Laporan membuka layar laporan', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(_shell(setup, paths));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Laporan'));
    await tester.pumpAndSettle();

    expect(find.byType(ReportsScreen), findsOneWidget);
    expect(find.text('Ringkasan penjualan'), findsOneWidget);
  });

  testWidgets('menu Backup membuka layar cadangan', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(_shell(setup, paths));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Cadangan / Backup'));
    await tester.pumpAndSettle();
    await pumpUntil(
      tester,
      () => find.byType(BackupScreen).evaluate().isNotEmpty,
    );

    expect(find.byType(BackupScreen), findsOneWidget);
    expect(find.text('Cadangan Terakhir'), findsOneWidget);
    expect(find.text('Buat Cadangan Sekarang'), findsOneWidget);
  });

  testWidgets('menu Pengaturan membuka layar pengaturan', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(_shell(setup, paths));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pengaturan'));
    await tester.pumpAndSettle();
    await pumpUntil(
      tester,
      () => find.byType(SettingsScreen).evaluate().isNotEmpty,
    );

    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.text('Profil Toko'), findsOneWidget);
    expect(find.text('Keamanan Admin'), findsOneWidget);
  });

  testWidgets(
    'penawaran Buka Cepat #2 tampil sekali setelah login dan pilihan disimpan',
    (WidgetTester tester) async {
      useTallViewport(tester);
      final pending = <FastUnlockOffer>[
        const FastUnlockOffer(stage: FastUnlockOfferStage.login),
      ];
      final recorded = <(FastUnlockOffer, bool)>[];
      var takeCalls = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: HomeShell(
            session: setup.session,
            paths: paths,
            onLock: () {},
            onChangePassword: _noopChangePassword,
            onRestoreComplete: () {},
            onTakeFastUnlockOffer: () async {
              takeCalls++;
              return pending.isEmpty ? null : pending.removeAt(0);
            },
            onRecordFastUnlockOfferChoice: (offer, enabled) async {
              recorded.add((offer, enabled));
            },
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => find
            .byKey(const Key('fast-unlock-offer-dialog'))
            .evaluate()
            .isNotEmpty,
      );

      expect(takeCalls, 1);
      expect(find.text(kFastUnlockLimitationText), findsOneWidget);
      await tester.tap(find.byKey(const Key('fast-unlock-offer-skip')));
      await tester.pumpAndSettle();

      expect(recorded, hasLength(1));
      expect(recorded.single.$1.stage, FastUnlockOfferStage.login);
      expect(recorded.single.$2, isFalse);
      expect(find.byKey(const Key('fast-unlock-offer-dialog')), findsNothing);
    },
  );
}
