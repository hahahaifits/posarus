import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/fast_unlock_offer_store.dart';
import 'package:kasir_app/domain/services/pos_service.dart';
import 'package:kasir_app/domain/services/product_service.dart';
import 'package:kasir_app/domain/services/staff_directory_service.dart';
import 'package:kasir_app/domain/services/staff_roles.dart';
import 'package:kasir_app/domain/services/stock_service.dart';
import 'package:kasir_app/features/auth/fast_unlock_offer_dialog.dart';
import 'package:kasir_app/features/auth/home_shell.dart';
import 'package:kasir_app/features/backup/backup_screen.dart';
import 'package:kasir_app/features/pos/pos_history_screen.dart';
import 'package:kasir_app/features/pos/pos_screen.dart';
import 'package:kasir_app/features/products/products_screen.dart';
import 'package:kasir_app/features/reports/reports_screen.dart';
import 'package:kasir_app/features/settings/settings_screen.dart';
import 'package:kasir_app/features/stock/stock_screen.dart';
import 'package:kasir_app/features/sync/sync_screen.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

Future<void> _noopChangePassword(
  String oldPassword,
  String newPassword,
) async {}

Widget _shell(
  SetupResult setup,
  AppDataPaths paths, {
  VoidCallback? onChangeStaff,
}) => MaterialApp(
  home: RoleHomeShell(
    session: setup.session,
    paths: paths,
    onLock: () {},
    onChangePassword: _noopChangePassword,
    onRestoreComplete: () {},
    onChangeStaff: onChangeStaff,
  ),
);

