import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/device_signing.dart';
import 'package:kasir_app/core/crypto/hex_codec.dart';
import 'package:kasir_app/core/crypto/signing_key_store.dart';
import 'package:kasir_app/core/db/temp/temp_database.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/services/cw_device_service.dart';
import 'package:kasir_app/domain/services/cw_environment.dart';
import 'package:kasir_app/domain/services/cw_local_staff_service.dart';
import 'package:kasir_app/domain/services/cw_pos_service.dart';
import 'package:kasir_app/domain/services/cw_temp_db_service.dart';
import 'package:kasir_app/domain/services/device_credential_guard.dart';
import 'package:kasir_app/domain/sync/catalog_sync.dart';
import 'package:kasir_app/domain/sync/cw_pairing.dart';
import 'package:kasir_app/domain/sync/pairing.dart';
import 'package:kasir_app/features/backup/backup_file_picker.dart';
import 'package:kasir_app/features/cw/cw_gate.dart';
import 'package:kasir_app/features/pairing/pairing_file_io.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import '../domain/cw_support.dart';
import '../domain/sync/sync_support.dart';
import '../domain/_support.dart';
import '_support.dart';

/// Penyimpanan DEK temp palsu; [supported] menentukan jalur kata sandi.
class _FakeKeyStore implements CwTempKeyStore {
  _FakeKeyStore({this.supported = true});

  final bool supported;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<String?> readDek(String role) async => null;

  @override
  Future<void> writeDek(String role, String dekHex) async {}

  @override
  Future<void> clearDek(String role) async {}
}

/// Penyimpanan seed tanda tangan di memori.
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

/// Berkas pasangan palsu: undangan dari [invitationBytes], simpan dicegat.
class _FakePairingIo implements PairingFileIo {
  _FakePairingIo(this.invitationBytes);

  final Uint8List invitationBytes;
  String? savedName;
  String? savedExtension;
  Uint8List? savedBytes;

  @override
  Future<PickedPairingFile?> pickPairingFile() async =>
      PickedPairingFile(name: 'undangan.pair', bytes: invitationBytes);

  @override
  Future<String?> savePairingFile({
    required String suggestedName,
    required Uint8List bytes,
    String extension = kPairingFileExtension,
  }) async {
    savedName = suggestedName;
    savedExtension = extension;
    savedBytes = bytes;
    return suggestedName;
  }
}

