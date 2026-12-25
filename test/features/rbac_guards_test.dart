import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/kdf.dart';
import 'package:kasir_app/core/crypto/pin_service.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/core/utils/id_gen.dart';
import 'package:kasir_app/domain/queries/product_queries.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/domain_errors.dart';
import 'package:kasir_app/domain/services/pos_service.dart';
import 'package:kasir_app/domain/services/product_service.dart';
import 'package:kasir_app/domain/services/reports_service.dart';
import 'package:kasir_app/domain/services/session_guard.dart';
import 'package:kasir_app/domain/services/staff_directory_service.dart';
import 'package:kasir_app/domain/services/staff_pin_service.dart';
import 'package:kasir_app/domain/services/staff_roles.dart';
import 'package:kasir_app/domain/services/stock_service.dart';
import 'package:kasir_app/domain/services/store_backup_service.dart';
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

const _pinService = StaffPinService(pinService: _FastPinService());

void main() {
  final fixedNow = DateTime.utc(2026, 12, 20, 10);
  final clock = Clock.fixed(fixedNow);
  late Directory directory;
  late AppDataPaths paths;
  late SetupResult setup;
  late AppSession session;
  late ProductService products;
  late PosService pos;
  late StockService stock;
  late ReportsService reports;
  late StoreSettingsService settings;
  late StaffDirectoryService staff;
  late StoreBackupService backups;

  setUp(() async {
    directory = createTestDirectory('posarus_rbac');
    paths = testPaths(directory);
    setup = await fastSetup(paths);
    session = setup.session;
    products = ProductService(session: session, clock: clock);
    pos = PosService(
      session: session,
      pinService: _pinService,
      clock: clock,
      ids: UuidV7Generator(clock: clock),
    );
    stock = StockService(session: session, clock: clock);
    reports = ReportsService(session: session, clock: clock);
    settings = StoreSettingsService(staffPinService: _pinService, clock: clock);
    staff = StaffDirectoryService(
      session: session,
      staffPinService: _pinService,
      clock: clock,
    );
    backups = StoreBackupService(clock: clock);
  });

  tearDown(() {
    if (session.isOpen) {
      session.lock();
    }
    deleteTestDirectory(directory);
  });

  ProductCatalogRow createKopi() => products.createProduct(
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

  test('sesi toko baru langsung aktif sebagai Pemilik', () {
    expect(session.activeStaffId, setup.adminStaffId);
    expect(session.activeStaffRole, StaffRole.owner);
    expect(session.activeStaffName, 'Pemilik');
    expect(session.effectiveStaffId, setup.adminStaffId);
  });

  test(
    'dua staf aktif membuat sesi kembali tanpa staf (deny by default)',
    () async {
      await staff.createStaff(name: 'Kasir Sore', role: StaffRole.cashier);
      session.lock();

      final reopened = await const AppBootstrap().unlockWithPassword(
        paths: paths,
        password: 'password-uji-123',
      );
      addTearDown(() {
        if (reopened.isOpen) {
          reopened.lock();
        }
      });
      session = reopened;

      expect(reopened.activeStaffId, isNull);
      expect(reopened.activeStaffRole, isNull);
      expect(
        () => requireCapability(reopened, Capability.sell),
        throwsA(isA<DomainAuthorizationException>()),
      );

      reopened.activateStaff(staffId: setup.adminStaffId);
      expect(reopened.activeStaffRole, StaffRole.owner);
      expect(requireCapability(reopened, Capability.sell), StaffRole.owner);
    },
  );

  test(
    'kasir boleh menjual, tetapi tidak boleh kelola produk/stok/laporan',
    () async {
      final product = createKopi();
      final kasir = await staff.createStaff(
        name: 'Kasir Pagi',
        role: StaffRole.cashier,
      );
      session.activateStaff(staffId: kasir.id);

      expect(pos.searchProducts('Kopi'), isNotEmpty);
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
      final transaction = session.database.select(
        'SELECT staff_id FROM transactions WHERE id = ?',
        [sale.transactionId],
      ).single;
      expect(transaction['staff_id'], kasir.id);

      for (final action in <void Function()>[
        () => products.listProducts(),
        () => products.createProduct(
          const CreateProductRequest(
            name: 'Tidak Boleh',
            units: [
              ProductUnitInput(
                name: 'pcs',
                conversionFactor: 1,
                isBaseUnit: true,
                sellPrice: 1000,
              ),
            ],
          ),
        ),
        () => stock.stockRows(),
        () => stock.purchase(
          purchaseRefId: UuidV7Generator(clock: clock).nextId(),
          supplierName: 'Pemasok Uji',
          productId: product.id,
          productUnitId: product.baseUnit!.id,
          warehouseId: products.defaultWarehouseIdValue!,
          qty: 1,
          totalAmount: 4000,
        ),
        () => reports.summaryForDay(DateTime(2026, 12, 20)),
      ]) {
        expect(action, throwsA(isA<DomainAuthorizationException>()));
      }
      await expectLater(
        settings.readProfile(session: session, paths: paths),
        throwsA(isA<DomainAuthorizationException>()),
      );
      await expectLater(
        backups.createBackup(session: session, paths: paths),
        throwsA(isA<DomainAuthorizationException>()),
      );
      await expectLater(
        staff.createStaff(name: 'Kasir Baru', role: StaffRole.cashier),
        throwsA(isA<DomainAuthorizationException>()),
      );
      // Pemilih staf tetap boleh membaca daftar nama.
      expect(staff.listStaff(), isNotEmpty);
    },
  );

  test('kasir meminta void; PIN dan jejak void memakai Pemilik sesi', () async {
    final product = createKopi();
    await settings.setAdminPin(session: session, paths: paths, pin: '1234');
    final kasir = await staff.createStaff(
      name: 'Kasir Pagi',
      role: StaffRole.cashier,
    );
    session.activateStaff(staffId: kasir.id);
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

    expect(pos.adminName, 'Pemilik');
    final rejected = await pos.verifyAdminPin('9999');
    expect(rejected.isVerified, isFalse);

    final approved = await pos.verifyAdminPin('1234');
    expect(approved.isVerified, isTrue);

    pos.voidTransaction(
      transactionId: sale.transactionId,
      reason: 'Salah input',
    );
    final voided = session.database.select(
      'SELECT status, approved_by FROM transactions WHERE id = ?',
      [sale.transactionId],
    ).single;
    expect(voided['status'], 'voided');
    expect(voided['approved_by'], setup.adminStaffId);
    expect(
      session.database.select(
        "SELECT approved_by FROM audit_log WHERE event_type = 'void_sale' "
        'AND entity_id = ?',
        [sale.transactionId],
      ).single['approved_by'],
      setup.adminStaffId,
    );
    expect(
      () => pos.checkout(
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
      ),
      returnsNormally,
    );
  });

  test(
    'gudang boleh produk dan stok, tetapi tidak menjual atau laporan',
    () async {
      final gudang = await staff.createStaff(
        name: 'Petugas Gudang',
        role: StaffRole.warehouse,
      );
      session.activateStaff(staffId: gudang.id);

      final product = createKopi();
      final warehouseId = products.defaultWarehouseIdValue!;
      stock.purchase(
        purchaseRefId: UuidV7Generator(clock: clock).nextId(),
        supplierName: 'Pemasok Uji',
        productId: product.id,
        productUnitId: product.baseUnit!.id,
        warehouseId: warehouseId,
        qty: 2,
        totalAmount: 8000,
      );
      expect(stock.stockRows(), isNotEmpty);
      expect(stock.inventoryValue(), 8000);
      expect(reports.inventoryReport().totalStockValue, 8000);

      for (final action in <void Function()>[
        () => pos.searchProducts('Kopi'),
        () => pos.checkout(
          transactionId: UuidV7Generator(clock: clock).nextId(),
          lines: [
            PosCheckoutLine(
              productId: product.id,
              productUnitId: product.baseUnit!.id,
              qty: 1,
              unitPrice: 5000,
            ),
          ],
          paidAmount: 5000,
        ),
        () => reports.summaryForDay(DateTime(2026, 12, 20)),
        () =>
            reports.bestSellers(DateTime(2026, 12, 20), DateTime(2026, 12, 20)),
      ]) {
        expect(action, throwsA(isA<DomainAuthorizationException>()));
      }
      await expectLater(
        settings.readProfile(session: session, paths: paths),
        throwsA(isA<DomainAuthorizationException>()),
      );
      await expectLater(
        backups.createBackup(session: session, paths: paths),
        throwsA(isA<DomainAuthorizationException>()),
      );
      await expectLater(
        staff.createStaff(name: 'Kasir Baru', role: StaffRole.cashier),
        throwsA(isA<DomainAuthorizationException>()),
      );
      expect(
        session.database.select(
          "SELECT actor_id FROM audit_log WHERE event_type = 'product_create' "
          'AND entity_id = ?',
          [product.id],
        ).single['actor_id'],
        gudang.id,
      );
    },
  );

  test('admin boleh operasional harian tanpa hak pemilik', () async {
    final admin = await staff.createStaff(
      name: 'Admin Toko',
      role: StaffRole.admin,
    );
    session.activateStaff(staffId: admin.id);

    final product = createKopi();
    expect(products.listProducts().map((row) => row.id), contains(product.id));
    pos.checkout(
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
    expect(reports.summaryForDay(DateTime(2026, 12, 20)).revenue, 5000);
    final backup = await backups.createBackup(session: session, paths: paths);
    expect(backup.file.name, endsWith('.enc'));

    for (final action in <void Function()>[
      () => products.deleteProduct(product.id),
    ]) {
      expect(action, throwsA(isA<DomainAuthorizationException>()));
    }
    for (final action in <Future<void> Function()>[
      () => staff.createStaff(name: 'Kasir Baru', role: StaffRole.cashier),
      () => settings.saveBackupRetention(
        session: session,
        paths: paths,
        config: const BackupRetentionConfig(
          mode: BackupRetentionMode.count,
          value: 2,
        ),
        adminApproved: true,
      ),
      () => backups.applyRetention(
        session: session,
        paths: paths,
        adminApproved: true,
      ),
      () => backups.prepareRestore(
        session: session,
        packagePath: 'tidak-ada.enc',
        adminPassword: 'password-uji-123',
      ),
      () => settings.changeAdminPassword(
        session: session,
        paths: paths,
        schemaVersion: session.database.userVersion,
        oldPassword: 'password-uji-123',
        newPassword: 'password-baru-456',
      ),
    ]) {
      await expectLater(action(), throwsA(isA<DomainAuthorizationException>()));
    }
    expect(
      session.database.select(
        "SELECT actor_id FROM audit_log WHERE event_type = 'product_create' "
        'AND entity_id = ?',
        [product.id],
      ).single['actor_id'],
      admin.id,
    );
  });

  test('sesi tanpa staf aktif menolak operasi terjaga', () {
    session.clearActiveStaff();
    expect(session.effectiveStaffId, setup.adminStaffId);
    expect(session.activeStaffRole, isNull);

    expect(
      () => products.listProducts(),
      throwsA(isA<DomainAuthorizationException>()),
    );
    expect(
      () => reports.summaryForDay(DateTime(2026, 12, 20)),
      throwsA(isA<DomainAuthorizationException>()),
    );
    expect(staff.listStaff(), isNotEmpty);

    session.activateStaff(staffId: setup.adminStaffId);
    expect(products.listProducts, returnsNormally);
  });

  test(
    'staf baru tersimpan dengan peran, PIN ter-hash, dan nama unik',
    () async {
      final created = await staff.createStaff(
        name: 'Kasir Sore',
        role: StaffRole.cashier,
        pin: '2468',
      );
      expect(created.role, StaffRole.cashier);
      expect(created.hasPin, isTrue);
      expect(created.isActive, isTrue);
      expect(staff.listStaff().map((row) => row.name), contains('Kasir Sore'));

      final verified = await _pinService.verifyPin(
        db: session.database,
        staffId: created.id,
        pin: '2468',
      );
      expect(verified.isVerified, isTrue);

      await expectLater(
        staff.createStaff(name: 'Kasir Sore', role: StaffRole.admin),
        throwsA(
          isA<StaffDirectoryException>().having(
            (error) => error.message,
            'message',
            contains('sudah dipakai'),
          ),
        ),
      );
    },
  );

  test('Pemilik aktif terakhir tidak bisa diturunkan perannya', () async {
    final owner2 = await staff.createStaff(
      name: 'Pemilik Kedua',
      role: StaffRole.owner,
    );
    session.activateStaff(staffId: owner2.id);
    staff.setActive(setup.adminStaffId, false);

    expect(
      () => staff.changeRole(owner2.id, StaffRole.admin),
      throwsA(
        isA<StaffDirectoryException>().having(
          (error) => error.message,
          'message',
          contains('Minimal satu Pemilik aktif'),
        ),
      ),
    );
    expect(
      () => staff.setActive(owner2.id, false),
      throwsA(isA<StaffDirectoryException>()),
    );
  });

  test('reset PIN dan buka kunci staf lain hanya oleh Pemilik', () async {
    final kasir = await staff.createStaff(
      name: 'Kasir Sore',
      role: StaffRole.cashier,
      pin: '2468',
    );
    await staff.resetPin(kasir.id, '1357');
    final reset = await _pinService.verifyPin(
      db: session.database,
      staffId: kasir.id,
      pin: '1357',
    );
    expect(reset.isVerified, isTrue);

    await _pinService.verifyPin(
      db: session.database,
      staffId: kasir.id,
      pin: '9999',
    );
    await staff.unlockPin(kasir.id);
    expect(
      staff
          .listStaff(includeInactive: false)
          .firstWhere((row) => row.id == kasir.id)
          .failedAttempts,
      0,
    );

    final admin = await staff.createStaff(
      name: 'Admin Toko',
      role: StaffRole.admin,
    );
    session.activateStaff(staffId: admin.id);
    await expectLater(
      staff.resetPin(kasir.id, '8642'),
      throwsA(isA<DomainAuthorizationException>()),
    );
    await expectLater(
      staff.unlockPin(kasir.id),
      throwsA(isA<DomainAuthorizationException>()),
    );
  });

  test('activateStaff menolak staf nonaktif', () async {
    final kasir = await staff.createStaff(
      name: 'Kasir Sore',
      role: StaffRole.cashier,
    );
    staff.setActive(kasir.id, false);
    expect(
      () => session.activateStaff(staffId: kasir.id),
      throwsA(isA<BootstrapStateException>()),
    );
  });
}
