import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/hex_codec.dart';
import 'package:kasir_app/core/crypto/pairing_envelope.dart';

const String _createdAt = '2026-12-23T05:00:00.000Z';
final String _deviceId = '01a2a112-e5e0-71b3-ab42-855a3b57adaa';
final String _publicKey = 'a' * 64;

DevicePairingInvitation _invitation({List<int>? secret}) =>
    DevicePairingInvitation(
      deviceId: _deviceId,
      deviceCode: 'GDG1',
      allowedRole: 'warehouse',
      warehouseId: '01a2a200-0000-7000-8000-000000000001',
      deviceLabel: 'Gudang 1',
      pairingSecret: secret ?? List<int>.generate(32, (index) => index),
      createdAt: _createdAt,
    );

void main() {
  test('undangan tersegel dan terbaca lengkap', () {
    final invitation = _invitation();
    final bytes = encodePairingInvitation(invitation);
    expect(String.fromCharCodes(bytes.sublist(0, 8)), 'PSRPAIR1');

    final decoded = decodePairingInvitation(bytes);
    expect(decoded.deviceId, _deviceId);
    expect(decoded.deviceCode, 'GDG1');
    expect(decoded.allowedRole, 'warehouse');
    expect(decoded.warehouseId, invitation.warehouseId);
    expect(decoded.deviceLabel, 'Gudang 1');
    expect(decoded.createdAt, _createdAt);
    expect(decoded.pairingSecret, invitation.pairingSecret);

    final header = readPairingFileBody(bytes);
    expect(header['format'], kPairingInvitationFormat);
    expect(header['device_code'], 'GDG1');
    invitation.pairingSecret.fillRange(0, 32, 0);
  });

  test('balasan sah lolos HMAC dan membawa kunci publik', () async {
    final invitation = _invitation();
    final bytes = await encodePairingResponse(
      invitation: invitation,
      signPublicKeyHex: _publicKey,
      respondedAt: '2026-12-23T05:10:00.000Z',
      appVersion: '0.14.0-alpha',
    );
    expect(String.fromCharCodes(bytes.sublist(0, 8)), 'PSRPAIR2');

    final header = readPairingFileBody(bytes);
    expect(header['format'], kPairingResponseFormat);
    expect(header['hmac_sha256'], isA<String>());

    final confirmed = await decodePairingResponse(
      fileBytes: bytes,
      pairingSecret: invitation.pairingSecret,
    );
    expect(confirmed.deviceId, _deviceId);
    expect(confirmed.deviceCode, 'GDG1');
    expect(confirmed.allowedRole, 'warehouse');
    expect(confirmed.signPublicKeyHex, _publicKey);
    expect(confirmed.respondedAt, '2026-12-23T05:10:00.000Z');
    expect(confirmed.appVersion, '0.14.0-alpha');
  });

  test('pairing_secret lain gagal pada HMAC', () async {
    final invitation = _invitation();
    final bytes = await encodePairingResponse(
      invitation: invitation,
      signPublicKeyHex: _publicKey,
      respondedAt: '2026-12-23T05:10:00.000Z',
      appVersion: '0.14.0-alpha',
    );
    await expectLater(
      decodePairingResponse(
        fileBytes: bytes,
        pairingSecret: List<int>.filled(32, 7),
      ),
      throwsA(isA<PairingAuthenticationException>()),
    );
  });

  test('balasan yang diubah ditolak HMAC', () async {
    final invitation = _invitation();
    final bytes = await encodePairingResponse(
      invitation: invitation,
      signPublicKeyHex: _publicKey,
      respondedAt: '2026-12-23T05:10:00.000Z',
      appVersion: '0.14.0-alpha',
    );
    final tampered = Uint8List.fromList(bytes);
    final needle = utf8.encode('0.14.0-alpha');
    final at = _indexOf(tampered, needle);
    expect(at, greaterThan(0));
    tampered[at] = 0x39; // '9' menggantikan '0' pada app_version.
    await expectLater(
      decodePairingResponse(
        fileBytes: tampered,
        pairingSecret: invitation.pairingSecret,
      ),
      throwsA(isA<PairingAuthenticationException>()),
    );
  });

  test('berkas asing, versi salah, dan body cacat ditolak', () {
    final invitation = _invitation();
    final bytes = encodePairingInvitation(invitation);
    expect(
      () => decodePairingInvitation([...bytes.sublist(0, 7), 0x31]),
      throwsA(isA<PairingFormatException>()),
    );
    expect(
      () => readPairingFileBody(bytes),
      returnsNormally,
    );

    final wrongVersion = Uint8List.fromList(bytes);
    wrongVersion[8] = 2;
    expect(
      () => decodePairingInvitation(wrongVersion),
      throwsA(isA<PairingFormatException>()),
    );

    final wrongMagic = Uint8List.fromList(bytes);
    wrongMagic.setAll(0, utf8.encode('PSREV01'));
    expect(
      () => decodePairingInvitation(wrongMagic),
      throwsA(isA<PairingFormatException>()),
    );
    expect(
      () => readPairingFileBody(wrongMagic),
      throwsA(isA<PairingFormatException>()),
    );

    expect(
      () => decodePairingInvitation(bytes.sublist(0, bytes.length - 1)),
      throwsA(isA<PairingFormatException>()),
    );
  });

  test('field wajib salah ditolak sebelum berkas ditulis', () async {
    expect(
      () => encodePairingInvitation(
        DevicePairingInvitation(
          deviceId: _deviceId,
          deviceCode: 'GD',
          allowedRole: 'warehouse',
          warehouseId: 'wh-01',
          deviceLabel: null,
          pairingSecret: List<int>.filled(32, 1),
          createdAt: _createdAt,
        ),
      ),
      throwsA(isA<PairingFormatException>()),
    );
    expect(
      () => encodePairingInvitation(
        DevicePairingInvitation(
          deviceId: _deviceId,
          deviceCode: 'ADM1',
          allowedRole: 'admin',
          warehouseId: 'wh-01',
          deviceLabel: null,
          pairingSecret: List<int>.filled(32, 1),
          createdAt: _createdAt,
        ),
      ),
      throwsA(isA<PairingFormatException>()),
    );
    expect(
      () => encodePairingInvitation(
        DevicePairingInvitation(
          deviceId: _deviceId,
          deviceCode: 'KSR1',
          allowedRole: 'cashier',
          warehouseId: 'wh-01',
          deviceLabel: null,
          pairingSecret: List<int>.filled(16, 1),
          createdAt: _createdAt,
        ),
      ),
      throwsA(isA<PairingFormatException>()),
    );
    await expectLater(
      encodePairingResponse(
        invitation: _invitation(),
        signPublicKeyHex: 'x' * 64,
        respondedAt: _createdAt,
        appVersion: '0.14.0-alpha',
      ),
      throwsA(isA<PairingFormatException>()),
    );
  });

  test('kunci publik hex huruf besar ditolak', () async {
    await expectLater(
      encodePairingResponse(
        invitation: _invitation(),
        signPublicKeyHex: 'A' * 64,
        respondedAt: _createdAt,
        appVersion: '0.14.0-alpha',
      ),
      throwsA(isA<PairingFormatException>()),
    );
    expect(hexToBytes('ab'), [0xab]);
  });
}

int _indexOf(List<int> haystack, List<int> needle) {
  for (var index = 0; index <= haystack.length - needle.length; index++) {
    var found = true;
    for (var offset = 0; offset < needle.length; offset++) {
      if (haystack[index + offset] != needle[offset]) {
        found = false;
        break;
      }
    }
    if (found) {
      return index;
    }
  }
  return -1;
}