void main() {
  late Directory directory;
  late AppDataPaths paths;
  late SetupResult setup;
  late StaffDirectoryService staff;

  setUp(() async {
    directory = createTestDirectory('posarus_home_shell');
    paths = testPaths(directory);
    setup = await fastSetup(paths);
    staff = StaffDirectoryService(session: setup.session);
  });

  tearDown(() {
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    deleteTestDirectory(directory);
  });

  Future<void> activateRole(StaffRole role, String name) async {
    final created = await staff.createStaff(name: name, role: role);
    setup.session.activateStaff(staffId: created.id);
  }

  /// Membuka side menu (drawer) beranda.
  Future<void> openDrawer(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('home-menu-button')));
    await tester.pumpAndSettle();
  }

  /// Menutup drawer lewat item Beranda.
  Future<void> closeDrawer(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('drawer-home')));
    await tester.pumpAndSettle();
  }

  testWidgets('tombol bantuan membuka halaman Bantuan & Panduan', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(_shell(setup, paths));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('home-help')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('help-screen')), findsOneWidget);
    expect(find.text('Bantuan & Panduan'), findsOneWidget);
    expect(find.byKey(const Key('help-topic-home')), findsOneWidget);

    final topic = find.byKey(const Key('help-topic-pos'));
    await tester.ensureVisible(topic);
    await tester.pumpAndSettle();
    await tester.tap(topic);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('help-topic-page')), findsOneWidget);
    expect(find.text('Kasir / POS'), findsOneWidget);

    await tester.tap(find.byKey(const Key('help-topic-back')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('help-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('help-screen')), findsNothing);
  });

  testWidgets('menu Stok & Gudang membuka layar stok', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(_shell(setup, paths));
    await tester.pumpAndSettle();

    await openDrawer(tester);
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

    await openDrawer(tester);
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

    await openDrawer(tester);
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

    await openDrawer(tester);
    await tester.tap(find.text('Pengaturan'));
    await tester.pumpAndSettle();
    await pumpUntil(
      tester,
      () => find.byType(SettingsScreen).evaluate().isNotEmpty,
    );

    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.text('Identitas & Struk'), findsOneWidget);
    expect(find.text('Keamanan & Akses'), findsOneWidget);
  });

  testWidgets('Pemilik: omzet, laba kotor, persediaan, dan semua menu', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    // Restok 10 x 3.000 lalu jual 2 x 5.000: omzet 10.000, laba 4.000,
    // sisa persediaan 24.000.
    final products = ProductService(session: setup.session);
    final product = products.createProduct(
      const CreateProductRequest(
        name: 'Kopi Susu',
        units: [
          ProductUnitInput(
            name: 'pcs',
            conversionFactor: 1,
            isBaseUnit: true,
            sellPrice: 5000,
          ),
        ],
      ),
    );
    final stock = StockService(session: setup.session);
    final warehouse = stock.activeWarehouses().first;
    stock.purchase(
      purchaseRefId: stock.newDraftId(),
      supplierName: 'Pemasok Uji',
      productId: product.id,
      productUnitId: product.baseUnit!.id,
      warehouseId: warehouse.id,
      qty: 10,
      totalAmount: 30000,
    );
    final pos = PosService(session: setup.session);
    pos.checkout(
      transactionId: pos.newDraftId(),
      lines: [
        PosCheckoutLine(
          productId: product.id,
          productUnitId: product.baseUnit!.id,
          qty: 2,
          unitPrice: 5000,
        ),
      ],
      paidAmount: 10000,
    );

    await tester.pumpWidget(_shell(setup, paths));
    await pumpUntil(
      tester,
      () => find
          .byKey(const Key('home-metric-revenueToday-value'))
          .evaluate()
          .isNotEmpty,
    );

    expect(find.text('Omzet hari ini'), findsOneWidget);
    expect(find.text('Rp 10.000'), findsOneWidget);
    expect(find.text('Laba kotor hari ini'), findsOneWidget);
    expect(find.text('Rp 4.000'), findsOneWidget);
    expect(find.text('Nilai persediaan'), findsOneWidget);
    expect(find.text('Rp 24.000'), findsOneWidget);
    expect(find.byKey(const Key('home-metric-criticalStock')), findsOneWidget);
    expect(find.byKey(const Key('home-metric-lastVoid')), findsOneWidget);
    expect(find.byKey(const Key('home-metric-inventoryValue')), findsOneWidget);
    expect(find.byKey(const Key('home-metric-lastBackup')), findsNothing);

    // Badge operator: nama + label peran.
    expect(
      tester.widget<Text>(find.byKey(const Key('home-staff-name'))).data,
      'Pemilik',
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('home-staff-role')),
        matching: find.text('Pemilik'),
      ),
      findsOneWidget,
    );

    await openDrawer(tester);
    for (final label in const [
      'Kasir / POS',
      'Produk',
      'Stok & Gudang',
      'Laporan',
      'Cadangan / Backup',
      'Pengaturan',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.byKey(const Key('home-lock-button')), findsOneWidget);
    expect(find.text('Mulai Jualan'), findsNothing);
  });

  testWidgets('Admin: ringkasan operasional tanpa kartu omzet/laba', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await activateRole(StaffRole.admin, 'Rina');
    await tester.pumpWidget(_shell(setup, paths));
    await pumpUntil(
      tester,
      () => find
          .byKey(const Key('home-metric-criticalStock-value'))
          .evaluate()
          .isNotEmpty,
    );

    expect(find.byKey(const Key('home-metric-criticalStock')), findsOneWidget);
    expect(find.byKey(const Key('home-metric-unknownCost')), findsOneWidget);
    expect(find.byKey(const Key('home-metric-lastVoid')), findsOneWidget);
    expect(find.byKey(const Key('home-metric-lastBackup')), findsNothing);
    expect(find.byKey(const Key('home-metric-revenueToday')), findsNothing);
    expect(find.byKey(const Key('home-metric-grossProfitToday')), findsNothing);
    expect(find.byKey(const Key('home-metric-inventoryValue')), findsNothing);

    await openDrawer(tester);
    for (final label in const [
      'Kasir / POS',
      'Produk',
      'Stok & Gudang',
      'Laporan',
      'Cadangan / Backup',
      'Pengaturan',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // Admin tidak mendapat aksi ganti kata sandi toko.
    expect(find.byKey(const Key('home-change-password')), findsNothing);
  });

  testWidgets('Pemilik bisa membuka Sinkronisasi Data dari side menu', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await activateRole(StaffRole.owner, 'Pemilik Sync');
    await tester.pumpWidget(_shell(setup, paths));
    await tester.pumpAndSettle();

    await openDrawer(tester);
    expect(find.byKey(const Key('home-menu-sync')), findsOneWidget);
    await tester.tap(find.byKey(const Key('home-menu-sync')));
    await tester.pumpAndSettle();

    expect(find.byType(SyncScreen), findsOneWidget);
    expect(find.text('Sinkronisasi Data'), findsWidgets);
  });

  testWidgets('Gudang: hanya Produk dan Stok, tanpa menu kasir/laporan', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await activateRole(StaffRole.warehouse, 'Gudang Pagi');
    await tester.pumpWidget(_shell(setup, paths));
    await pumpUntil(
      tester,
      () => find
          .byKey(const Key('home-metric-warehouseCount-value'))
          .evaluate()
          .isNotEmpty,
    );

    expect(find.byKey(const Key('home-metric-criticalStock')), findsOneWidget);
    expect(find.byKey(const Key('home-metric-inventoryValue')), findsOneWidget);
    expect(find.byKey(const Key('home-metric-warehouseCount')), findsOneWidget);
    expect(find.byKey(const Key('home-metric-revenueToday')), findsNothing);

    await openDrawer(tester);
    expect(find.text('Produk'), findsOneWidget);
    expect(find.text('Stok & Gudang'), findsOneWidget);
    expect(find.text('Kasir / POS'), findsNothing);
    expect(find.text('Laporan'), findsNothing);
    expect(find.text('Cadangan / Backup'), findsNothing);
    expect(find.text('Pengaturan'), findsNothing);
    expect(find.byKey(const Key('home-menu-pos')), findsNothing);
    expect(find.byKey(const Key('home-menu-reports')), findsNothing);
    expect(find.byKey(const Key('home-menu-settings')), findsNothing);
  });

  testWidgets('Kasir: Mulai Jualan, riwayat, ajukan void, tanpa menu lain', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await activateRole(StaffRole.cashier, 'Budi');
    await tester.pumpWidget(_shell(setup, paths));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('home-primary-action')), findsOneWidget);
    expect(find.text('Mulai Jualan'), findsOneWidget);

    await openDrawer(tester);
    expect(find.byKey(const Key('home-menu-history')), findsOneWidget);
    expect(find.byKey(const Key('home-menu-voidHistory')), findsOneWidget);
    expect(find.text('Riwayat Transaksi'), findsOneWidget);
    expect(find.text('Ajukan Void'), findsOneWidget);

    for (final key in const [
      'home-menu-pos',
      'home-menu-products',
      'home-menu-stock',
      'home-menu-reports',
      'home-menu-backup',
      'home-menu-settings',
    ]) {
      expect(find.byKey(Key(key)), findsNothing, reason: key);
    }
    expect(find.text('Kasir / POS'), findsNothing);
    expect(find.text('Laporan'), findsNothing);
    expect(find.text('Cadangan / Backup'), findsNothing);
    expect(find.text('Pengaturan'), findsNothing);

    await closeDrawer(tester);
    await tester.tap(find.byKey(const Key('home-primary-action')));
    await tester.pumpAndSettle();
    expect(find.byType(PosScreen), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await openDrawer(tester);
    await tester.tap(find.text('Riwayat Transaksi'));
    await tester.pumpAndSettle();
    expect(find.byType(PosHistoryScreen), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await openDrawer(tester);
    await tester.tap(find.text('Ajukan Void'));
    await tester.pumpAndSettle();
    expect(find.byType(PosHistoryScreen), findsOneWidget);
  });

  testWidgets('guard rute menolak menu lama setelah peran berubah', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(_shell(setup, paths));
    await tester.pumpAndSettle();

    // UI masih menampilkan menu Pemilik, tetapi sesi sudah berganti ke Kasir.
    final kasir = await staff.createStaff(
      name: 'Kasir Sore',
      role: StaffRole.cashier,
    );
    setup.session.activateStaff(staffId: kasir.id);

    await openDrawer(tester);
    await tester.tap(find.text('Produk'));
    await tester.pumpAndSettle();

    expect(find.byType(ProductsScreen), findsNothing);
    expect(
      find.textContaining('tidak tersedia untuk peran Kasir'),
      findsOneWidget,
    );
  });

  testWidgets('tanpa operator: tanpa menu, ada tombol pilih staf', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    setup.session.clearActiveStaff();
    var chooseCalls = 0;

    await tester.pumpWidget(
      _shell(setup, paths, onChangeStaff: () => chooseCalls++),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('home-no-operator')), findsOneWidget);
    expect(find.byKey(const Key('home-choose-operator')), findsOneWidget);
    expect(find.text('Produk'), findsNothing);
    expect(find.text('Stok & Gudang'), findsNothing);
    expect(find.text('Kasir / POS'), findsNothing);
    expect(find.text('Mulai Jualan'), findsNothing);
    expect(find.byKey(const Key('home-metric-revenueToday')), findsNothing);

    await openDrawer(tester);
    expect(find.byKey(const Key('drawer-home')), findsOneWidget);
    expect(find.byKey(const Key('home-menu-products')), findsNothing);
    await closeDrawer(tester);

    await tester.tap(find.byKey(const Key('home-choose-operator')));
    await tester.pump();
    expect(chooseCalls, 1);
  });

  testWidgets('kartu identitas staf naik dan hilang setelah 5 detik', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(_shell(setup, paths));
    await tester.pumpAndSettle();

    SizeTransition reveal() => tester.widget<SizeTransition>(
      find.byKey(const Key('home-role-header-reveal')),
    );
    expect(reveal().sizeFactor.value, 1);

    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(reveal().sizeFactor.value, 0);
  });

  testWidgets('drawer menutup sendiri setelah menu dipilih', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    await tester.pumpWidget(_shell(setup, paths));
    await tester.pumpAndSettle();

    await openDrawer(tester);
    await tester.tap(find.byKey(const Key('home-menu-products')));
    await tester.pumpAndSettle();

    expect(find.byType(ProductsScreen), findsOneWidget);
    expect(find.byKey(const Key('drawer-home')), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('drawer-home')), findsNothing);
    expect(find.byKey(const Key('home-menu-button')), findsOneWidget);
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
          home: RoleHomeShell(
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
