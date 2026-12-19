/// HKDF-SHA256 untuk memisahkan KEK dan Auth Key.
///
/// KEK membungkus DEK database, sedangkan Auth Key dipakai untuk metadata
/// autentikasi. Keduanya memakai label `info` berbeda.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../errors.dart';

/// Label `info` HKDF untuk KEK (pembungkus DEK).
const String kKekInfoLabel = 'posarus/kek/v1';

/// Label `info` HKDF untuk Auth Key.
const String kAuthInfoLabel = 'posarus/auth/v1';

/// Panjang keluaran kunci turunan HKDF dalam byte.
const int kHkdfKeyLengthBytes = 32;

/// Kesalahan parameter/algoritma HKDF.
class HkdfException extends CoreException {
  const HkdfException(super.message);
}

/// Hasil pemisahan master key menjadi KEK dan Auth Key.
class HkdfKeys {
  HkdfKeys({required List<int> kek, required List<int> authKey})
    : kek = Uint8List.fromList(kek),
      authKey = Uint8List.fromList(authKey) {
    if (this.kek.length != kHkdfKeyLengthBytes) {
      throw const HkdfException('Panjang KEK harus 32 byte.');
    }
    if (this.authKey.length != kHkdfKeyLengthBytes) {
      throw const HkdfException('Panjang Auth Key harus 32 byte.');
    }
  }

  /// Kunci pembungkus DEK.
  final Uint8List kek;

  /// Kunci untuk metadata autentikasi.
  final Uint8List authKey;
}

/// Melakukan langkah HKDF-Extract (RFC 5869) dengan HMAC-SHA256.
Future<Uint8List> hkdfExtract({
  required List<int> ikm,
  List<int> salt = const <int>[],
}) async {
  if (ikm.isEmpty) {
    throw ArgumentError('IKM tidak boleh kosong.');
  }
  final ikmCopy = Uint8List.fromList(ikm);
  try {
    final mac = await Hmac.sha256().calculateMac(
      ikmCopy,
      secretKey: SecretKey(salt),
    );
    return Uint8List.fromList(mac.bytes);
  } on Object {
    throw const HkdfException('HKDF-Extract gagal.');
  } finally {
    ikmCopy.fillRange(0, ikmCopy.length, 0);
  }
}

/// Melakukan langkah HKDF-Expand (RFC 5869) dengan HMAC-SHA256.
Future<Uint8List> hkdfExpand({
  required List<int> prk,
  List<int> info = const <int>[],
  int outputLength = kHkdfKeyLengthBytes,
}) async {
  if (prk.length < kHkdfKeyLengthBytes) {
    throw ArgumentError('PRK minimal 32 byte.');
  }
  if (outputLength < 1 || outputLength > 255 * 32) {
    throw ArgumentError('Panjang output HKDF tidak valid.');
  }

  final prkCopy = Uint8List.fromList(prk);
  final output = Uint8List(outputLength);
  var previous = Uint8List(0);
  try {
    final hmac = Hmac.sha256();
    var offset = 0;
    for (var counter = 1; offset < outputLength; counter++) {
      final block = Uint8List(previous.length + info.length + 1);
      try {
        block.setAll(0, previous);
        block.setAll(previous.length, info);
        block[block.length - 1] = counter;
        final mac = await hmac.calculateMac(
          block,
          secretKey: SecretKey(prkCopy),
        );
        previous.fillRange(0, previous.length, 0);
        previous = Uint8List.fromList(mac.bytes);
        final count = (outputLength - offset) < previous.length
            ? outputLength - offset
            : previous.length;
        output.setRange(offset, offset + count, previous);
        offset += count;
      } finally {
        block.fillRange(0, block.length, 0);
      }
    }
    return output;
  } on Object {
    output.fillRange(0, output.length, 0);
    throw const HkdfException('HKDF-Expand gagal.');
  } finally {
    previous.fillRange(0, previous.length, 0);
    prkCopy.fillRange(0, prkCopy.length, 0);
  }
}

/// Menjalankan HKDF-SHA256 lengkap (extract lalu expand).
Future<Uint8List> hkdfSha256({
  required List<int> ikm,
  List<int> salt = const <int>[],
  List<int> info = const <int>[],
  int outputLength = kHkdfKeyLengthBytes,
}) async {
  if (ikm.isEmpty) {
    throw ArgumentError('IKM tidak boleh kosong.');
  }
  if (outputLength < 1 || outputLength > 255 * 32) {
    throw ArgumentError('Panjang output HKDF tidak valid.');
  }
  final prk = await hkdfExtract(ikm: ikm, salt: salt);
  try {
    return await hkdfExpand(prk: prk, info: info, outputLength: outputLength);
  } finally {
    prk.fillRange(0, prk.length, 0);
  }
}

/// Menurunkan KEK dan Auth Key dari [masterKey] yang sama.
///
/// KEK memakai [kKekInfoLabel] dan Auth Key memakai [kAuthInfoLabel].
Future<HkdfKeys> deriveKekAndAuthKey({
  required List<int> masterKey,
  List<int> salt = const <int>[],
}) async {
  if (masterKey.isEmpty) {
    throw ArgumentError('Master key tidak boleh kosong.');
  }
  final prk = await hkdfExtract(ikm: masterKey, salt: salt);
  Uint8List? kek;
  Uint8List? authKey;
  try {
    kek = await hkdfExpand(prk: prk, info: kekInfoBytes);
    authKey = await hkdfExpand(prk: prk, info: authInfoBytes);
    return HkdfKeys(kek: kek, authKey: authKey);
  } finally {
    prk.fillRange(0, prk.length, 0);
    kek?.fillRange(0, kek.length, 0);
    authKey?.fillRange(0, authKey.length, 0);
  }
}

/// Label KEK sebagai byte UTF-8.
Uint8List get kekInfoBytes => Uint8List.fromList(utf8.encode(kKekInfoLabel));

/// Label Auth Key sebagai byte UTF-8.
Uint8List get authInfoBytes => Uint8List.fromList(utf8.encode(kAuthInfoLabel));
