/// Spike kalibrasi KDF PIN `C&W` (ADR 0006 §10).
///
/// Jalankan di perangkat target, bukan di desktop.
/// - Desktop/CLI:
///   ```text
///   dart run spike/pin_kdf_bench.dart
///   dart run spike/pin_kdf_bench.dart --iterations 25000,50000,100000 --rounds 3
///   ```
/// - Android/Windows (lewat Flutter, angka di layar):
///   ```text
///   flutter run -d android -t spike/pin_kdf_bench_android.dart
///   ```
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
const String kPinKdfSamplePin = '123456';

/// Satu baris hasil pengukuran satu jumlah iterasi.
final class PinKdfBenchRow {
  const PinKdfBenchRow({
    required this.iterations,
    required this.averageMs,
    required this.minMs,
    required this.maxMs,
  });

  /// Jumlah iterasi PBKDF2.
  final int iterations;

  /// Rata-rata durasi satu derivasi.
  final double averageMs;

  /// Durasi tercepat di antara putaran.
  final int minMs;

  /// Durasi terlama di antara putaran.
  final int maxMs;

  /// True bila rata-rata masuk pita diterima Q4 (500-2.000 ms).
  bool get inAcceptedBand => averageMs >= 500 && averageMs <= 2000;
}

/// Mengukur PBKDF2-HMAC-SHA256 untuk [iterations] selama [rounds] putaran.
Future<List<PinKdfBenchRow>> runPinKdfBench({
  List<int> iterations = kDefaultIterations,
  int rounds = 3,
}) async {
  if (rounds < 1) {
    throw ArgumentError('rounds harus >= 1.');
  }
  final salt = Uint8List.fromList(List<int>.generate(16, (index) => index + 1));
  final secret = utf8.encode(kPinKdfSamplePin);

  final rows = <PinKdfBenchRow>[];
  for (final count in iterations) {
    final samples = <int>[];
    for (var round = 0; round < rounds; round++) {
      samples.add(
        await _measure(secret: secret, salt: salt, iterations: count),
      );
    }
    rows.add(
      PinKdfBenchRow(
        iterations: count,
        averageMs: samples.reduce((a, b) => a + b) / samples.length,
        minMs: samples.reduce((a, b) => a < b ? a : b),
        maxMs: samples.reduce((a, b) => a > b ? a : b),
      ),
    );
  }
  return rows;
}

/// Ringkasan teks hasil bench (dipakai CLI dan layar spike).
String formatPinKdfBenchRows(
  List<PinKdfBenchRow> rows, {
  int rounds = 3,
}) {
  final lines = <String>[
    'PBKDF2-HMAC-SHA256 (bits 256), PIN ${kPinKdfSamplePin.length} digit, '
        '$rounds putaran/iterasi',
    'iterasi | rata-rata ms | min ms | max ms | pita 500-2000 ms',
  ];
  for (final row in rows) {
    lines.add(
      '${row.iterations} | ${row.averageMs.toStringAsFixed(1)} | '
      '${row.minMs} | ${row.maxMs} | ${row.inAcceptedBand ? 'ya' : 'tidak'}',
    );
  }
  return lines.join('\n');
}

Future<void> main(List<String> args) async {
  final iterations = _argIntList(args, '--iterations') ?? kDefaultIterations;
  final rounds = _argInt(args, '--rounds') ?? 3;

  final rows = await runPinKdfBench(iterations: iterations, rounds: rounds);
  stdout.writeln(formatPinKdfBenchRows(rows, rounds: rounds));
}

Future<int> _measure({
  required List<int> secret,
  required List<int> salt,
  required int iterations,
}) async {
  final pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: iterations,
    bits: 256,
  );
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
