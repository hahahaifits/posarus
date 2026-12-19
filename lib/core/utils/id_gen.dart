/// Generator UUIDv7 murni Dart (`Random.secure()` + timestamp UTC ms).
library;

import 'dart:math';
import 'dart:typed_data';

import 'clock.dart';

final RegExp _uuidV7Pattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

/// True bila [value] berbentuk UUIDv7 kanonik huruf kecil.
bool isUuidV7(String value) => _uuidV7Pattern.hasMatch(value);

/// Menghasilkan UUIDv7 yang naik secara leksikografis untuk timestamp naik.
class UuidV7Generator {
  UuidV7Generator({Random? random, Clock? clock})
    : _random = random ?? Random.secure(),
      _clock = clock ?? Clock();

  final Random _random;
  final Clock _clock;
  int _lastMillis = -1;
  int _sequence = 0;

  /// ID berikutnya dalam format `8-4-4-4-12` huruf kecil.
  String nextId() {
    final nowMillis = _clock.nowUtc().millisecondsSinceEpoch;
    if (nowMillis < 0) {
      throw StateError('Timestamp UTC di luar jangkauan UUIDv7.');
    }

    if (nowMillis > _lastMillis) {
      _lastMillis = nowMillis;
      _sequence = _random.nextInt(0x1000);
    } else {
      // Jam mundur atau masih di milidetik logis yang sama: naikkan sequence.
      _sequence += 1;
      if (_sequence > 0xFFF) {
        _sequence = 0;
        if (_lastMillis >= 0xFFFFFFFFFFFF) {
          throw StateError('Timestamp UTC di luar jangkauan UUIDv7.');
        }
        _lastMillis += 1;
      }
    }

    final logicalMillis = _lastMillis;
    if (logicalMillis < 0 || logicalMillis > 0xFFFFFFFFFFFF) {
      throw StateError('Timestamp UTC di luar jangkauan UUIDv7.');
    }

    final randB =
        (_random.nextInt(0x80000000) << 31) | _random.nextInt(0x80000000);

    final bytes = Uint8List(16);
    bytes[0] = (logicalMillis >> 40) & 0xFF;
    bytes[1] = (logicalMillis >> 32) & 0xFF;
    bytes[2] = (logicalMillis >> 24) & 0xFF;
    bytes[3] = (logicalMillis >> 16) & 0xFF;
    bytes[4] = (logicalMillis >> 8) & 0xFF;
    bytes[5] = logicalMillis & 0xFF;
    bytes[6] = 0x70 | ((_sequence >> 8) & 0x0F);
    bytes[7] = _sequence & 0xFF;
    bytes[8] = 0x80 | ((randB >> 56) & 0x3F);
    for (var index = 0; index < 7; index++) {
      bytes[9 + index] = (randB >> (48 - index * 8)) & 0xFF;
    }

    final hex = StringBuffer();
    for (final byte in bytes) {
      hex.write(byte.toRadixString(16).padLeft(2, '0'));
    }
    final text = hex.toString();
    return '${text.substring(0, 8)}-${text.substring(8, 12)}-'
        '${text.substring(12, 16)}-${text.substring(16, 20)}-'
        '${text.substring(20)}';
  }
}

UuidV7Generator? _sharedGenerator;

/// Membuat satu UUIDv7 baru memakai generator bersama agar sequence terjaga.
///
/// Bila [random] atau [clock] diisi, generator sekali pakai dibuat (untuk tes).
String generateUuidV7({Random? random, Clock? clock}) {
  if (random == null && clock == null) {
    final shared = _sharedGenerator ??= UuidV7Generator();
    return shared.nextId();
  }
  return UuidV7Generator(random: random, clock: clock).nextId();
}
