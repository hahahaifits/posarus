import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/cw_temp_db_service.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('posarus_cw_temp_db_test_');
  });

  tearDown(() {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });

  test('Keystore berkas temp C&W tidak meminta biometrik', () {
    // `toMap()` mengirim nilai sebagai teks ke channel Android.
    final options = kCwKeystoreAndroidOptions.toMap();
    expect(options['enforceBiometrics'], 'false');
    expect(options['requireBiometricsPerOperation'], 'false');
  });

  test('openWithKeystore menyimpan DEK per peran dan membuka ulang', () async {
    final store = _FakeKeyStore();
    final first = await openCwTempWithKeystore(
      dataDirectory: dir,
      role: 'cashier',
      keyStore: store,
    );

    expect(store.deks.keys, contains('cashier'));
    expect((store.deks['cashier'] as String).length, 64);
    expect(cwTempPathExists(first), isTrue);
    expect(
      first.database
          .select('SELECT value FROM local_settings WHERE "key" = ?', [
            'allowed_role',
          ])
          .first['value'],
      'cashier',
    );

    first.close();
    final second = await openCwTempWithKeystore(
      dataDirectory: dir,
      role: 'cashier',
      keyStore: store,
    );
    addTearDown(second.close);
    expect(second.path, first.path);
    expect(
      second.database.select("SELECT COUNT(*) AS c FROM local_settings").first['c'],
      greaterThanOrEqualTo(1),
    );
    expect(store.writes, 1, reason: 'DEK tidak ditulis ulang saat cocok.');
  });

  test('dua berkas temp memakai DEK berbeda', () async {
    final store = _FakeKeyStore();
    final cashier = await openCwTempWithKeystore(
      dataDirectory: dir,
      role: 'cashier',
      keyStore: store,
    );
    addTearDown(cashier.close);
    final warehouse = await openCwTempWithKeystore(
      dataDirectory: dir,
      role: 'warehouse',
      keyStore: store,
    );
    addTearDown(warehouse.close);

    expect(store.deks.keys.toSet(), {'cashier', 'warehouse'});
    expect(store.deks['cashier'], isNot(store.deks['warehouse']));
    expect(cashier.path, endsWith('cashier.db'));
    expect(warehouse.path, endsWith('warehouse.db'));
    expect(cashier.path, isNot(warehouse.path));
  });

  test('openWithPassword menurunkan DEK yang sama dari kata sandi', () async {
    final first = await openCwTempWithPassword(
      dataDirectory: dir,
      role: 'warehouse',
      password: 'kata-sandi-perangkat',
    );
    expect(cwTempSaltPath(dir, 'warehouse'), isNotEmpty);
    expect(File(cwTempSaltPath(dir, 'warehouse')).existsSync(), isTrue);
    final saltText =
        File(cwTempSaltPath(dir, 'warehouse')).readAsStringSync().trim();
    expect(saltText, matches(RegExp(r'^[0-9a-f]{32}$')));
    first.close();

    final second = await openCwTempWithPassword(
      dataDirectory: dir,
      role: 'warehouse',
      password: 'kata-sandi-perangkat',
    );
    addTearDown(second.close);
    expect(second.path, first.path);
  });

  test('kata sandi salah tidak membuka berkas temp', () async {
    final first = await openCwTempWithPassword(
      dataDirectory: dir,
      role: 'warehouse',
      password: 'kata-sandi-perangkat',
    );
    first.close();

    await expectLater(
      openCwTempWithPassword(
        dataDirectory: dir,
        role: 'warehouse',
        password: 'kata-sandi-lain',
      ),
      throwsA(isA<SqliteException>()),
    );
  });

  test('berkas temp berperan lain tidak dibuka diam-diam', () async {
    final store = _FakeKeyStore();
    final cashier = await openCwTempWithKeystore(
      dataDirectory: dir,
      role: 'cashier',
      keyStore: store,
    );
    final cashierPath = cashier.path;
    final warehousePath = cwTempDbPath(dir, 'warehouse');
    cashier.close();
    File(cashierPath).renameSync(warehousePath);
    store.deks['warehouse'] = store.deks['cashier'] as String;

    await expectLater(
      openCwTempWithKeystore(
        dataDirectory: dir,
        role: 'warehouse',
        keyStore: store,
      ),
      throwsA(isA<CwTempDbException>()),
    );
  });

  test('peran tak dikenal dan Keystore tak tersedia ditolak', () async {
    await expectLater(
      openCwTempWithKeystore(
        dataDirectory: dir,
        role: 'owner',
        keyStore: _FakeKeyStore(),
      ),
      throwsA(isA<CwTempDbException>()),
    );
    await expectLater(
      openCwTempWithKeystore(
        dataDirectory: dir,
        role: 'cashier',
        keyStore: _UnsupportedKeyStore(),
      ),
      throwsA(isA<CwTempDbException>()),
    );
    expect(() => cwTempDbPath(dir, 'owner'), throwsA(isA<CwTempDbException>()));
  });
}

bool cwTempPathExists(CwTempDb temp) => File(temp.path).existsSync();

final class _FakeKeyStore implements CwTempKeyStore {
  final Map<String, String> deks = <String, String>{};
  int writes = 0;

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<String?> readDek(String role) async => deks[role];

  @override
  Future<void> writeDek(String role, String dekHex) async {
    deks[role] = dekHex;
    writes += 1;
  }

  @override
  Future<void> clearDek(String role) async {
    deks.remove(role);
  }
}

final class _UnsupportedKeyStore implements CwTempKeyStore {
  @override
  Future<bool> isSupported() async => false;

  @override
  Future<String?> readDek(String role) async => null;

  @override
  Future<void> writeDek(String role, String dekHex) async {}

  @override
  Future<void> clearDek(String role) async {}
}
