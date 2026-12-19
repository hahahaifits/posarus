/// AES-256-GCM dengan nonce acak baru untuk setiap operasi enkripsi.
///
/// Format biner yang disimpan: `nonce (12 byte) || ciphertext || tag (16 byte)`.
/// Nonce tidak boleh dipakai ulang. Kesalahan autentikasi tidak boleh memuat
/// kunci, plaintext, atau detail internal di pesan exception.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../errors.dart';

/// Panjang kunci AES-256 dalam byte.
const int kAeadKeyLengthBytes = 32;

/// Panjang nonce/IV GCM dalam byte.
const int kAeadNonceLengthBytes = 12;

/// Panjang tag autentikasi GCM dalam byte.
const int kAeadTagLengthBytes = 16;

/// Kesalahan format data terenkripsi.
class AeadFormatException extends CoreException {
  const AeadFormatException(super.message);
}

/// Kesalahan autentikasi AES-GCM.
///
/// Pesan sengaja generik: tag gagal, kunci salah, dan data diubah tidak bisa
/// dibedakan oleh pemanggil.
class AeadAuthenticationException extends CoreException {
  const AeadAuthenticationException()
    : super('Autentikasi data terenkripsi gagal.');
}

/// Hasil enkripsi AES-256-GCM.
class AeadCiphertext {
  AeadCiphertext({
    required List<int> nonce,
    required List<int> ciphertext,
    required List<int> tag,
  }) : nonce = Uint8List.fromList(nonce),
       ciphertext = Uint8List.fromList(ciphertext),
       tag = Uint8List.fromList(tag) {
    if (this.nonce.length != kAeadNonceLengthBytes) {
      throw const AeadFormatException('Panjang nonce harus 12 byte.');
    }
    if (this.tag.length != kAeadTagLengthBytes) {
      throw const AeadFormatException('Panjang tag harus 16 byte.');
    }
  }

  /// Nonce/IV acak 12 byte.
  final Uint8List nonce;

  /// Ciphertext tanpa nonce dan tag.
  final Uint8List ciphertext;

  /// Tag autentikasi 16 byte.
  final Uint8List tag;

  /// Panjang total saat diserialisasi.
  int get length => nonce.length + ciphertext.length + tag.length;

  /// Menggabungkan nonce, ciphertext, dan tag menjadi satu buffer.
  Uint8List toBytes() {
    final result = Uint8List(length);
    result.setAll(0, nonce);
    result.setAll(nonce.length, ciphertext);
    result.setAll(nonce.length + ciphertext.length, tag);
    return result;
  }

  /// Membaca format `nonce || ciphertext || tag`.
  factory AeadCiphertext.fromBytes(
    List<int> bytes, {
    int nonceLength = kAeadNonceLengthBytes,
    int tagLength = kAeadTagLengthBytes,
  }) {
    if (nonceLength != kAeadNonceLengthBytes) {
      throw const AeadFormatException('Panjang nonce harus 12 byte.');
    }
    if (tagLength != kAeadTagLengthBytes) {
      throw const AeadFormatException('Panjang tag harus 16 byte.');
    }
    if (bytes.length < nonceLength + tagLength) {
      throw const AeadFormatException('Data terenkripsi terlalu pendek.');
    }
    final data = Uint8List.fromList(bytes);
    final ciphertextEnd = data.length - tagLength;
    return AeadCiphertext(
      nonce: data.sublist(0, nonceLength),
      ciphertext: data.sublist(nonceLength, ciphertextEnd),
      tag: data.sublist(ciphertextEnd),
    );
  }
}

/// Operasi AES-256-GCM.
class Aead {
  const Aead();

  /// Membuat kunci acak kriptografis 32 byte.
  Uint8List generateKey() {
    final random = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(kAeadKeyLengthBytes, (_) => random.nextInt(256)),
    );
  }

  /// Membuat nonce acak kriptografis 12 byte.
  Uint8List generateNonce() {
    final random = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(kAeadNonceLengthBytes, (_) => random.nextInt(256)),
    );
  }

  /// Mengenkripsi [plaintext] dengan [key] dan AAD opsional [aad].
  Future<AeadCiphertext> encrypt({
    required List<int> key,
    required List<int> plaintext,
    List<int> aad = const <int>[],
  }) async {
    if (key.length != kAeadKeyLengthBytes) {
      throw ArgumentError('Panjang kunci AES-256 harus 32 byte.');
    }
    final keyCopy = Uint8List.fromList(key);
    final plaintextCopy = Uint8List.fromList(plaintext);
    try {
      final nonce = generateNonce();
      final box = await AesGcm.with256bits().encrypt(
        plaintextCopy,
        secretKey: SecretKey(keyCopy),
        nonce: nonce,
        aad: aad,
      );
      return AeadCiphertext(
        nonce: box.nonce,
        ciphertext: box.cipherText,
        tag: box.mac.bytes,
      );
    } on Object {
      throw const AeadFormatException('Enkripsi AES-256-GCM gagal.');
    } finally {
      keyCopy.fillRange(0, keyCopy.length, 0);
      plaintextCopy.fillRange(0, plaintextCopy.length, 0);
    }
  }

  /// Mendekripsi [sealed] dengan [key] dan AAD opsional [aad].
  ///
  /// Tag gagal atau kunci salah wajib menjadi
  /// [AeadAuthenticationException] tanpa membocorkan detail.
  Future<Uint8List> decrypt({
    required List<int> key,
    required AeadCiphertext sealed,
    List<int> aad = const <int>[],
  }) async {
    if (key.length != kAeadKeyLengthBytes) {
      throw ArgumentError('Panjang kunci AES-256 harus 32 byte.');
    }
    final keyCopy = Uint8List.fromList(key);
    try {
      final clear = await AesGcm.with256bits().decrypt(
        SecretBox(sealed.ciphertext, nonce: sealed.nonce, mac: Mac(sealed.tag)),
        secretKey: SecretKey(keyCopy),
        aad: aad,
      );
      return Uint8List.fromList(clear);
    } on Object {
      throw const AeadAuthenticationException();
    } finally {
      keyCopy.fillRange(0, keyCopy.length, 0);
    }
  }

  /// Mendekripsi buffer `nonce || ciphertext || tag`.
  Future<Uint8List> decryptBytes({
    required List<int> key,
    required List<int> bytes,
    List<int> aad = const <int>[],
  }) async {
    if (key.length != kAeadKeyLengthBytes) {
      throw ArgumentError('Panjang kunci AES-256 harus 32 byte.');
    }
    return decrypt(key: key, sealed: AeadCiphertext.fromBytes(bytes), aad: aad);
  }
}
