import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/hex_codec.dart';
import 'package:kasir_app/core/crypto/signing_key_store.dart';
import 'package:kasir_app/domain/services/cw_device_service.dart';
import 'package:kasir_app/domain/services/cw_environment.dart';
import 'package:kasir_app/domain/services/cw_local_staff_service.dart';
import 'package:kasir_app/domain/services/cw_temp_db_service.dart';
import 'package:kasir_app/domain/sync/cw_pairing.dart';
import 'package:kasir_app/domain/sync/pairing.dart';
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
  Uint8List? savedBytes;

  @override
  Future<PickedPairingFile?> pickPairingFile() async =>
      PickedPairingFile(name: 'undangan.pair', bytes: invitationBytes);

  @override
  Future<String?> savePairingFile({
    required String suggestedName,
    required Uint8List bytes,
  }) async {
    savedName = suggestedName;
    savedBytes = bytes;
    return suggestedName;
  }
}

void main() {
  late Directory directory;
  late Database tempDb;

  setUp(() {
    directory = createTestDirectory('posarus_cw_gate');
    tempDb = openCwDb(
      '${directory.path}${Platform.pathSeparator}cashier.db',
    );
    seedCwSettings(tempDb, role: 'cashier');
  });

  tearDown(() {
    deleteTestDirectory(directory);
  });

  Future<void> pumpGate(
    WidgetTester tester, {
    PairingFileIo? pairingIo,
    CwLocalStaffService staffService = const CwLocalStaffService(),
    bool keystoreSupported = true,
    bool Function(CwEnvironment, String)? tempExists,
  }) async {
    useTallViewport(tester);
    final sep = Platform.pathSeparator;
    final environment = CwEnvironment(
      dataDirectory: directory,
      keyStore: _FakeKeyStore(supported: keystoreSupported),
      signingStore: _MemorySigningStore(),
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
        deviceServiceFactory: (environment, temp) => CwDeviceService(
          temp: temp,
          signingStore: environment.signingStore,
          appVersion: environment.appVersion,
          staffService: staffService,
        ),
        tempExists: tempExists,
      ),
    );
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-role-cashier')).evaluate().isNotEmpty,
    );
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

    await tester.enterText(find.byKey(const Key('cw-pair-pin')), '2468');
    await tester.tap(find.byKey(const Key('cw-pair-pick')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-pair-error')).evaluate().isNotEmpty,
    );
    expect(find.textContaining('PIN pairing salah'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('cw-pair-pin')), '1357');
    await tester.tap(find.byKey(const Key('cw-pair-pick')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-pair-save')).evaluate().isNotEmpty,
    );
    expect(find.text('Perangkat KSR2 (Kasir)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cw-pair-save')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-login')).evaluate().isNotEmpty,
    );
    expect(pairingIo.savedName, 'posarus-balasan-KSR2.pair');
    expect(pairingIo.savedBytes, isNotNull);
    expect(readCwDeviceIdentity(tempDb)?.deviceCode, 'KSR2');

    await tester.tap(find.byKey(const Key('cw-staff-siti')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('cw-pin')), '2468');
    await tester.enterText(find.byKey(const Key('cw-pin-confirm')), '2468');
    await tester.tap(find.byKey(const Key('cw-create-pin')));
    await tester.pump();
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-login')).evaluate().isNotEmpty,
    );
    await tester.enterText(find.byKey(const Key('cw-pin')), '2468');
    await tester.tap(find.byKey(const Key('cw-login')));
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

    await tester.tap(find.byKey(const Key('cw-switch-staff')));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('cw-login')).evaluate().isNotEmpty,
    );
    expect(find.byKey(const Key('cw-login')), findsOneWidget);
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
    expect(
      find.textContaining('terpisah dari kata sandi'),
      findsOneWidget,
    );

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
}
