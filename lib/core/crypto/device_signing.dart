/// Tanda tangan perangkat `C&W` dengan Ed25519 (ADR 0006 §2).
///
/// Kunci privat (32 byte seed) hidup di perangkat; DB Utama hanya menyimpan
/// kunci publik 32 byte sebagai hex 64 karakter. Implementasi memakai
/// `DartEd25519` dari `cryptography ^2.9.0` (pure Dart, tanpa kode native).
/// [DeviceSigningKey.destroy] wajib dipanggil pemilik kunci saat sesi berakhir.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../errors.dart';
import 'hex_codec.dart';

/// Panjang seed/privat Ed25519 dalam byte.
const int kDeviceSeedLengthBytes = 32;

/// Panjang kunci publik Ed25519 dalam byte.
const int kDevicePublicKeyLengthBytes = 32;

/// Panjang tanda tangan Ed25519 dalam byte.
const int kDeviceSignatureLengthBytes = 64;

/// Kesalahan pembuatan/pemakaian kunci tanda tangan perangkat.
class DeviceSigningException extends CoreException {
  const DeviceSigningException(super.message);
}

/// Pasangan kunci tanda tangan perangkat.
final class DeviceSigningKey {
  DeviceSigningKey._(
    this._keyPair,
    this._seed,
    this._publicKeyHex,
  );

  /// Membuat kunci dari seed 32 byte yang sudah ada.
  static Future<DeviceSigningKey> fromSeed(List<int> seed) async {
    if (seed.length != kDeviceSeedLengthBytes) {
      throw const DeviceSigningException('Seed Ed25519 harus 32 byte.');
    }
    final seedCopy = Uint8List.fromList(seed);
    try {
      final keyPair = await Ed25519().newKeyPairFromSeed(seedCopy);
      final publicKey = await keyPair.extractPublicKey();
      final publicBytes = publicKey.bytes;
      if (publicBytes.length != kDevicePublicKeyLengthBytes) {
        throw const DeviceSigningException('Kunci publik Ed25519 tidak 32 byte.');
      }
      return DeviceSigningKey._(
        keyPair,
        seedCopy,
        bytesToHex(publicBytes),
      );
    } on Object {
      seedCopy.fillRange(0, seedCopy.length, 0);
      throw const DeviceSigningException('Pembuatan kunci Ed25519 gagal.');
    }
  }

  /// Membuat kunci baru dari sumber acak kriptografis.
  static Future<DeviceSigningKey> generate({Random? random}) async {
    final source = random ?? Random.secure();
    final seed = Uint8List.fromList(
      List<int>.generate(kDeviceSeedLengthBytes, (_) => source.nextInt(256)),
    );
    return fromSeed(seed);
  }

  final SimpleKeyPair _keyPair;

  /// Seed privat; wajib dikosongkan lewat [destroy].
  final Uint8List _seed;

  final String _publicKeyHex;

  /// Seed privat sebagai hex (jangan ditulis ke DB Utama/log).
  String get seedHex => bytesToHex(_seed);

  /// Kunci publik 32 byte sebagai hex 64 karakter huruf kecil.
  String get publicKeyHex => _publicKeyHex;

  /// Menandatangani [message] dan mengembalikan tanda tangan 64 byte.
  Future<Uint8List> sign(List<int> message) async {
    try {
      final signature = await Ed25519().sign(message, keyPair: _keyPair);
      final bytes = signature.bytes;
      if (bytes.length != kDeviceSignatureLengthBytes) {
        throw const DeviceSigningException('Tanda tangan Ed25519 tidak 64 byte.');
      }
      return Uint8List.fromList(bytes);
    } on Object {
      throw const DeviceSigningException('Penandatanganan Ed25519 gagal.');
    }
  }

  /// Mengosongkan seed privat dan byte kunci privat di RAM.
  ///
  /// Setelah ini [sign] gagal; [publicKeyHex] tetap bisa dibaca.
  void destroy() {
    _seed.fillRange(0, _seed.length, 0);
    _keyPair.destroy();
  }
}

/// Memverifikasi tanda tangan Ed25519.
///
/// Input yang bentuknya salah atau tanda tangan rusak menghasilkan `false`,
/// bukan exception, agar jalur impor bisa berhenti pada satu jenis kegagalan.
Future<bool> verifyDeviceSignature({
  required List<int> message,
  required List<int> signature,
  required List<int> publicKey,
}) async {
  if (signature.length != kDeviceSignatureLengthBytes ||
      publicKey.length != kDevicePublicKeyLengthBytes) {
    return false;
  }
  try {
    return await Ed25519().verify(
      message,
      signature: Signature(
        signature,
        publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
      ),
    );
  } on Object {
    return false;
  }
}

/// Sidik jari kunci publik untuk verifikasi manual antarperangkat.
///
/// SHA-256 atas 32 byte kunci publik, dipotong 16 byte pertama, ditulis sebagai
/// 8 kelompok 4 hex huruf kecil (`abcd-ef01-...`). Sidik jari ini hanya alat
/// bantu mata manusia: kepercayaan tetap pada tanda tangan Ed25519, bukan pada
/// pembandingan teks.
Future<String> devicePublicKeyFingerprint(String publicKeyHex) async {
  if (publicKeyHex.length != kDevicePublicKeyLengthBytes * 2 ||
      !isLowerHex(publicKeyHex)) {
    throw const DeviceSigningException('Kunci publik harus hex 64 karakter.');
  }
  final hash = await Sha256().hash(hexToBytes(publicKeyHex));
  final hex = bytesToHex(hash.bytes);
  return [
    for (var index = 0; index < 8; index++)
      hex.substring(index * 4, index * 4 + 4),
  ].join('-');
}