void main() {
  late Directory directory;
  late Database tempDb;

  setUp(() {
    directory = createTestDirectory('posarus_cw_gate');
    tempDb = openCwDb('${directory.path}${Platform.pathSeparator}cashier.db');
    seedCwSettings(tempDb, role: 'cashier');
  });

  tearDown(() {
    deleteTestDirectory(directory);
  });

  Future<void> pumpGate(
    WidgetTester tester, {
    PairingFileIo? pairingIo,
    BackupFilePicker? packetPicker,
    CwLocalStaffService staffService = const CwLocalStaffService(),
    bool keystoreSupported = true,
    bool Function(CwEnvironment, String)? tempExists,
    DeviceCredentialGuard? credentialGuard,
    DeviceSigningKeyStore? signingStore,
    Key readyKey = const Key('cw-role-cashier'),
  }) async {
    useTallViewport(tester);
    final sep = Platform.pathSeparator;
    final environment = CwEnvironment(
      dataDirectory: directory,
      keyStore: _FakeKeyStore(supported: keystoreSupported),
      signingStore: signingStore ?? _MemorySigningStore(),
      appVersion: '0.14.1-alpha',
    );
    await tester.pumpWidget(
      CwApp(
        environmentLoader: () async => environment,
        opener: (environment, role, {password}) async => CwTempDb(
          role: role,
          path: '${directory.path}$sep$role.db',
          database: tempDb,
        ),
        pairingIo: pairingIo,
        packetPicker: packetPicker,
        deviceServiceFactory: (environment, temp) => CwDeviceService(
          temp: temp,
          signingStore: environment.signingStore,
          appVersion: environment.appVersion,
          staffService: staffService,
        ),
        tempExists: tempExists,
        // Tes memakai penjaga lolos-otomatis: prompt perangkat asli tidak
        // tersedia di lingkungan tes widget.
        credentialGuard: credentialGuard ?? _FakeCredentialGuard(),
      ),
    );
    await pumpUntil(tester, () => find.byKey(readyKey).evaluate().isNotEmpty);
  }

  testWidgets('pilih peran lalu buka berkas temp sebelum pairing', (
    WidgetTester tester,
  ) async {
    await pumpGate(tester);
    expect(find.text('Masuk sebagai Kasir'), findsOneWidget);
    expect(find.text('Masuk sebagai Gudang'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cw-role-cashier')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cw-unlock-keystore')), findsOneWidget);

    await tester.tap(find.byKey(const Key('cw-unlock-keystore')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-pair-pick')).evaluate().isNotEmpty,
    );
    expect(find.text('Pasangkan Perangkat'), findsOneWidget);
    expect(find.byKey(const Key('cw-pair-pick')), findsOneWidget);
  });

  testWidgets('pairing lalu masuk dengan PIN staf lokal', (
    WidgetTester tester,
  ) async {
    final mainDb = openDomainDb();
    addTearDown(mainDb.close);
    seedSyncVector(mainDb);
    final invitation = await createPairingInvitation(
      mainDb,
      deviceCode: 'KSR2',
      allowedRole: 'cashier',
      warehouseId: 'wh-01',
      pairingPin: '1357',
      deviceLabel: 'Kasir Depan',
      ids: syncIds(701),
      random: Random(4242),
      pinService: TestPinService(),
    );
    final staffService = CwLocalStaffService(pinService: TestPinService());
    final pairingIo = _FakePairingIo(invitation.fileBytes);

    await pumpGate(tester, pairingIo: pairingIo, staffService: staffService);
    await tester.tap(find.byKey(const Key('cw-role-cashier')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cw-unlock-keystore')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-pair-pick')).evaluate().isNotEmpty,
    );

    // Berkas dipilih lebih dulu; PIN pairing ditanyakan di popup berikutnya.
    await tester.tap(find.byKey(const Key('cw-pair-pick')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-pair-pin')).evaluate().isNotEmpty,
    );
    await tester.enterText(find.byKey(const Key('cw-pair-pin')), '2468');
    await tester.tap(find.byKey(const Key('cw-pair-confirm')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-pair-error')).evaluate().isNotEmpty,
    );
    expect(find.textContaining('PIN pairing salah'), findsOneWidget);

    // Galat pairing tampil sebagai popup; tutup dulu sebelum mencoba lagi.
    await tester.tap(find.byKey(const Key('cw-error-dialog-close')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('cw-pair-pick')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-pair-pin')).evaluate().isNotEmpty,
    );
    await tester.enterText(find.byKey(const Key('cw-pair-pin')), '1357');
    await tester.tap(find.byKey(const Key('cw-pair-confirm')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-pair-save')).evaluate().isNotEmpty,
    );
    expect(find.text('Perangkat KSR2 (Kasir)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cw-pair-save')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-login-staff-step')).evaluate().isNotEmpty,
    );
    expect(pairingIo.savedName, 'KSR2-balasan-Posarus.pair');
    expect(pairingIo.savedBytes, isNotNull);
    expect(readCwDeviceIdentity(tempDb)?.deviceCode, 'KSR2');

    // PIN pribadi baru 6 angka: ketik -> ulangi -> langsung tersimpan.
    await tester.tap(find.byKey(const Key('cw-staff-siti')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('cw-pin')), '246810');
    await tester.pump();
    await tester.enterText(find.byKey(const Key('cw-pin-confirm')), '246810');
    await tester.pump();
    await pumpUntil(
      tester,
      () =>
          find.textContaining('PIN pribadi Siti dibuat').evaluate().isNotEmpty,
    );
    // Pilih ulang petugas agar kolom PIN kosong, lalu masuk dengan PIN itu.
    await tester.tap(find.byKey(const Key('cw-pin-back')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('cw-staff-siti')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('cw-pin')), '246810');
    await tester.pump();
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-home')).evaluate().isNotEmpty,
    );
    expect(find.text('Siti'), findsOneWidget);
    expect(find.textContaining('KSR2'), findsOneWidget);
    expect(find.text('Peran: Kasir'), findsOneWidget);

    // Perangkat sudah terpasang tetap bisa menerima undangan terbaru.
    expect(find.byKey(const Key('cw-home-sync')), findsOneWidget);
    await tester.tap(find.byKey(const Key('cw-home-sync')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-pair-import')).evaluate().isNotEmpty,
    );
    expect(find.byKey(const Key('cw-pair-reexport')), findsOneWidget);
    await tester.tap(find.byKey(const Key('cw-pair-back')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-home')).evaluate().isNotEmpty,
    );

    // Beranda membuka layar POS kasir berkas temp yang sama.
    await tester.tap(find.byKey(const Key('cw-home-open-pos')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cw-pos-search')), findsOneWidget);
    expect(find.text('Kasir · Siti'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cw-home')), findsOneWidget);

    await tester.tap(find.byKey(const Key('cw-switch-staff')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-login-staff-step')).evaluate().isNotEmpty,
    );
    expect(find.byKey(const Key('cw-login-staff-step')), findsOneWidget);
  });

  testWidgets('centang PIN baru hanya saat konfirmasi sama persis', (
    WidgetTester tester,
  ) async {
    seedPairedDevice(tempDb);
    addLocalStaff(tempDb, id: 'st-1', name: 'Budi');
    await writeLastCwRole(directory, 'cashier');

    final store = _MemorySigningStore()..seedHex = 'ab' * 32;
    await pumpGate(
      tester,
      signingStore: store,
      tempExists: (_, _) => true,
      readyKey: const Key('cw-login-staff-step'),
    );
    await tester.tap(find.byKey(const Key('cw-staff-st-1')));
    await tester.pump();

    // Digit belum lengkap: tidak ada centang.
    await tester.enterText(find.byKey(const Key('cw-pin')), '12345');
    await tester.pump();
    expect(find.byKey(const Key('pin-dot-success')), findsNothing);

    // PIN baru lengkap 6 digit, tetapi konfirmasi belum diisi: belum centang.
    await tester.enterText(find.byKey(const Key('cw-pin')), '123456');
    await tester.pump();
    expect(find.byKey(const Key('cw-pin-confirm')), findsOneWidget);
    expect(find.byKey(const Key('pin-dot-success')), findsNothing);

    // Konfirmasi 5 digit: tetap belum centang.
    await tester.enterText(find.byKey(const Key('cw-pin-confirm')), '12345');
    await tester.pump();
    expect(find.byKey(const Key('pin-dot-success')), findsNothing);

    // Konfirmasi 6 digit tetapi berbeda: tidak ada centang.
    await tester.enterText(find.byKey(const Key('cw-pin-confirm')), '654321');
    await tester.pump();
    expect(find.byKey(const Key('pin-dot-success')), findsNothing);

    // Getar galat mengosongkan PIN; isi ulang lalu konfirmasi cocok persis.
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('cw-pin')), '123456');
    await tester.pump();
    expect(find.byKey(const Key('cw-pin-confirm')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('cw-pin-confirm')), '123456');
    await tester.pump();
    expect(find.byKey(const Key('pin-dot-success')), findsOneWidget);
    await pumpUntil(
      tester,
      () => find.textContaining('PIN pribadi Budi dibuat').evaluate().isNotEmpty,
    );
  });

  testWidgets('berkas baru membuat kata sandi perangkat dua isian', (
    WidgetTester tester,
  ) async {
    await pumpGate(
      tester,
      keystoreSupported: false,
      tempExists: (_, _) => false,
    );
    await tester.tap(find.byKey(const Key('cw-role-cashier')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-password-new')).evaluate().isNotEmpty,
    );
    expect(find.byKey(const Key('cw-password-confirm')), findsOneWidget);
    expect(find.textContaining('beda dari kata sandi'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('cw-password-new')), 'pendek');
    await tester.enterText(
      find.byKey(const Key('cw-password-confirm')),
      'pendek',
    );
    await tester.tap(find.byKey(const Key('cw-unlock')));
    await tester.pump();
    expect(
      find.text('Kata sandi perangkat minimal 8 karakter.'),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const Key('cw-password-new')),
      'sandi-perangkat',
    );
    await tester.enterText(
      find.byKey(const Key('cw-password-confirm')),
      'sandi-lain',
    );
    await tester.tap(find.byKey(const Key('cw-unlock')));
    await tester.pump();
    expect(
      find.text('Ulangi kata sandi perangkat dengan sama.'),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const Key('cw-password-confirm')),
      'sandi-perangkat',
    );
    await tester.tap(find.byKey(const Key('cw-unlock')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-pair-pick')).evaluate().isNotEmpty,
    );
  });

  testWidgets('berkas lama hanya meminta kata sandi perangkat C&W', (
    WidgetTester tester,
  ) async {
    await pumpGate(
      tester,
      keystoreSupported: false,
      tempExists: (_, _) => true,
    );
    await tester.tap(find.byKey(const Key('cw-role-cashier')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-password')).evaluate().isNotEmpty,
    );
    expect(find.byKey(const Key('cw-password-confirm')), findsNothing);
    expect(find.text('Kata sandi perangkat C&W'), findsOneWidget);
  });

  testWidgets('perangkat membuka peran terakhir sampai layar masuk staf', (
    WidgetTester tester,
  ) async {
    seedPairedDevice(tempDb);
    addLocalStaff(tempDb, id: 'st-1', name: 'Budi');
    await writeLastCwRole(directory, 'cashier');

    final store = _MemorySigningStore()..seedHex = 'ab' * 32;
    await pumpGate(
      tester,
      signingStore: store,
      tempExists: (_, _) => true,
      readyKey: const Key('cw-login-staff-step'),
    );
    expect(find.byKey(const Key('cw-role-cashier')), findsNothing);
    expect(find.byKey(const Key('cw-staff-st-1')), findsOneWidget);

    // Tombol kembali mengantar ke pemilih peran, mis. untuk pindah ke Gudang.
    await tester.tap(find.byKey(const Key('cw-login-back')));
    await tester.pump();
    expect(find.byKey(const Key('cw-role-warehouse')), findsOneWidget);
  });

  testWidgets('buka otomatis peran terakhir tidak meminta kredensial', (
    WidgetTester tester,
  ) async {
    seedPairedDevice(tempDb);
    addLocalStaff(tempDb, id: 'st-1', name: 'Budi');
    await writeLastCwRole(directory, 'cashier');

    final guard = _FakeCredentialGuard();
    final store = _MemorySigningStore()..seedHex = 'ab' * 32;
    await pumpGate(
      tester,
      credentialGuard: guard,
      signingStore: store,
      tempExists: (_, _) => true,
      readyKey: const Key('cw-login-staff-step'),
    );
    expect(find.byKey(const Key('cw-staff-st-1')), findsOneWidget);
    expect(guard.calls, 0);
  });

  testWidgets('memilih peran manual meminta kredensial perangkat', (
    WidgetTester tester,
  ) async {
    final guard = _FakeCredentialGuard();
    await pumpGate(tester, credentialGuard: guard);

    await tester.tap(find.byKey(const Key('cw-role-cashier')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cw-unlock-keystore')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-pair-pick')).evaluate().isNotEmpty,
    );
    expect(guard.calls, 1);
    expect(find.byKey(const Key('cw-unlock-credential-error')), findsNothing);
  });

  testWidgets('kredensial ditolak menghalangi pembukaan berkas', (
    WidgetTester tester,
  ) async {
    await pumpGate(tester, credentialGuard: _DeniedCredentialGuard());

    await tester.tap(find.byKey(const Key('cw-role-cashier')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cw-unlock-keystore')));
    await pumpUntil(
      tester,
      () => find
          .byKey(const Key('cw-unlock-credential-error'))
          .evaluate()
          .isNotEmpty,
    );
    expect(find.byKey(const Key('cw-unlock-credential-error')), findsOneWidget);
    expect(find.byKey(const Key('cw-pair-pick')), findsNothing);
  });

  testWidgets('galat masuk petugas tampil sebagai popup', (
    WidgetTester tester,
  ) async {
    seedPairedDevice(tempDb);
    addLocalStaff(tempDb, id: 'st-1', name: 'Budi');
    final staffService = CwLocalStaffService(pinService: TestPinService());
    await staffService.setPersonalPin(
      db: tempDb,
      staffId: 'st-1',
      pin: '246810',
    );

    final store = _MemorySigningStore()..seedHex = 'ab' * 32;
    await pumpGate(tester, staffService: staffService, signingStore: store);
    await tester.tap(find.byKey(const Key('cw-role-cashier')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cw-unlock-keystore')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-login-staff-step')).evaluate().isNotEmpty,
    );
    await tester.tap(find.byKey(const Key('cw-staff-st-1')));
    await tester.pump();
    // PIN salah 6 angka langsung dikirim otomatis, galat tampil sebagai popup.
    await tester.enterText(find.byKey(const Key('cw-pin')), '999999');
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-error-dialog')).evaluate().isNotEmpty,
    );

    expect(find.byKey(const Key('cw-error-dialog')), findsOneWidget);
    expect(find.byKey(const Key('cw-login-error')), findsOneWidget);
    await tester.tap(find.byKey(const Key('cw-error-dialog-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cw-error-dialog')), findsNothing);
    expect(find.byKey(const Key('cw-login-pin-step')), findsOneWidget);
  });

  testWidgets('hapus petugas lokal butuh konfirmasi kredensial perangkat', (
    WidgetTester tester,
  ) async {
    seedPairedDevice(tempDb);
    addLocalStaff(tempDb, id: 'st-1', name: 'Budi');
    addLocalStaff(tempDb, id: 'st-2', name: 'Siti');
    final guard = _FakeCredentialGuard();
    final store = _MemorySigningStore()..seedHex = 'ab' * 32;

    await pumpGate(tester, credentialGuard: guard, signingStore: store);
    await tester.tap(find.byKey(const Key('cw-role-cashier')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cw-unlock-keystore')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-login-staff-step')).evaluate().isNotEmpty,
    );
    await tester.tap(find.byKey(const Key('cw-login-sync')));
    await pumpUntil(
      tester,
      () => find
          .byKey(const Key('cw-pair-staff-delete-st-1'))
          .evaluate()
          .isNotEmpty,
    );

    await tester.tap(find.byKey(const Key('cw-pair-staff-delete-st-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cw-delete-staff-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('cw-delete-staff-confirm')));
    await tester.pumpAndSettle();

    // Satu konfirmasi saat membuka berkas + satu saat menghapus petugas.
    expect(guard.calls, 2);
    expect(find.byKey(const Key('cw-pair-staff-delete-st-1')), findsNothing);
    expect(find.textContaining('Petugas Budi dihapus'), findsOneWidget);
    expect(
      tempDb
          .select('SELECT id FROM local_staff ORDER BY id')
          .map((row) => row['id']),
      ['st-2'],
    );
  });

  testWidgets('beranda mengekspor paket data PSREV01 berekstensi .enc', (
    WidgetTester tester,
  ) async {
    seedPairedDevice(tempDb);
    addLocalStaff(tempDb, id: 'st-1', name: 'Budi');
    final staffService = CwLocalStaffService(pinService: TestPinService());
    await staffService.setPersonalPin(
      db: tempDb,
      staffId: 'st-1',
      pin: '246810',
    );
    final clock = Clock.fixed(DateTime.utc(2026, 12, 23, 4));
    seedCwCatalog(
      tempDb,
      productId: 'p-indomie',
      unitId: 'u-indomie-pcs',
      name: 'Indomie',
      sellPrice: 3500,
    );
    await postCwSale(
      tempDb,
      const CwSaleRequest(
        deviceId: 'dev-cw-1',
        staffId: 'st-1',
        warehouseId: 'wh-01',
        paymentMethod: 'cash',
        paidAmount: 3500,
        lines: [
          CwSaleLineInput(
            productId: 'p-indomie',
            unitId: 'u-indomie-pcs',
            qty: 1,
          ),
        ],
      ),
      clock: clock,
      ids: fixtureIds(clock: clock),
    );

    final io = _FakePairingIo(Uint8List(0));
    final store = _MemorySigningStore()..seedHex = 'ab' * 32;
    await pumpGate(
      tester,
      pairingIo: io,
      staffService: staffService,
      signingStore: store,
    );
    await tester.tap(find.byKey(const Key('cw-role-cashier')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cw-unlock-keystore')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-login-staff-step')).evaluate().isNotEmpty,
    );
    await tester.tap(find.byKey(const Key('cw-staff-st-1')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('cw-pin')), '246810');
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-home')).evaluate().isNotEmpty,
    );

    expect(find.textContaining('1 transaksi menunggu dikirim'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cw-home-export-packet')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-home-notice')).evaluate().isNotEmpty,
    );

    expect(io.savedName, 'KSR1-paket-2026-12-23-Posarus.enc');
    expect(io.savedExtension, '.enc');
    expect(utf8.decode(io.savedBytes!.sublist(0, 7)), 'PSREV01');
    expect(
      tester.widget<Text>(find.byKey(const Key('cw-home-notice'))).data,
      contains('tersimpan'),
    );
  });

  testWidgets('ekspor paket data tanpa transaksi menampilkan popup', (
    WidgetTester tester,
  ) async {
    seedPairedDevice(tempDb);
    addLocalStaff(tempDb, id: 'st-1', name: 'Budi');
    final staffService = CwLocalStaffService(pinService: TestPinService());
    await staffService.setPersonalPin(
      db: tempDb,
      staffId: 'st-1',
      pin: '246810',
    );
    final io = _FakePairingIo(Uint8List(0));
    final store = _MemorySigningStore()..seedHex = 'ab' * 32;
    await pumpGate(
      tester,
      pairingIo: io,
      staffService: staffService,
      signingStore: store,
    );
    await tester.tap(find.byKey(const Key('cw-role-cashier')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cw-unlock-keystore')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-login-staff-step')).evaluate().isNotEmpty,
    );
    await tester.tap(find.byKey(const Key('cw-staff-st-1')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('cw-pin')), '246810');
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-home')).evaluate().isNotEmpty,
    );

    expect(find.text('Belum ada transaksi menunggu dikirim.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cw-home-export-packet')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-packet-error')).evaluate().isNotEmpty,
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('cw-packet-error'))).data,
      contains('Belum ada transaksi yang menunggu dikirim'),
    );
    expect(io.savedBytes, isNull);
  });

  testWidgets('putuskan pairing wajib frasa lalu menghapus berkas temp', (
    WidgetTester tester,
  ) async {
    seedPairedDevice(tempDb);
    addLocalStaff(tempDb, id: 'st-1', name: 'Budi');
    final store = _MemorySigningStore()..seedHex = 'ab' * 32;
    final guard = _FakeCredentialGuard();
    final dbPath = cwTempDbPath(directory, 'cashier');
    File(dbPath).parent.createSync(recursive: true);
    File(dbPath).writeAsStringSync('berkas-temp-lama');

    await pumpGate(tester, credentialGuard: guard, signingStore: store);
    await tester.tap(find.byKey(const Key('cw-role-cashier')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cw-unlock-keystore')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-login-staff-step')).evaluate().isNotEmpty,
    );
    await tester.tap(find.byKey(const Key('cw-login-sync')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-unpair')).evaluate().isNotEmpty,
    );
    expect(File(dbPath).existsSync(), isTrue);

    await tester.tap(find.byKey(const Key('cw-unpair')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cw-unpair-dialog')), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('cw-unpair-confirm')))
          .onPressed,
      isNull,
    );

    await tester.enterText(
      find.byKey(const Key('cw-unpair-phrase')),
      'PUTUSKAN',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('cw-unpair-confirm')));
    // Hapus berkas memakai IO nyata: selang-seling zona async asli + pump
    // sampai notice sukses muncul.
    for (var attempt = 0; attempt < 40; attempt++) {
      if (find.byKey(const Key('cw-pair-notice')).evaluate().isNotEmpty) {
        break;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();

    // Satu konfirmasi saat membuka berkas + satu saat memutuskan.
    expect(guard.calls, 2);
    expect(store.seedHex, isNull);
    expect(find.textContaining('Perangkat diputuskan'), findsOneWidget);
    expect(File(dbPath).existsSync(), isFalse);
  });

  testWidgets('putuskan pairing kasir menyisakan kunci peran gudang', (
    WidgetTester tester,
  ) async {
    seedPairedDevice(tempDb);
    addLocalStaff(tempDb, id: 'st-1', name: 'Budi');
    final store = _MemorySigningStore()..seedHex = 'ab' * 32;
    final guard = _FakeCredentialGuard();
    final warehousePath = cwTempDbPath(directory, 'warehouse');
    File(warehousePath).parent.createSync(recursive: true);
    File(warehousePath).writeAsStringSync('berkas-gudang');

    await pumpGate(tester, credentialGuard: guard, signingStore: store);
    await tester.tap(find.byKey(const Key('cw-role-cashier')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cw-unlock-keystore')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-login-staff-step')).evaluate().isNotEmpty,
    );
    await tester.tap(find.byKey(const Key('cw-login-sync')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-unpair')).evaluate().isNotEmpty,
    );

    await tester.tap(find.byKey(const Key('cw-unpair')));
    await tester.pumpAndSettle();
    // Seed tanda tangan dipakai bersama: peran Gudang masih terpasang, jadi
    // dialog harus jujur bahwa kunci perangkat tetap disimpan.
    expect(find.textContaining('tetap disimpan'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('cw-unpair-phrase')),
      'PUTUSKAN',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('cw-unpair-confirm')));
    for (var attempt = 0; attempt < 40; attempt++) {
      if (find.byKey(const Key('cw-pair-notice')).evaluate().isNotEmpty) {
        break;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();

    // Satu konfirmasi saat membuka berkas + satu saat memutuskan.
    expect(guard.calls, 2);
    expect(store.seedHex, isNotNull);
    expect(File(warehousePath).existsSync(), isTrue);
    expect(find.textContaining('masih terpasang'), findsOneWidget);
  });

  testWidgets('impor katalog balik O&A memperbarui katalog temp', (
    WidgetTester tester,
  ) async {
    final mainDb = openDomainDb();
    addTearDown(mainDb.close);
    seedSyncVector(mainDb);
    const closingId = '00000000-0000-7000-8000-0000000000c1';
    const eventId = '00000000-0000-7000-8000-0000000000c2';
    const t = '2026-12-23T05:00:00.000Z';
    mainDb.execute(
      'INSERT INTO batch_closings (id, business_date, status, opened_by, '
      'approved_by, applied_at, event_count, device_count, created_at, '
      'updated_at) VALUES (?, ?, ?, ?, ?, ?, 1, 1, ?, ?)',
      [closingId, syncBusinessDate, 'applied', 'adm', 'adm', t, t, t],
    );
    mainDb.execute(
      'INSERT INTO applied_events (event_id, device_id, event_type, '
      'closing_id, replay_seq, applied_at) VALUES (?, ?, ?, ?, 1, ?)',
      [eventId, 'dev-ksr', 'sale', closingId, t],
    );
    mainDb.execute(
      "UPDATE paired_devices SET sign_public_key = ?, paired_at = ? "
      "WHERE id = 'dev-ksr'",
      ['c' * 64, t],
    );
    final ownerKey = await DeviceSigningKey.fromSeed(
      List<int>.generate(32, (index) => (index + 13) & 0xFF),
    );
    addTearDown(ownerKey.destroy);
    final packet = await sealCatalogPacketForDevice(
      mainDb,
      closingId: closingId,
      deviceId: 'dev-ksr',
      ownerKey: ownerKey,
      appVersion: '1.3.0-test',
    );

    seedCwSettings(tempDb, role: 'cashier');
    seedPairedDevice(
      tempDb,
      pairingSecret: 'a' * 64,
      deviceId: 'dev-ksr',
    );
    writeTemporarySetting(
      tempDb,
      key: kCwOwnerSignPublicKeySetting,
      value: ownerKey.publicKeyHex,
      updatedAt: cwFixtureTime,
    );
    addLocalStaff(tempDb, id: 'st-1', name: 'Budi');
    final staffService = CwLocalStaffService(pinService: TestPinService());
    await staffService.setPersonalPin(
      db: tempDb,
      staffId: 'st-1',
      pin: '246810',
    );
    final picker = _FakePacketPicker(
      packet.bytes,
      '${directory.path}${Platform.pathSeparator}katalog.enc',
    );
    final store = _MemorySigningStore()..seedHex = 'ab' * 32;
    await pumpGate(
      tester,
      packetPicker: picker,
      staffService: staffService,
      signingStore: store,
    );
    await tester.tap(find.byKey(const Key('cw-role-cashier')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cw-unlock-keystore')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-login-staff-step')).evaluate().isNotEmpty,
    );
    await tester.tap(find.byKey(const Key('cw-staff-st-1')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('cw-pin')), '246810');
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-home')).evaluate().isNotEmpty,
    );

    expect(find.text('Terima Katalog dari O&A'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cw-home-import-catalog')));
    // Baca berkas + tulis katalog memakai IO nyata: selang-seling zona async
    // asli + pump sampai notice sukses muncul.
    for (var attempt = 0; attempt < 40; attempt++) {
      if (find.byKey(const Key('cw-home-notice')).evaluate().isNotEmpty) {
        break;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(
      tester.widget<Text>(find.byKey(const Key('cw-home-notice'))).data,
      contains('Katalog $syncBusinessDate diterapkan'),
    );
    expect(
      tempDb
          .select(
            'SELECT name FROM catalog_products WHERE id = ?',
            ['p-indomie'],
          )
          .first['name'],
      'Indomie Goreng',
    );
    expect(picker.last?.isDeleted, isTrue);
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

/// Penjaga yang selalu menolak, meniru tombol Batal pada prompt perangkat.
class _DeniedCredentialGuard implements DeviceCredentialGuard {
  @override
  Future<bool> isSupported() async => true;

  @override
  Future<void> confirm() async {
    throw const DeviceCredentialException(
      'Konfirmasi dibatalkan. Aksi tidak dijalankan.',
    );
  }
}

/// Pemilih berkas paket katalog palsu: menulis byte ke berkas sementara.
class _FakePacketPicker implements BackupFilePicker {
  _FakePacketPicker(this.bytes, this.path);

  final Uint8List bytes;
  final String path;
  StagedBackupFile? last;

  @override
  Future<StagedBackupFile?> pickBackupFile() async {
    File(path).writeAsBytesSync(bytes);
    last = StagedBackupFile(
      path: path,
      fileName: 'katalog.enc',
      sizeBytes: bytes.length,
    );
    return last;
  }
}

/// Mengisi identitas perangkat terpasang tanpa alur undangan.
void seedPairedDevice(
  Database db, {
  String? pairingSecret,
  String deviceId = 'dev-cw-1',
}) {
  final secret = pairingSecret ?? 'b' * 64;
  writeTemporarySetting(
    db,
    key: kCwDeviceIdSetting,
    value: deviceId,
    updatedAt: cwFixtureTime,
  );
  writeTemporarySetting(
    db,
    key: 'warehouse_id',
    value: 'wh-01',
    updatedAt: cwFixtureTime,
  );
  writeTemporarySetting(
    db,
    key: kCwSignPublicKeySetting,
    value: 'a' * 64,
    updatedAt: cwFixtureTime,
  );
  writeTemporarySetting(
    db,
    key: kCwPairedAtSetting,
    value: cwFixtureTime,
    updatedAt: cwFixtureTime,
  );
  writeTemporarySetting(
    db,
    key: kCwPairingSecretSetting,
    value: secret,
    updatedAt: cwFixtureTime,
  );
}

/// Menambah satu petugas lokal tanpa PIN (roster undangan).
void addLocalStaff(Database db, {required String id, required String name}) {
  db.execute(
    'INSERT INTO local_staff (id, name, role, pin_hash, pin_salt, '
    'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
    [id, name, 'cashier', '', '', cwFixtureTime, cwFixtureTime],
  );
}
