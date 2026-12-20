import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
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
}
