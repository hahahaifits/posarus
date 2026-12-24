import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/signing_key_store.dart';
import 'package:kasir_app/core/db/temp/temp_database.dart';
import 'package:kasir_app/domain/services/cw_device_service.dart';
import 'package:kasir_app/domain/services/cw_environment.dart';
import 'package:kasir_app/domain/services/cw_temp_db_service.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory dir;
  late _MemorySigningStore signingStore;
  late _FakeKeyStore keyStore;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('posarus_cw_environment_test_');
    signingStore = _MemorySigningStore(seedHex: 'ab' * 32);
    keyStore = _FakeKeyStore();
  });

  tearDown(() {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });

  CwEnvironment environment() => CwEnvironment(
    dataDirectory: dir,
    keyStore: keyStore,
    signingStore: signingStore,
    appVersion: '0.14.2-alpha',
  );

  test('forgetCwPairing menghapus berkas temp, salt, seed, dan DEK', () async {
    final temp = await openCwTempWithPassword(
      dataDirectory: dir,
      role: 'cashier',
      password: 'rahasia1',
    );
    temp.close();
    keyStore.deks['cashier'] = 'aa' * 32;
    final dbPath = cwTempDbPath(dir, 'cashier');
    final saltPath = cwTempSaltPath(dir, 'cashier');
    File('$dbPath-wal').writeAsStringSync('wal');
    File('$dbPath-shm').writeAsStringSync('shm');
    expect(File(dbPath).existsSync(), isTrue);
    expect(File(saltPath).existsSync(), isTrue);

    final summary = await forgetCwPairing(environment(), role: 'cashier');

    expect(File(dbPath).existsSync(), isFalse);
    expect(File('$dbPath-wal').existsSync(), isFalse);
    expect(File('$dbPath-shm').existsSync(), isFalse);
    expect(File(saltPath).existsSync(), isFalse);
    expect(signingStore.seedHex, isNull);
    expect(keyStore.deks.containsKey('cashier'), isFalse);
    expect(keyStore.cleared, ['cashier']);
    expect(summary.seedCleared, isTrue);
    expect(summary.remainingRoles, isEmpty);
  });

  test('forgetCwPairing hanya menyentuh berkas peran yang dipilih', () async {
    final cashier = await openCwTempWithPassword(
      dataDirectory: dir,
      role: 'cashier',
      password: 'rahasia1',
    );
    cashier.close();
    final warehouse = await openCwTempWithPassword(
      dataDirectory: dir,
      role: 'warehouse',
      password: 'rahasia2',
    );
    warehouse.close();

    final summary = await forgetCwPairing(environment(), role: 'cashier');

    expect(File(cwTempDbPath(dir, 'cashier')).existsSync(), isFalse);
    expect(File(cwTempDbPath(dir, 'warehouse')).existsSync(), isTrue);
    expect(File(cwTempSaltPath(dir, 'warehouse')).existsSync(), isTrue);
    // Seed dipakai bersama: peran Gudang yang masih terpasang tetap bisa
    // menandatangani amplop, jadi seed tidak boleh ikut dihapus.
    expect(summary.seedCleared, isFalse);
    expect(summary.remainingRoles, ['warehouse']);
    expect(signingStore.seedHex, isNotNull);
  });

  test('dropStalePairing membuang identitas bila seed perangkat hilang', () async {
    final temp = await openCwTempWithPassword(
      dataDirectory: dir,
      role: 'cashier',
      password: 'rahasia1',
    );
    seedIdentity(temp.database);
    final service = CwDeviceService(
      temp: temp,
      signingStore: signingStore,
      appVersion: '0.14.2-alpha',
    );
    expect(service.device(), isNotNull);

    signingStore.seedHex = null;
    expect(await service.dropStalePairing(), isTrue);
    expect(service.device(), isNull);
    temp.close();
  });

  test('dropStalePairing membiarkan identitas saat seed masih ada', () async {
    final temp = await openCwTempWithPassword(
      dataDirectory: dir,
      role: 'cashier',
      password: 'rahasia1',
    );
    seedIdentity(temp.database);
    final service = CwDeviceService(
      temp: temp,
      signingStore: signingStore,
      appVersion: '0.14.2-alpha',
    );

    expect(await service.dropStalePairing(), isFalse);
    expect(service.device(), isNotNull);
    temp.close();
  });

  test('verifyCwDevicePassword menerima kata sandi benar dan menolak salah', () async {
    final temp = await openCwTempWithPassword(
      dataDirectory: dir,
      role: 'cashier',
      password: 'rahasia1',
    );
    temp.close();

    await verifyCwDevicePassword(
      dataDirectory: dir,
      role: 'cashier',
      password: 'rahasia1',
    );

    await expectLater(
      verifyCwDevicePassword(
        dataDirectory: dir,
        role: 'cashier',
        password: 'salah123',
      ),
      throwsA(isA<CwTempDbException>()),
    );
    await expectLater(
      verifyCwDevicePassword(
        dataDirectory: dir,
        role: 'cashier',
        password: '',
      ),
      throwsA(isA<CwTempDbException>()),
    );
  });
}

/// Menulis identitas pairing lengkap ke `local_settings` berkas temp.
void seedIdentity(Database db) {
  const stamp = '2026-12-24T00:00:00.000Z';
  const values = <String, String>{
    'device_id': 'dev-1',
    'device_code': 'KSR1',
    'warehouse_id': 'wh-1',
    'allowed_role': 'cashier',
    'sign_public_key': 'abababababababababababababababababababababababababababababababab',
    'paired_at': stamp,
    'pairing_secret': 'cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd',
  };
  for (final entry in values.entries) {
    writeTemporarySetting(
      db,
      key: entry.key,
      value: entry.value,
      updatedAt: stamp,
    );
  }
}

class _MemorySigningStore implements DeviceSigningKeyStore {
  _MemorySigningStore({this.seedHex});

  String? seedHex;

  @override
  Future<String?> readSeedHex() async => seedHex;

  @override
  Future<void> writeSeed(List<int> seed) async {
    seedHex = seed.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  @override
  Future<void> clear() async {
    seedHex = null;
  }
}

class _FakeKeyStore implements CwTempKeyStore {
  final deks = <String, String>{};
  final cleared = <String>[];

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<String?> readDek(String role) async => deks[role];

  @override
  Future<void> writeDek(String role, String dekHex) async {
    deks[role] = dekHex;
  }

  @override
  Future<void> clearDek(String role) async {
    deks.remove(role);
    cleared.add(role);
  }
}
