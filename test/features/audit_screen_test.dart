import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/hex_codec.dart';
import 'package:kasir_app/core/crypto/signing_key_store.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/core/utils/id_gen.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/audit_service.dart';
import 'package:kasir_app/domain/services/device_credential_guard.dart';
import 'package:kasir_app/domain/services/owner_signing_service.dart';
import 'package:kasir_app/domain/services/product_service.dart';
import 'package:kasir_app/domain/sync/staging_store.dart';
import 'package:kasir_app/features/audit/audit_controller.dart';
import 'package:kasir_app/features/audit/audit_screen.dart';
import 'package:kasir_app/features/pairing/pairing_file_io.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

const String _day = '2026-12-20';
const String _t = '2026-12-20T03:00:00.000Z';

/// Penyimpanan seed tanda tangan di memori (tanpa plugin penyimpanan aman).
class _MemorySigningStore implements DeviceSigningKeyStore {
  String? seedHex;

  @override
  Future<String?> readSeedHex() async => seedHex;

  @override
  Future<void> writeSeed(List<int> seed) async {
    seedHex = bytesToHex(seed);
  }

  @override
  Future<void> clear() async {
    seedHex = null;
  }
}

void main() {
  late Directory directory;
  late SetupResult setup;
  late AppSession session;
  late OwnerSigningService ownerSigning;
  late String warehouseId;
  late String productId;
  late String unitId;
  final clock = Clock.fixed(DateTime.utc(2026, 12, 20, 3));

  setUp(() async {
    directory = createTestDirectory('posarus_audit_screen');
    setup = await fastSetup(testPaths(directory));
    session = setup.session;
    ownerSigning = OwnerSigningService(store: _MemorySigningStore());
    final db = session.database;
    warehouseId = db.select('SELECT id FROM warehouses LIMIT 1').first['id']
        as String;
    final product = ProductService(
      session: session,
      clock: clock,
    ).createProduct(
      const CreateProductRequest(
        name: 'Indomie Goreng',
        units: [
          ProductUnitInput(
            name: 'pcs',
            barcode: '8991234567890',
            conversionFactor: 1,
            isBaseUnit: true,
            sellPrice: 5000,
          ),
        ],
        openingQty: 10,
        openingTotalValue: 40000,
      ),
    );
    productId = product.id;
    unitId = product.baseUnit!.id;
  });

  tearDown(() {
    if (session.isOpen) {
      session.lock();
    }
    deleteTestDirectory(directory);
  });

  void stageSaleAt(int index) {
    final db = session.database;
    final staffId = session.adminStaffId!;
    stageEvent(
      db,
      StageEventRequest(
        eventId: UuidV7Generator(clock: clock).nextId(),
        deviceId: 'dev-ksr',
        eventType: 'sale',
        businessDate: _day,
        createdAt: _t,
        warehouseId: warehouseId,
        payloadSha256: 'a' * 64,
        staffId: staffId,
        invoiceNumber: 'KSR1-261220-000$index',
        paymentMethod: 'cash',
        totalAmount: 10000,
        paidAmount: 10000,
        changeAmount: 0,
        lines: [
          StageLineInput(
            lineNo: 1,
            conversionFactor: 1,
            qty: 2,
            unitPrice: 5000,
            productId: productId,
            unitId: unitId,
          ),
        ],
      ),
      clock: clock,
    );
  }

  void stageSale() {
    final db = session.database;
    db.execute(
      'INSERT INTO paired_devices (id, device_code, label, allowed_role, '
      'warehouse_id, sign_algo, sign_public_key, pairing_secret, paired_at, '
      'revoked_at, last_event_at, created_at, updated_at) '
      "VALUES ('dev-ksr', 'KSR1', 'Kasir', 'cashier', ?, 'ed25519', ?, ?, ?, "
      'NULL, NULL, ?, ?)',
      [warehouseId, 'a' * 64, 'a' * 64, _t, _t, _t],
    );
    stageSaleAt(1);
  }

  void stagePurchase({
    required String supplier,
    required String createdAt,
  }) {
    session.database.execute(
      'INSERT INTO paired_devices (id, device_code, label, allowed_role, '
      'warehouse_id, sign_algo, sign_public_key, pairing_secret, paired_at, '
      'revoked_at, last_event_at, created_at, updated_at) '
      "VALUES ('dev-gdg', 'GDG1', 'Gudang', 'warehouse', ?, 'ed25519', ?, ?, "
      '?, NULL, NULL, ?, ?)',
      [warehouseId, 'c' * 64, 'c' * 64, _t, _t, _t],
    );
    stageEvent(
      session.database,
      StageEventRequest(
        eventId: UuidV7Generator(clock: clock).nextId(),
        deviceId: 'dev-gdg',
        eventType: 'purchase',
        businessDate: _day,
        createdAt: createdAt,
        warehouseId: warehouseId,
        payloadSha256: 'b' * 64,
        staffId: session.adminStaffId,
        supplierName: supplier,
        totalBayar: 40000,
        lines: [
          StageLineInput(
            lineNo: 1,
            conversionFactor: 1,
            qty: 10,
            unitPrice: 4000,
            productId: productId,
            unitId: unitId,
          ),
        ],
      ),
      clock: clock,
    );
  }

  testWidgets('Audit menampilkan karantina lalu menjalankan Tutup Buku', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    stageSale();
    final controller = AuditController(
      service: AuditService(
        session: session,
        clock: clock,
        ownerSigning: ownerSigning,
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: AuditScreen(session: session, controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Hari kerja 20/12/2026'), findsOneWidget);
    expect(find.textContaining('Baru: 1'), findsOneWidget);
    await tester.tap(
      find.byKey(const Key('audit-group-jam-03000459-toggle')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('KSR1-261220-0001'), findsOneWidget);
    expect(find.byKey(const Key('audit-error')), findsNothing);

    final closeButton = tester.widget<FilledButton>(
      find.byKey(const Key('audit-close')),
    );
    expect(closeButton.onPressed, isNotNull);

    await tester.tap(find.byKey(const Key('audit-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('audit-confirm-close')), findsOneWidget);
    await tester.tap(find.byKey(const Key('audit-confirm-close')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Tutup Buku selesai'), findsOneWidget);
    expect(find.textContaining('1 diterapkan'), findsOneWidget);
    expect(
      session.database
          .select('SELECT status FROM batch_closings')
          .first['status'],
      'applied',
    );
  });

  testWidgets('Audit mengelompokkan Gudang/Kasir dan memakai nama', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    stageSale();
    stagePurchase(
      supplier: 'CV Sumber Rejeki',
      createdAt: '2026-12-20T04:15:00.000Z',
    );
    final warehouseName = session.database
        .select('SELECT name FROM warehouses WHERE id = ?', [warehouseId])
        .single['name'] as String;
    final staffName = session.database
        .select('SELECT name FROM staff_users WHERE id = ?', [
          session.adminStaffId,
        ])
        .single['name'] as String;
    final controller = AuditController(
      service: AuditService(
        session: session,
        clock: clock,
        ownerSigning: ownerSigning,
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: AuditScreen(session: session, controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Gudang'), findsOneWidget);
    expect(find.text('Kasir'), findsOneWidget);
    expect(find.text('Barang Baru'), findsOneWidget);
    expect(
      find.textContaining('Barang Masuk • CV Sumber Rejeki'),
      findsOneWidget,
    );
    expect(find.textContaining('Jam 03:00 - 04:59'), findsOneWidget);
    // Kelompok tertutup: isi belum tampak sebelum diketuk.
    expect(find.textContaining('Penjualan KSR1-261220-0001'), findsNothing);

    await tester.tap(
      find.byKey(const Key('audit-group-pemasok-cvsumberrejeki-0-toggle')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('audit-group-jam-03000459-toggle')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('audit-group-barang-baru-toggle')));
    await tester.pumpAndSettle();

    expect(find.text('Penjualan KSR1-261220-0001'), findsOneWidget);
    expect(find.textContaining('Restok • CV Sumber Rejeki'), findsOneWidget);
    expect(find.textContaining('Menunggu Tinjauan'), findsWidgets);
    expect(find.textContaining('Indomie Goreng'), findsWidgets);

    // UUID diganti nama gudang, staf, dan kode perangkat.
    expect(find.textContaining(warehouseId), findsNothing);
    expect(find.textContaining(session.adminStaffId!), findsNothing);
    expect(find.textContaining('dev-ksr'), findsNothing);
    expect(find.textContaining('Gudang: $warehouseName'), findsWidgets);
    expect(find.textContaining('Staf: $staffName'), findsWidgets);
    expect(find.textContaining('Perangkat: KSR1'), findsWidgets);
    expect(find.textContaining('Tidak ada usulan barang baru'), findsOneWidget);
    expect(
      find.byKey(const Key('audit-group-barang-baru-empty')),
      findsOneWidget,
    );
  });

  testWidgets('kelompok audit memuat 5 baris dulu lalu Muat lagi', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    stageSale();
    for (var index = 2; index <= 7; index++) {
      stageSaleAt(index);
    }
    final controller = AuditController(
      service: AuditService(
        session: session,
        clock: clock,
        ownerSigning: ownerSigning,
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: AuditScreen(session: session, controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const Key('audit-group-jam-03000459-toggle')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Penjualan KSR1-261220-'), findsNWidgets(5));
    final more = find.byKey(
      const Key('audit-group-jam-03000459-more'),
    );
    expect(more, findsOneWidget);
    expect(find.text('Muat lagi (2)'), findsOneWidget);

    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.textContaining('Penjualan KSR1-261220-'), findsNWidgets(7));
  });

  testWidgets('perangkat dicabut setelah kredensial perangkat terverifikasi', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    session.database.execute(
      'INSERT INTO paired_devices (id, device_code, label, allowed_role, '
      'warehouse_id, sign_algo, sign_public_key, pairing_secret, paired_at, '
      'revoked_at, last_event_at, created_at, updated_at) '
      "VALUES ('dev-ksr', 'KSR1', 'Kasir', 'cashier', ?, 'ed25519', ?, ?, ?, "
      'NULL, NULL, ?, ?)',
      [warehouseId, 'a' * 64, 'a' * 64, _t, _t, _t],
    );
    final guard = _FakeCredentialGuard(supported: true);
    final controller = AuditController(
      service: AuditService(
        session: session,
        clock: clock,
        ownerSigning: ownerSigning,
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: AuditScreen(
          session: session,
          controller: controller,
          credentialGuard: guard,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('audit-pair-revoke-KSR1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pair-revoke-dialog')), findsOneWidget);

    await tester.tap(find.byKey(const Key('pair-revoke-confirm')));
    await tester.pumpAndSettle();

    expect(guard.calls, 1);
    expect(find.byKey(const Key('audit-pair-revoked-KSR1')), findsOneWidget);
    expect(find.byKey(const Key('audit-pair-revoke-KSR1')), findsNothing);
    expect(
      session.database
          .select('SELECT revoked_at FROM paired_devices WHERE id = ?', [
            'dev-ksr',
          ])
          .single['revoked_at'],
      isNotNull,
    );
    expect(find.textContaining('diputuskan'), findsOneWidget);
  });

  testWidgets('perangkat dicabut bisa dihapus dari daftar setelah kredensial', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    session.database.execute(
      'INSERT INTO paired_devices (id, device_code, label, allowed_role, '
      'warehouse_id, sign_algo, sign_public_key, pairing_secret, paired_at, '
      'revoked_at, last_event_at, created_at, updated_at) '
      "VALUES ('dev-old', 'KSR9', 'Kasir Lama', 'cashier', ?, 'ed25519', ?, ?, "
      '?, ?, NULL, ?, ?)',
      [warehouseId, 'a' * 64, 'a' * 64, _t, _t, _t, _t],
    );
    final guard = _FakeCredentialGuard(supported: true);
    final controller = AuditController(
      service: AuditService(
        session: session,
        clock: clock,
        ownerSigning: ownerSigning,
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: AuditScreen(
          session: session,
          controller: controller,
          credentialGuard: guard,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('audit-pair-delete-KSR9')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pair-delete-dialog')), findsOneWidget);

    await tester.tap(find.byKey(const Key('pair-delete-confirm')));
    await tester.pumpAndSettle();

    expect(guard.calls, 1);
    expect(find.byKey(const Key('audit-pair-revoked-KSR9')), findsNothing);
    expect(
      session.database
          .select('SELECT deleted_at FROM paired_devices WHERE id = ?', [
            'dev-old',
          ])
          .single['deleted_at'],
      isNotNull,
    );
    expect(find.textContaining('sudah dihapus'), findsOneWidget);
  });

  testWidgets('konfirmasi kredensial gagal tidak mencabut perangkat', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    session.database.execute(
      'INSERT INTO paired_devices (id, device_code, label, allowed_role, '
      'warehouse_id, sign_algo, sign_public_key, pairing_secret, paired_at, '
      'revoked_at, last_event_at, created_at, updated_at) '
      "VALUES ('dev-ksr', 'KSR1', 'Kasir', 'cashier', ?, 'ed25519', ?, ?, ?, "
      'NULL, NULL, ?, ?)',
      [warehouseId, 'a' * 64, 'a' * 64, _t, _t, _t],
    );
    final guard = _FakeCredentialGuard(
      supported: true,
      failure: const DeviceCredentialException(
        'Konfirmasi dibatalkan. Aksi tidak dijalankan.',
      ),
    );
    final controller = AuditController(
      service: AuditService(
        session: session,
        clock: clock,
        ownerSigning: ownerSigning,
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: AuditScreen(
          session: session,
          controller: controller,
          credentialGuard: guard,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('audit-pair-revoke-KSR1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pair-revoke-confirm')));
    await tester.pumpAndSettle();

    expect(guard.calls, 1);
    expect(find.byKey(const Key('pair-revoke-error')), findsOneWidget);
    expect(
      session.database
          .select('SELECT revoked_at FROM paired_devices WHERE id = ?', [
            'dev-ksr',
          ])
          .single['revoked_at'],
      isNull,
    );
  });

  testWidgets('tanpa kredensial perangkat dan tanpa kata sandi admin ditolak', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    session.database.execute(
      'INSERT INTO paired_devices (id, device_code, label, allowed_role, '
      'warehouse_id, sign_algo, sign_public_key, pairing_secret, paired_at, '
      'revoked_at, last_event_at, created_at, updated_at) '
      "VALUES ('dev-ksr', 'KSR1', 'Kasir', 'cashier', ?, 'ed25519', ?, ?, ?, "
      'NULL, NULL, ?, ?)',
      [warehouseId, 'a' * 64, 'a' * 64, _t, _t, _t],
    );
    final controller = AuditController(
      service: AuditService(
        session: session,
        clock: clock,
        ownerSigning: ownerSigning,
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: AuditScreen(
          session: session,
          controller: controller,
          credentialGuard: _FakeCredentialGuard(supported: false),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('audit-pair-revoke-KSR1')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pair-revoke-dialog')), findsNothing);
    expect(
      find.textContaining('Buka Menu Audit dari beranda utama'),
      findsOneWidget,
    );
  });

  test('paket rusak mengisi galat tanpa menutup batch', () async {
    final brokenPath = '${directory.path}${Platform.pathSeparator}rusak.enc';
    File(brokenPath).writeAsBytesSync([1, 2, 3]);
    final controller = AuditController(
      service: AuditService(
        session: session,
        clock: clock,
        ownerSigning: ownerSigning,
      ),
    );
    addTearDown(controller.dispose);

    await controller.importPacketFile(brokenPath);
    expect(controller.error, isNotNull);
    expect(controller.lastImport, isNull);
    expect(controller.lastClosing, isNull);
    expect(controller.events, isEmpty);
  });

  testWidgets('kirim katalog terkini saat belum ada Tutup Buku', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    final db = session.database;
    db.execute(
      'INSERT INTO paired_devices (id, device_code, label, allowed_role, '
      'warehouse_id, sign_algo, sign_public_key, pairing_secret, paired_at, '
      'revoked_at, last_event_at, created_at, updated_at) '
      "VALUES ('dev-ksr', 'KSR1', 'Kasir', 'cashier', ?, 'ed25519', ?, ?, ?, "
      'NULL, NULL, ?, ?)',
      [warehouseId, 'a' * 64, 'a' * 64, _t, _t, _t],
    );
    final io = _CapturingPairingIo();
    final controller = AuditController(
      service: AuditService(
        session: session,
        clock: clock,
        ownerSigning: ownerSigning,
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: AuditScreen(
          session: session,
          controller: controller,
          pairingIo: io,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('audit-catalog-KSR1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('audit-catalog-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('audit-catalog-bootstrap')));
    await tester.pumpAndSettle();

    expect(io.savedName, 'KSR1-katalog-$_day-Posarus.enc');
    expect(io.savedBytes, isNotNull);
    expect(
      find.textContaining('Katalog terkini KSR1 tersimpan'),
      findsOneWidget,
    );
  });

  testWidgets('kirim katalog balik ke perangkat setelah Tutup Buku', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    stageSale();
    final io = _CapturingPairingIo();
    final controller = AuditController(
      service: AuditService(
        session: session,
        clock: clock,
        ownerSigning: ownerSigning,
      ),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: AuditScreen(
          session: session,
          controller: controller,
          pairingIo: io,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('audit-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('audit-confirm-close')));
    await tester.pumpAndSettle();
    // Tunggu SnackBar Tutup Buku habis agar pesan katalog tidak terantre.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('audit-catalog-KSR1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('audit-catalog-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('audit-catalog-day-$_day')));
    await tester.pumpAndSettle();

    expect(io.savedName, 'KSR1-katalog-$_day-Posarus.enc');
    expect(io.savedBytes, isNotNull);
    expect(
      find.textContaining('Paket katalog KSR1 $_day'),
      findsOneWidget,
    );
  });
}

/// Berkas pairing palsu: hanya menyimpan berkas katalog yang ditulis UI.
class _CapturingPairingIo implements PairingFileIo {
  String? savedName;
  Uint8List? savedBytes;

  @override
  Future<PickedPairingFile?> pickPairingFile() async => null;

  @override
  Future<String?> savePairingFile({
    required String suggestedName,
    required Uint8List bytes,
    String extension = kPairingFileExtension,
  }) async {
    savedName = suggestedName;
    savedBytes = bytes;
    return suggestedName;
  }
}

class _FakeCredentialGuard implements DeviceCredentialGuard {
  _FakeCredentialGuard({required this.supported, this.failure});

  final bool supported;
  final DeviceCredentialException? failure;
  int calls = 0;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<void> confirm() async {
    calls += 1;
    final error = failure;
    if (error != null) {
      throw error;
    }
  }
}
