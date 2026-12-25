import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/hex_codec.dart';
import 'package:kasir_app/core/crypto/signing_key_store.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/domain/sync/cw_pairing.dart';
import 'package:kasir_app/domain/sync/pairing.dart';

import '../_support.dart';
import '../cw_support.dart';
import 'sync_support.dart';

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
  late Directory dir;
  final clock = Clock.fixed(DateTime.utc(2026, 12, 23, 5));

  setUp(() {
    dir = Directory.systemTemp.createTempSync('posarus_cw_owner_key_');
  });

  tearDown(() {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });

  test('kunci publik O&A undangan disimpan perangkat C&W', () async {
    final db = openDomainDb();
    addTearDown(db.close);
    seedSyncVector(db);
    final temp = openCwDb('${dir.path}${Platform.pathSeparator}warehouse.db');
    addTearDown(temp.close);
    seedCwSettings(temp, role: 'warehouse');
    final ownerKey = 'd' * 64;

    final file = await createPairingInvitation(
      db,
      deviceCode: 'GDG2',
      allowedRole: 'warehouse',
      warehouseId: 'wh-01',
      pairingPin: '1357',
      pinService: const TestPinService(),
      ownerSignPublicKeyHex: ownerKey,
      clock: clock,
    );
    expect(file.invitation.ownerSignPublicKeyHex, ownerKey);

    final paired = await pairCwDevice(
      db: temp,
      invitationBytes: file.fileBytes,
      pairingPin: '1357',
      pinService: const TestPinService(),
      store: _MemorySigningStore(),
      appVersion: '1.3.0-test',
      clock: clock,
    );
    expect(readCwOwnerSignPublicKeyHex(temp), ownerKey);

    // Undangan baru tanpa kunci O&A (mis. berkas lama) membuang kunci lama:
    // paket katalog berikutnya ditandatangani kunci yang tidak dikenal lagi.
    final reexport = await exportPairingInvitation(
      db,
      deviceId: paired.identity.deviceId,
      pairingPin: '2468',
      pinService: const TestPinService(),
      clock: clock,
    );
    expect(reexport.invitation.ownerSignPublicKeyHex, isNull);
    await pairCwDevice(
      db: temp,
      invitationBytes: reexport.fileBytes,
      pairingPin: '2468',
      pinService: const TestPinService(),
      store: _MemorySigningStore(),
      appVersion: '1.3.0-test',
      clock: clock,
    );
    expect(readCwOwnerSignPublicKeyHex(temp), isNull);

    clearCwPairingIdentity(temp);
    expect(readCwOwnerSignPublicKeyHex(temp), isNull);
    expect(readCwPairingSecretHex(temp), isNull);
  });
}
