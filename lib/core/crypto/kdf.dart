/// PBKDF2-HMAC-SHA256 untuk menurunkan kunci dari password admin.
library;

import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../errors.dart';

/// Nama algoritma KDF yang disimpan di `auth_meta.json`.
const String kPbkdf2HmacSha256 = 'pbkdf2-hmac-sha256';

/// Kontrak default jumlah iterasi (lihat `docs/architecture.md`).
const int kPbkdf2DefaultIterations = 600000;

/// Iterasi PBKDF2 PIN lokal perangkat `C&W` (ADR `0006` §10, Q4).
///
/// **Dikunci pemilik 23 Des 2026.** Bukti ukur release di Infinix Hot 40i
/// `X6528B` (Android 13/SDK 33, 5 putaran): 25.000 = 949 ms, 50.000 = 1.900 ms
/// (mentok batas atas pita 2.000 ms), 100.000 = 3.803 ms (gagal pita).
/// Konstanta ini hanya untuk PIN ganti shift di berkas temp `C&W`; kunci utama
/// DB Utama tetap [kPbkdf2DefaultIterations].
const int kCwPinPbkdf2Iterations = 25000;

/// Panjang salt KDF minimal dalam byte.
const int kKdfSaltLengthBytes = 16;

/// Panjang kunci turunan default dalam byte (32 byte = 256 bit).
const int kDerivedKeyLengthBytes = 32;

/// Kesalahan parameter/algoritma KDF.
class KdfException extends CoreException {
  const KdfException(super.message);
}

/// Parameter KDF yang diserialisasi ke `auth_meta.json`.
class KdfParams {
  KdfParams({
    required this.algo,
    required this.iterations,
    required List<int> salt,
  }) : salt = Uint8List.fromList(salt) {
    if (algo != kPbkdf2HmacSha256) {
      throw const KdfException('Algoritma KDF tidak didukung.');
    }
    if (iterations < 1) {
      throw const KdfException('Jumlah iterasi KDF harus >= 1.');
    }
    if (this.salt.length < kKdfSaltLengthBytes) {
      throw const KdfException('Salt KDF minimal 16 byte.');
    }
  }

  /// Nama algoritma, harus [kPbkdf2HmacSha256].
  final String algo;

  /// Jumlah iterasi PBKDF2.
  final int iterations;

  /// Salt acak per instalasi.
  final Uint8List salt;

  /// Membaca parameter dari map JSON.
  factory KdfParams.fromJson(Map<String, Object?> json) {
    final algo = json['kdf_algo'];
    final iterations = json['kdf_iterations'];
    final salt = json['kdf_salt'];
    if (algo is! String || iterations is! int || salt is! String) {
      throw const KdfException('Format parameter KDF tidak valid.');
    }
    final Uint8List decoded;
    try {
      decoded = base64Decode(salt);
    } on FormatException {
      throw const KdfException('Salt KDF bukan base64 yang valid.');
    }
    return KdfParams(algo: algo, iterations: iterations, salt: decoded);
  }

  /// Mengubah parameter menjadi map JSON.
  Map<String, Object?> toJson() => <String, Object?>{
    'kdf_algo': algo,
    'kdf_iterations': iterations,
    'kdf_salt': base64Encode(salt),
  };
}

/// Membuat salt acak kriptografis untuk KDF.
Uint8List generateKdfSalt({int length = kKdfSaltLengthBytes}) {
  if (length < kKdfSaltLengthBytes) {
    throw ArgumentError('Salt KDF minimal $kKdfSaltLengthBytes byte.');
  }
  final random = Random.secure();
  return Uint8List.fromList(
    List<int>.generate(length, (_) => random.nextInt(256)),
  );
}

void _validateKdfInput({
  required String password,
  required List<int> salt,
  required int iterations,
  required int outputLength,
}) {
  if (password.isEmpty) {
    throw ArgumentError('Password tidak boleh kosong.');
  }
  if (salt.length < kKdfSaltLengthBytes) {
    throw ArgumentError('Salt KDF minimal $kKdfSaltLengthBytes byte.');
  }
  if (iterations < 1) {
    throw ArgumentError('Jumlah iterasi KDF harus >= 1.');
  }
  if (outputLength < 1) {
    throw ArgumentError('Panjang output KDF harus >= 1.');
  }
}

final class _Pbkdf2Request {
  const _Pbkdf2Request({
    required this.password,
    required this.salt,
    required this.iterations,
    required this.outputLength,
  });

  final String password;
  final Uint8List salt;
  final int iterations;
  final int outputLength;
}

/// Fungsi top-level agar isolate tidak menangkap instance layanan atau `this`.
Future<Uint8List> _derivePbkdf2(_Pbkdf2Request request) async {
  final passwordBytes = Uint8List.fromList(utf8.encode(request.password));
  try {
    final algorithm = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: request.iterations,
      bits: request.outputLength * 8,
    );
    final derived = await algorithm.deriveKey(
      secretKey: SecretKey(passwordBytes),
      nonce: request.salt,
    );
    return Uint8List.fromList(await derived.extractBytes());
  } on Object {
    throw const KdfException('PBKDF2 gagal menurunkan kunci.');
  } finally {
    passwordBytes.fillRange(0, passwordBytes.length, 0);
  }
}

/// Menurunkan kunci dari [password] dengan PBKDF2-HMAC-SHA256.
Future<Uint8List> deriveKeyFromPassword({
  required String password,
  required List<int> salt,
  int iterations = kPbkdf2DefaultIterations,
  int outputLength = kDerivedKeyLengthBytes,
}) async {
  _validateKdfInput(
    password: password,
    salt: salt,
    iterations: iterations,
    outputLength: outputLength,
  );
  return _derivePbkdf2(
    _Pbkdf2Request(
      password: password,
      salt: Uint8List.fromList(salt),
      iterations: iterations,
      outputLength: outputLength,
    ),
  );
}

/// Varian [deriveKeyFromPassword] yang dijalankan di isolate terpisah.
///
/// Dipakai agar PBKDF2 600.000 iterasi tidak memblokir UI.
Future<Uint8List> deriveKeyFromPasswordInBackground({
  required String password,
  required List<int> salt,
  int iterations = kPbkdf2DefaultIterations,
  int outputLength = kDerivedKeyLengthBytes,
}) async {
  _validateKdfInput(
    password: password,
    salt: salt,
    iterations: iterations,
    outputLength: outputLength,
  );
  final request = _Pbkdf2Request(
    password: password,
    salt: Uint8List.fromList(salt),
    iterations: iterations,
    outputLength: outputLength,
  );
  return Isolate.run(() => _derivePbkdf2(request));
}
