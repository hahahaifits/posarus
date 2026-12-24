import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/fast_unlock_offer_store.dart';
import 'package:kasir_app/domain/services/pos_service.dart';
import 'package:kasir_app/domain/services/product_service.dart';
import 'package:kasir_app/domain/services/staff_directory_service.dart';
import 'package:kasir_app/domain/services/staff_pin_service.dart';
import 'package:kasir_app/domain/services/staff_roles.dart';
import 'package:kasir_app/domain/services/stock_service.dart';
import 'package:kasir_app/features/auth/home_shell.dart';
import 'package:kasir_app/main.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

/// Bootstrap gerbang: `unlockWithPassword` mengembalikan sesi siap pakai,
/// sehingga tes UI tidak perlu PBKDF2 600k.
class _SessionGateBootstrap extends AppBootstrap {
  _SessionGateBootstrap({required this.session, this.vaultAvailable = false});

  final AppSession session;
  final bool vaultAvailable;
  final List<String> passwords = <String>[];
  int fastUnlockCalls = 0;

  @override
  Future<bool> hasAuthMeta(AppDataPaths paths) async => true;

  @override
  Future<AppSession> unlockWithPassword({
    required AppDataPaths paths,
    required String password,
  }) async {
    passwords.add(password);
    return session;
  }

  @override
  Future<DeviceVaultStatus> deviceVaultStatus() async => vaultAvailable
      ? const DeviceVaultStatus(supported: true, optedIn: true, hasEntry: true)
      : const DeviceVaultStatus.unavailable();

  @override
  Future<FastUnlockOutcome> unlockWithDeviceVault({
    required AppDataPaths paths,
  }) async {
    fastUnlockCalls++;
    throw const FastUnlockCancelledException('Prompt dibatalkan uji.');
  }

  @override
  Future<FastUnlockOffer?> takeFastUnlockOffer({
    required AppDataPaths paths,
    required bool atSetup,
  }) async => null;
}

