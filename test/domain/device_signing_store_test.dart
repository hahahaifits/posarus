import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/device_signing.dart';
import 'package:kasir_app/core/crypto/hex_codec.dart';
import 'package:kasir_app/core/crypto/signing_key_store.dart';
import 'package:kasir_app/domain/services/flutter_secure_storage_device_signing_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('seed tersimpan dan terbaca utuh', () async {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    final store = FlutterSecureStorageDeviceSigningStore();
    expect(await store.readSeedHex(), isNull);

    final key = await DeviceSigningKey.generate();
    addTearDown(key.destroy);
    await writeDeviceSigningKey(store, key);
    final hex = await store.readSeedHex();
    expect(hex, key.seedHex);

    final loaded = await readDeviceSigningKey(store);
    expect(loaded, isNotNull);
    expect(loaded!.publicKeyHex, key.publicKeyHex);
    loaded.destroy();
  });

  test('clear menghapus seed', () async {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    final store = FlutterSecureStorageDeviceSigningStore();
    final key = await DeviceSigningKey.generate();
    addTearDown(key.destroy);
    await writeDeviceSigningKey(store, key);
    await store.clear();
    expect(await store.readSeedHex(), isNull);
  });

  test('seed cacat dan panjang salah ditolak', () async {
    FlutterSecureStorage.setMockInitialValues(<String, String>{
      kDeviceSigningSeedKey: 'a' * 63,
    });
    final store = FlutterSecureStorageDeviceSigningStore();
    await expectLater(
      store.readSeedHex(),
      throwsA(isA<DeviceSigningStoreException>()),
    );

    FlutterSecureStorage.setMockInitialValues(<String, String>{
      kDeviceSigningSeedKey: 'A' * 64,
    });
    await expectLater(
      store.readSeedHex(),
      throwsA(isA<DeviceSigningStoreException>()),
    );

    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    await expectLater(
      FlutterSecureStorageDeviceSigningStore().writeSeed(List<int>.filled(31, 1)),
      throwsA(isA<DeviceSigningStoreException>()),
    );
  });

  test('nilai hex tersimpan huruf kecil', () async {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    final store = FlutterSecureStorageDeviceSigningStore();
    final seed = List<int>.generate(32, (index) => index);
    await store.writeSeed(seed);
    expect(await store.readSeedHex(), bytesToHex(seed));
  });
}
