import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/device_signing.dart';
import 'package:kasir_app/core/crypto/hex_codec.dart';
import 'package:kasir_app/core/crypto/sync_envelope.dart';

void main() {
  final pairingSecret = Uint8List.fromList(List<int>.generate(32, (index) => index));
  final payload = Uint8List.fromList(
    utf8.encode(
      jsonEncode(<Object?>[
        <String, Object?>{'event_id': 'ev-1', 'qty': 25},
        <String, Object?>{'event_id': 'ev-2', 'qty': 1},
      ]),
    ),
  );

  Future<Map<String, Object?>> headerFor(List<int> secretPayload) async {
    return <String, Object?>{
      'format': kSyncEnvelopeHeaderFormat,
      'format_version': kSyncEnvelopeFormatVersion,
      'device_id': 'dev-ksr-01',
      'device_code': 'KSR1',
      'allowed_role': 'cashier',
      'warehouse_id': 'wh-01',
      'business_date': '2026-12-23',
      'event_count': 2,
      'schema_version': 1,
      'app_version': '0.13.0-alpha+12',
      'cipher_version': '4.5.6 community',
      'created_at': '2026-12-23T12:00:00.000Z',
      'payload_sha256': await syncPayloadSha256(secretPayload),
    };
  }

  test('seal/open amplop PSREV01 dengan header+payload sama', () async {
    final deviceKey = await DeviceSigningKey.generate();
    final header = await headerFor(payload);
    final codec = const SyncEnvelopeCodec();

    final envelope = await codec.seal(
      pairingSecret: pairingSecret,
      header: header,
      payload: payload,
      deviceKey: deviceKey,
    );
    expect(utf8.decode(envelope.sublist(0, 7)), kSyncEnvelopeMagic);

    final contents = await codec.open(
      envelopeBytes: envelope,
      pairingSecret: pairingSecret,
      signPublicKey: hexToBytes(deviceKey.publicKeyHex),
    );
    expect(contents.header['device_code'], 'KSR1');
    expect(contents.header['event_count'], 2);
    expect(contents.payloadSha256, header['payload_sha256']);
    expect(contents.payload, payload);
    deviceKey.destroy();
  });

  test('header/payload diubah, tanda tangan asing, dan secret salah ditolak', () async {
    final deviceKey = await DeviceSigningKey.generate();
    final header = await headerFor(payload);
    final codec = const SyncEnvelopeCodec();
    final envelope = await codec.seal(
      pairingSecret: pairingSecret,
      header: header,
      payload: payload,
      deviceKey: deviceKey,
    );

    final headerLength =
        (envelope[8] << 24) | (envelope[9] << 16) | (envelope[10] << 8) | envelope[11];
    final headerText = ascii.decode(envelope.sublist(12, 12 + headerLength));
    final versionOffset = 12 + headerText.indexOf('0.13.0-alpha+12');
    expect(versionOffset, greaterThan(12));
    final tamperedHeader = Uint8List.fromList(envelope);
    tamperedHeader[versionOffset + '0.13.0-alpha+12'.length - 1] = '3'.codeUnitAt(0);
    await expectLater(
      codec.open(
        envelopeBytes: tamperedHeader,
        pairingSecret: pairingSecret,
        signPublicKey: hexToBytes(deviceKey.publicKeyHex),
      ),
      throwsA(isA<SyncSignatureException>()),
    );

    final tamperedBody = Uint8List.fromList(envelope);
    tamperedBody[tamperedBody.length - 70] ^= 0x01;
    await expectLater(
      codec.open(
        envelopeBytes: tamperedBody,
        pairingSecret: pairingSecret,
        signPublicKey: hexToBytes(deviceKey.publicKeyHex),
      ),
      throwsA(isA<SyncSignatureException>()),
    );

    final otherKey = await DeviceSigningKey.generate();
    await expectLater(
      codec.open(
        envelopeBytes: envelope,
        pairingSecret: pairingSecret,
        signPublicKey: hexToBytes(otherKey.publicKeyHex),
      ),
      throwsA(isA<SyncSignatureException>()),
    );

    final wrongSecret = Uint8List.fromList(pairingSecret);
    wrongSecret[0] ^= 0xFF;
    await expectLater(
      codec.open(
        envelopeBytes: envelope,
        pairingSecret: wrongSecret,
        signPublicKey: hexToBytes(deviceKey.publicKeyHex),
      ),
      throwsA(isA<SyncAuthenticationException>()),
    );

    deviceKey.destroy();
    otherKey.destroy();
  });

  test('penolakan shape header, hash payload, magic, versi, dan potongan', () async {
    final deviceKey = await DeviceSigningKey.generate();
    final codec = const SyncEnvelopeCodec();
    final header = await headerFor(payload);

    final badHash = {...header, 'payload_sha256': 'a' * 64};
    await expectLater(
      codec.seal(
        pairingSecret: pairingSecret,
        header: badHash,
        payload: payload,
        deviceKey: deviceKey,
      ),
      throwsA(isA<SyncEnvelopeFormatException>()),
    );

    for (final broken in <Map<String, Object?>>[
      {...header}..remove('app_version'),
      {...header, 'device_code': 'AB1'},
      {...header, 'allowed_role': 'owner'},
      {...header, 'created_at': '2026-12-23T12:00:00.000+07:00'},
      {...header, 'business_date': '23-12-2026'},
      {...header, 'event_count': -1},
      {...header, 'schema_version': 'v1'},
      {...header, 'payload_sha256': 'A' * 64},
    ]) {
      await expectLater(
        codec.seal(
          pairingSecret: pairingSecret,
          header: broken,
          payload: payload,
          deviceKey: deviceKey,
        ),
        throwsA(isA<SyncEnvelopeFormatException>()),
      );
    }

    final envelope = await codec.seal(
      pairingSecret: pairingSecret,
      header: header,
      payload: payload,
      deviceKey: deviceKey,
    );
    final wrongMagic = Uint8List.fromList(envelope);
    wrongMagic[0] = 0x00;
    await expectLater(
      codec.open(
        envelopeBytes: wrongMagic,
        pairingSecret: pairingSecret,
        signPublicKey: hexToBytes(deviceKey.publicKeyHex),
      ),
      throwsA(isA<SyncEnvelopeFormatException>()),
    );

    final wrongVersion = Uint8List.fromList(envelope);
    wrongVersion[7] = 2;
    await expectLater(
      codec.open(
        envelopeBytes: wrongVersion,
        pairingSecret: pairingSecret,
        signPublicKey: hexToBytes(deviceKey.publicKeyHex),
      ),
      throwsA(isA<SyncEnvelopeFormatException>()),
    );

    await expectLater(
      codec.open(
        envelopeBytes: envelope.sublist(0, envelope.length - 1),
        pairingSecret: pairingSecret,
        signPublicKey: hexToBytes(deviceKey.publicKeyHex),
      ),
      throwsA(isA<SyncSignatureException>()),
    );

    await expectLater(
      codec.open(
        envelopeBytes: <int>[1, 2, 3],
        pairingSecret: pairingSecret,
        signPublicKey: hexToBytes(deviceKey.publicKeyHex),
      ),
      throwsA(isA<SyncEnvelopeFormatException>()),
    );

    deviceKey.destroy();
  });
}