void main() {
  late Directory directory;
  late AppDataPaths paths;
  late SetupResult setup;
  late StaffDirectoryService staffDirectory;
  late _SessionGateBootstrap bootstrap;

  const pins = StaffPinService(pinService: TestPinService());

  setUp(() async {
    directory = createTestDirectory('posarus_gate_session');
    paths = testPaths(directory);
    setup = await fastSetup(paths);
    staffDirectory = StaffDirectoryService(
      session: setup.session,
      staffPinService: pins,
    );
  });

  tearDown(() {
    if (setup.session.isOpen) {
      setup.session.lock();
    }
    deleteTestDirectory(directory);
  });

  /// Layar tinggi + lebar supaya tombol Kunci/Ganti Staf ikut ter-build
  /// (ListView hanya membangun anak yang terlihat).
  void useLargeSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  Future<void> pumpApp(WidgetTester tester) async {
    useLargeSurface(tester);
    bootstrap = _SessionGateBootstrap(session: setup.session);
    await tester.pumpWidget(
      PosarusApp(
        pathsLoader: () async => paths,
        preparePaths: (_) async {},
        bootstrap: bootstrap,
        staffPinService: pins,
      ),
    );
    await pumpUntil(
      tester,
      () => find.byKey(const Key('auth-login-button')).evaluate().isNotEmpty,
    );
  }

  Future<void> loginWithPassword(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField).first, 'password-uji-123');
    await tester.tap(find.byKey(const Key('auth-login-button')));
    await tester.pump();
  }

  testWidgets(
    'login O&A langsung ke beranda pemilik, ganti staf lewat PIN',
    (WidgetTester tester) async {
      final owner = staffDirectory.listStaff(includeInactive: false).single;
      final budi = await staffDirectory.createStaff(
        name: 'Budi',
        role: StaffRole.cashier,
        pin: '1234',
      );
      await staffDirectory.createStaff(
        name: 'Sari',
        role: StaffRole.warehouse,
        pin: '5678',
      );
      setup.session.clearActiveStaff();

      await pumpApp(tester);
      await loginWithPassword(tester);
      await pumpUntil(
        tester,
        () => find.byType(RoleHomeShell).evaluate().isNotEmpty,
      );

      // O&A tidak menanyakan operator: pemilik langsung memegang beranda.
      expect(find.text('Siapa yang bertugas?'), findsNothing);
      expect(find.byType(RoleHomeShell), findsOneWidget);
      final ownerShell = tester.widget<RoleHomeShell>(
        find.byType(RoleHomeShell),
      );
      expect(ownerShell.session.activeStaffId, owner.id);
      expect(ownerShell.session.activeStaffRole, StaffRole.owner);

      // Ganti Staf: pemilih operator muncul dan PIN tetap wajib.
      await tester.tap(find.byKey(const Key('home-change-staff-button')));
      await tester.pumpAndSettle();
      expect(find.text('Siapa yang bertugas?'), findsOneWidget);
      expect(find.byType(RoleHomeShell), findsNothing);
      expect(setup.session.activeStaffId, isNull);

      await tester.tap(find.byKey(Key('operator-staff-${budi.id}')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('operator-pin-field')),
        '9999',
      );
      await tester.tap(find.byKey(const Key('operator-pin-submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('PIN salah'), findsOneWidget);
      expect(setup.session.activeStaffId, isNull);

      await tester.enterText(
        find.byKey(const Key('operator-pin-field')),
        '1234',
      );
      await tester.tap(find.byKey(const Key('operator-pin-submit')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();

      expect(find.byType(RoleHomeShell), findsOneWidget);
      final shell = tester.widget<RoleHomeShell>(find.byType(RoleHomeShell));
      expect(shell.session.activeStaffId, budi.id);
      expect(shell.session.activeStaffRole, StaffRole.cashier);

      // Ganti Staf lagi: sesi tetap terbuka, operator dikosongkan.
      await tester.tap(find.byKey(const Key('home-change-staff-button')));
      await tester.pumpAndSettle();
      expect(find.text('Siapa yang bertugas?'), findsOneWidget);
      expect(setup.session.isOpen, isTrue);
      expect(setup.session.activeStaffId, isNull);

      // Kunci Toko: database ditutup dan DEK tidak bisa dipakai lagi.
      await tester.tap(find.byKey(const Key('operator-lock-button')));
      await tester.pumpAndSettle();
      expect(setup.session.isOpen, isFalse);
      expect(find.byKey(const Key('auth-login-button')), findsOneWidget);
      expect(
        () => setup.session.database,
        throwsA(isA<BootstrapStateException>()),
      );
    },
  );

  testWidgets('satu staf aktif: login langsung ke beranda tanpa pemilih', (
    WidgetTester tester,
  ) async {
    final owner = staffDirectory.listStaff(includeInactive: false).single;
    expect(setup.session.activeStaffId, owner.id);

    await pumpApp(tester);
    await loginWithPassword(tester);
    await pumpUntil(
      tester,
      () => find.byType(RoleHomeShell).evaluate().isNotEmpty,
    );

    expect(find.text('Siapa yang bertugas?'), findsNothing);
    expect(find.byType(RoleHomeShell), findsOneWidget);
    final shell = tester.widget<RoleHomeShell>(find.byType(RoleHomeShell));
    expect(shell.session.activeStaffId, owner.id);
    expect(shell.session.activeStaffRole, StaffRole.owner);
  });

  testWidgets('kunci toko manual tidak memicu prompt biometrik otomatis', (
    WidgetTester tester,
  ) async {
    useLargeSurface(tester);
    bootstrap = _SessionGateBootstrap(
      session: setup.session,
      vaultAvailable: true,
    );
    await tester.pumpWidget(
      PosarusApp(
        pathsLoader: () async => paths,
        preparePaths: (_) async {},
        bootstrap: bootstrap,
        staffPinService: pins,
      ),
    );
    await pumpUntil(
      tester,
      () => find.byKey(const Key('auth-login-button')).evaluate().isNotEmpty,
    );

    // Start aplikasi sebenarnya: prompt otomatis sekali memang diharapkan.
    await pumpUntil(tester, () => bootstrap.fastUnlockCalls > 0);
    expect(bootstrap.fastUnlockCalls, greaterThan(0));
    bootstrap.fastUnlockCalls = 0;

    await loginWithPassword(tester);
    await pumpUntil(
      tester,
      () => find.byType(RoleHomeShell).evaluate().isNotEmpty,
    );

    await tester.tap(find.byKey(const Key('home-lock-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('auth-login-button')), findsOneWidget);
    expect(setup.session.isOpen, isFalse);

    // Setelah kunci manual: tidak ada prompt otomatis walau masih layak.
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(bootstrap.fastUnlockCalls, 0);
    expect(find.byKey(const Key('auth-fast-unlock-button')), findsOneWidget);

    // Menekan tombol sidik jari sendiri tetap mencoba Buka Cepat.
    await tester.tap(find.byKey(const Key('auth-fast-unlock-button')));
    await tester.pumpAndSettle();
    expect(bootstrap.fastUnlockCalls, 1);
    expect(find.byKey(const Key('auth-login-button')), findsOneWidget);
  });

  testWidgets('ganti ke kasir kedua: checkout mencatat staff_id kasir kedua', (
    WidgetTester tester,
  ) async {
    // Siapkan produk + stok sebagai Pemilik sebelum operator dikosongkan.
    final productService = ProductService(session: setup.session);
    final product = productService.createProduct(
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
    final stockService = StockService(session: setup.session);
    final warehouse = stockService.activeWarehouses().first;
    stockService.purchase(
      purchaseRefId: stockService.newDraftId(),
      productId: product.id,
      productUnitId: product.baseUnit!.id,
      warehouseId: warehouse.id,
      qty: 10,
      totalAmount: 30000,
    );

    final kasir1 = await staffDirectory.createStaff(
      name: 'Kasir Satu',
      role: StaffRole.cashier,
      pin: '1111',
    );
    final kasir2 = await staffDirectory.createStaff(
      name: 'Kasir Dua',
      role: StaffRole.cashier,
      pin: '2222',
    );
    setup.session.clearActiveStaff();

    await pumpApp(tester);
    await loginWithPassword(tester);
    await pumpUntil(
      tester,
      () => find.byType(RoleHomeShell).evaluate().isNotEmpty,
    );
    await tester.tap(find.byKey(const Key('home-change-staff-button')));
    await tester.pumpAndSettle();
    expect(find.text('Siapa yang bertugas?'), findsOneWidget);

    Future<void> pickOperator(StaffSummary staff, String pin) async {
      await tester.tap(find.byKey(Key('operator-staff-${staff.id}')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('operator-pin-field')), pin);
      await tester.tap(find.byKey(const Key('operator-pin-submit')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await pumpUntil(tester, () => setup.session.activeStaffId == staff.id);
      await tester.pumpAndSettle();
    }

    String checkoutStaffId() {
      final pos = PosService(session: setup.session);
      final sale = pos.checkout(
        transactionId: pos.newDraftId(),
        lines: [
          PosCheckoutLine(
            productId: product.id,
            productUnitId: product.baseUnit!.id,
            qty: 1,
            unitPrice: 5000,
          ),
        ],
        paidAmount: 5000,
      );
      return setup.session.database.select(
            'SELECT staff_id FROM transactions WHERE id = ?',
            [sale.transactionId],
          ).single['staff_id']
          as String;
    }

    await pickOperator(kasir1, '1111');
    expect(setup.session.activeStaffRole, StaffRole.cashier);
    expect(checkoutStaffId(), kasir1.id);

    // Ganti Staf: DEK tetap terbuka, lalu kasir kedua mengambil alih.
    await tester.tap(find.byKey(const Key('home-change-staff-button')));
    await tester.pumpAndSettle();
    expect(setup.session.isOpen, isTrue);
    await pickOperator(kasir2, '2222');

    expect(setup.session.activeStaffId, kasir2.id);
    final secondStaffId = checkoutStaffId();
    expect(secondStaffId, kasir2.id);
    expect(secondStaffId, isNot(kasir1.id));
  });
}
