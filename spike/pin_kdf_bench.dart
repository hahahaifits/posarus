/// Spike kalibrasi KDF PIN `C&W` (ADR 0006 §10).
///
/// Jalankan di perangkat target, bukan di desktop:
/// ```text
/// dart run spike/pin_kdf_bench.dart
/// dart run spike/pin_kdf_bench.dart --iterations 25000 50000 100000 --rounds 3
/// ```
///
/// Hasil yang dicatat ke `docs/PROGRESS.md` wajib menyebut perangkat, iterasi,
/// dan durasi. Angka rilis `0.9.0-alpha` di Infinix Hot 40i `X6528B`:
/// `kdf_pin_timing` 12.669 ms untuk 600.000 iterasi, sehingga pita diterima
/// `C&W` 500-2.000 ms berada di 25k-100k. Spike ini hanya mengukur; konstanta
/// final tetap menunggu keputusan pemilik.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Iterasi yang wajib diukur sesuai keputusan Q4.
const List<int> kDefaultIterations = [25000, 50000, 100000];

/// PIN contoh; bukan rahasia, hanya panjang 6 digit seperti `rules.md` §17.
const String _samplePin = '123456';

Future<void> main(List<String> args) async {
  final iterations = _argIntList(args, '--iterations') ?? kDefaultIterations;
  final rounds = _argInt(args, '--rounds') ?? 3;

  final salt = Uint8List.fromList(List<int>.generate(16, (index) => index + 1));
  final secret = utf8.encode(_samplePin);

  stdout.writeln(
    'PBKDF2-HMAC-SHA256 (bits 256), PIN ${_samplePin.length} digit, '
    '$rounds putaran/iterasi',
  );
  stdout.writeln('iterasi\trata-rata ms\tmin ms\tmax ms');
  for (final count in iterations) {
    final samples = <int>[];
    for (var round = 0; round < rounds; round++) {
      samples.add(await _measure(secret: secret, salt: salt, iterations: count));
    }
    final average = samples.reduce((a, b) => a + b) / samples.length;
    stdout.writeln(
      '$count\t${average.toStringAsFixed(1)}\t'
      '${samples.reduce((a, b) => a < b ? a : b)}\t'
      '${samples.reduce((a, b) => a > b ? a : b)}',
    );
  }
}

Future<int> _measure({
  required List<int> secret,
  required List<int> salt,
  required int iterations,
}) async {
  final pbkdf2 = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: iterations, bits: 256);
  final stopwatch = Stopwatch()..start();
  final key = await pbkdf2.deriveKey(secretKey: SecretKey(secret), nonce: salt);
  stopwatch.stop();
  final bytes = await key.extractBytes();
  final length = bytes.length;
  if (length != 32) {
    throw StateError('PBKDF2 menghasilkan $length byte, bukan 32.');
  }
  return stopwatch.elapsedMilliseconds;
}

List<int>? _argIntList(List<String> args, String name) {
  final index = args.indexOf(name);
  if (index == -1 || index + 1 >= args.length) {
    return null;
  }
  final parsed = <int>[];
  for (final part in args[index + 1].split(',')) {
    final value = int.tryParse(part.trim());
    if (value == null || value < 1) {
      throw ArgumentError('Nilai $name tidak valid: ${args[index + 1]}');
    }
    parsed.add(value);
  }
  return parsed;
}

int? _argInt(List<String> args, String name) {
  final index = args.indexOf(name);
  if (index == -1 || index + 1 >= args.length) {
    return null;
  }
  final value = int.tryParse(args[index + 1]);
  if (value == null || value < 1) {
    throw ArgumentError('Nilai $name tidak valid: ${args[index + 1]}');
  }
  return value;
}
