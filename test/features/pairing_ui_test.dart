import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/hex_codec.dart';
import 'package:kasir_app/core/crypto/signing_key_store.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/audit_service.dart';
import 'package:kasir_app/domain/sync/cw_pairing.dart';
import 'package:kasir_app/features/audit/audit_controller.dart';
import 'package:kasir_app/features/audit/audit_screen.dart';
import 'package:kasir_app/features/pairing/pairing_file_io.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/cw_support.dart';
import '_support.dart';

/// Berkas pasangan palsu: simpan invitation, baca balasan yang disiapkan tes.
class _CapturingPairingIo implements PairingFileIo {
  Uint8List? response;
  String? savedName;
  Uint8List? savedBytes;

  @override
  Future<PickedPairingFile?> pickPairingFile() async {
    final bytes = response;
    if (bytes == null) {
      return null;
    }
    return PickedPairingFile(name: 'balasan.pair', bytes: bytes);
  }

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

void main() {
  late Directory directory;
  late SetupResult setup;
  late AppSession session;
  final clock = Clock.fixed(DateTime.utc(2026, 12, 23, 5));

  setUp(() async {
    directory = createTestDirectory('posarus_pairing_ui');
    setup = await fastSetup(testPaths(directory));
    session = setup.session;
  });

  tearDown(() {
    if (session.isOpen) {
      session.lock();
    }
    deleteTestDirectory(directory);
  });

  testWidgets('Menu Audit membuat undangan lalu mengimpor balasan', (
    WidgetTester tester,
  ) async {
    useTallViewport(tester);
    final controller = AuditController(
      service: AuditService(session: session, clock: clock),
    );
    addTearDown(controller.dispose);
    final io = _CapturingPairingIo();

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

    await tester.tap(find.byKey(const Key('audit-pair-device')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('pairing-device-code')),
      'KSR2',
    );
    await tester.enterText(
      find.byKey(const Key('pairing-device-label')),
      'Kasir Depan',
    );
    await tester.tap(find.byKey(const Key('pairing-device-create')));
    await pumpUntil(tester, () => io.savedBytes != null);

    expect(io.savedName, 'posarus-undangan-KSR2.pair');
    final invitationBytes = io.savedBytes!;
    expect(controller.error, isNull);
    final row = session.database
        .select(
          'SELECT device_code, allowed_role, sign_public_key '
          'FROM paired_devices WHERE device_code = ?',
          ['KSR2'],
        )
        .single;
    expect(row['allowed_role'], 'cashier');
    expect(row['sign_public_key'], isNull);
    await tester.pumpAndSettle();

    final temp = openCwDb(
      '${directory.path}${Platform.pathSeparator}cashier.db',
    );
    addTearDown(temp.close);
    seedCwSettings(temp, role: 'cashier');
    final paired = await pairCwDevice(
      db: temp,
      invitationBytes: invitationBytes,
      store: _MemorySigningStore(),
      appVersion: '0.13.0-alpha',
      clock: clock,
    );
    io.response = paired.responseBytes;

    await tester.tap(find.text('Impor balasan'));
    await tester.pump();
    await pumpUntil(
      tester,
      () => find.byKey(const Key('audit-pair-confirmed')).evaluate().isNotEmpty,
    );
    expect(find.textContaining('Perangkat KSR2'), findsWidgets);
    expect(
      session.database
          .select(
            'SELECT sign_public_key FROM paired_devices WHERE device_code = ?',
            ['KSR2'],
          )
          .single['sign_public_key'],
      paired.identity.signPublicKeyHex,
    );
  });
}
