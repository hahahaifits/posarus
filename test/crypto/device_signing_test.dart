import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/device_signing.dart';
import 'package:kasir_app/core/crypto/hex_codec.dart';

void main() {
  final seed = Uint8List.fromList(List<int>.generate(32, (index) => index));

  test('seed salah ditolak, kunci baru berbentuk hex 64 karakter', () async {
    await expectLater(
      DeviceSigningKey.fromSeed(List<int>.filled(31, 7)),
      throwsA(isA<DeviceSigningException>()),
    );

    final key = await DeviceSigningKey.generate();
    expect(key.publicKeyHex.length, 64);
    expect(isLowerHex(key.publicKeyHex), isTrue);
    expect(hexToBytes(key.publicKeyHex).length, kDevicePublicKeyLengthBytes);
    expect(key.seedHex.length, 64);
    key.destroy();
    expect(key.seedHex, '00' * kDeviceSeedLengthBytes);
    await expectLater(
      key.sign(<int>[1, 2, 3]),
      throwsA(isA<DeviceSigningException>()),
    );
    expect(key.publicKeyHex.length, 64);
  });

  test('sign/verify Ed25519 dan penolakan input rusak', () async {
    final key = await DeviceSigningKey.fromSeed(seed);
    final message = List<int>.from('peristiwa-1'.codeUnits);
    final signature = await key.sign(message);

    expect(signature.length, kDeviceSignatureLengthBytes);
    expect(
      await verifyDeviceSignature(
        message: message,
        signature: signature,
        publicKey: hexToBytes(key.publicKeyHex),
      ),
      isTrue,
    );

    final tamperedMessage = List<int>.from('peristiwa-2'.codeUnits);
    expect(
      await verifyDeviceSignature(
        message: tamperedMessage,
        signature: signature,
        publicKey: hexToBytes(key.publicKeyHex),
      ),
      isFalse,
    );

    final tamperedSignature = Uint8List.fromList(signature);
    tamperedSignature[0] ^= 0xFF;
    expect(
      await verifyDeviceSignature(
        message: message,
        signature: tamperedSignature,
        publicKey: hexToBytes(key.publicKeyHex),
      ),
      isFalse,
    );

    final other = await DeviceSigningKey.generate();
    expect(
      await verifyDeviceSignature(
        message: message,
        signature: signature,
        publicKey: hexToBytes(other.publicKeyHex),
      ),
      isFalse,
    );
    other.destroy();

    expect(
      await verifyDeviceSignature(
        message: message,
        signature: signature.sublist(0, 63),
        publicKey: hexToBytes(key.publicKeyHex),
      ),
      isFalse,
    );
    expect(
      await verifyDeviceSignature(
        message: message,
        signature: signature,
        publicKey: hexToBytes(key.publicKeyHex).sublist(0, 31),
      ),
      isFalse,
    );
    key.destroy();
  });

  test('sidik jari kunci publik stabil dan menolak bentuk salah', () async {
    final key = await DeviceSigningKey.fromSeed(seed);
    final fingerprint = await devicePublicKeyFingerprint(key.publicKeyHex);
    expect(
      fingerprint,
      matches(RegExp(r'^[0-9a-f]{4}(-[0-9a-f]{4}){7}$')),
    );
    expect(
      await devicePublicKeyFingerprint(key.publicKeyHex),
      fingerprint,
    );
    expect(
      await devicePublicKeyFingerprint('b' * 64),
      isNot(fingerprint),
    );
    await expectLater(
      devicePublicKeyFingerprint('a' * 63),
      throwsA(isA<DeviceSigningException>()),
    );
    await expectLater(
      devicePublicKeyFingerprint('A' * 64),
      throwsA(isA<DeviceSigningException>()),
    );
    key.destroy();
  });
}
