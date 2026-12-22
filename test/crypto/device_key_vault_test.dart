import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/device_key_vault.dart';

void main() {
  final binding = 'a' * 64;

  group('DeviceVaultRecord', () {
    test('membungkus dan membaca kembali DEK 32 byte', () {
      final source = List<int>.generate(32, (index) => index);
      final record = DeviceVaultRecord(binding: binding, dek: source);

      final decoded = DeviceVaultRecord.fromJsonString(record.toJsonString());

      expect(decoded.binding, binding);
      expect(decoded.dek, source);
      record.dispose();
      decoded.dispose();
      expect(source.first, 0);
    });

    test('menolak pengikat yang bukan 64 hex', () {
      expect(
        () => DeviceVaultRecord(
          binding: 'bukan-hex',
          dek: List<int>.filled(32, 1),
        ),
        throwsA(isA<DeviceVaultException>()),
      );
    });

    test('menolak panjang DEK selain 32 byte', () {
      expect(
        () => DeviceVaultRecord(binding: binding, dek: List<int>.filled(31, 1)),
        throwsA(isA<DeviceVaultException>()),
      );
    });

    test('menolak versi, JSON, dan base64 yang tidak valid', () {
      expect(
        () => DeviceVaultRecord.fromJsonString(
          jsonEncode(<String, Object?>{
            'version': 2,
            'binding': binding,
            'dek': base64Encode(List<int>.filled(32, 1)),
          }),
        ),
        throwsA(isA<DeviceVaultException>()),
      );
      expect(
        () => DeviceVaultRecord.fromJsonString('bukan-json'),
        throwsA(isA<DeviceVaultException>()),
      );
      expect(
        () => DeviceVaultRecord.fromJsonString(
          jsonEncode(<String, Object?>{
            'version': 1,
            'binding': binding,
            'dek': '***',
          }),
        ),
        throwsA(isA<DeviceVaultException>()),
      );
    });

    test('dispose benar-benar menghapus buffer DEK', () {
      final record = DeviceVaultRecord(
        binding: binding,
        dek: List<int>.filled(32, 7),
      );
      record.dispose();
      expect(record.dek.every((value) => value == 0), isTrue);
    });
  });

  group('deviceVaultBindingForAuthMeta', () {
    test('deterministik dan berubah saat isi auth_meta berubah', () async {
      final directory = Directory.systemTemp.createTempSync('posarus_binding_');
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File(
        '${directory.path}${Platform.pathSeparator}auth_meta.json',
      );

      await file.writeAsString('{"schema_version":1}');
      final first = await deviceVaultBindingForAuthMeta(file.path);
      final second = await deviceVaultBindingForAuthMeta(file.path);
      expect(first, second);
      expect(first, matches(RegExp(r'^[0-9a-f]{64}$')));

      await file.writeAsString('{"schema_version":1,"berubah":true}');
      final changed = await deviceVaultBindingForAuthMeta(file.path);
      expect(changed, isNot(first));
    });

    test('berkas tidak ada menjadi DeviceVaultException', () async {
      expect(
        () => deviceVaultBindingForAuthMeta(
          '${Directory.systemTemp.path}${Platform.pathSeparator}tidak_ada.json',
        ),
        throwsA(isA<DeviceVaultException>()),
      );
    });
  });

  group('DisabledDeviceKeyVault', () {
    test('selalu tidak tersedia dan tidak menyimpan apa pun', () async {
      const vault = DisabledDeviceKeyVault();
      expect(await vault.isSupported(), isFalse);
      expect(await vault.isOptedIn(), isFalse);
      expect(await vault.hasEntry(), isFalse);
      expect(await vault.read(), isNull);
      await vault.setOptedIn(true);
      await vault.clear();
      expect(
        () => vault.store(binding: binding, dek: List<int>.filled(32, 1)),
        throwsA(isA<DeviceVaultException>()),
      );
    });
  });
}
