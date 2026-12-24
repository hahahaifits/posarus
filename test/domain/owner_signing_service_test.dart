import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/device_signing.dart';
import 'package:kasir_app/core/crypto/hex_codec.dart';
import 'package:kasir_app/core/crypto/signing_key_store.dart';
import 'package:kasir_app/domain/services/owner_signing_service.dart';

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
  test('identitas O&A dibuat sekali lalu dibaca tanpa kunci baru', () async {
    final store = _MemorySigningStore();
    final service = OwnerSigningService(store: store);
    expect(await service.existingIdentity(), isNull);

    final created = await service.ensureIdentity();
    expect(created.publicKeyHex.length, 64);
    expect(isLowerHex(created.publicKeyHex), isTrue);
    expect(
      created.fingerprint,
      await devicePublicKeyFingerprint(created.publicKeyHex),
    );

    final again = await service.ensureIdentity();
    expect(again.publicKeyHex, created.publicKeyHex);
    expect(again.fingerprint, created.fingerprint);

    final existing = await service.existingIdentity();
    expect(existing?.publicKeyHex, created.publicKeyHex);
    expect(store.seedHex, isNotNull);
    expect(store.seedHex!.length, 64);
  });

  test('seed O&A tersimpan bisa dipulihkan menjadi kunci yang sama', () async {
    final store = _MemorySigningStore();
    final service = OwnerSigningService(store: store);
    final created = await service.ensureIdentity();

    final key = await service.ensureKey();
    expect(key.publicKeyHex, created.publicKeyHex);
    key.destroy();
    expect(key.seedHex, '00' * kDeviceSeedLengthBytes);
  });
}
