/// Generator dan normalisasi recovery key yang mudah dibaca/dicatat.
///
/// Format: 24 karakter payload acak + 1 karakter checksum, dikelompokkan 5
/// karakter dengan tanda hubung. Alfabet sengaja tidak memuat karakter ambigu
/// `0`, `O`, `1`, dan `I`.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../errors.dart';

/// Alfabet recovery key tanpa karakter ambigu.
const String kRecoveryKeyAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

/// Jumlah karakter payload (tanpa checksum).
const int kRecoveryKeyPayloadLength = 24;

/// Jumlah karakter checksum di akhir.
const int kRecoveryKeyChecksumLength = 1;

/// Jumlah karakter total setelah normalisasi.
const int kRecoveryKeyLength =
    kRecoveryKeyPayloadLength + kRecoveryKeyChecksumLength;

/// Ukuran grup saat diformat dengan tanda hubung.
const int kRecoveryKeyGroupSize = 5;

/// Karakter yang dianggap ambigu dan tidak boleh dipakai.
const String kRecoveryKeyAmbiguousCharacters = '0O1I';

/// Kesalahan format recovery key.
class RecoveryKeyFormatException extends CoreException {
  const RecoveryKeyFormatException(super.message);
}

/// True bila [input] memuat karakter ambigu `0`, `O`, `1`, atau `I`.
bool containsAmbiguousRecoveryKeyCharacters(String input) {
  final upper = input.toUpperCase();
  for (final character in kRecoveryKeyAmbiguousCharacters.split('')) {
    if (upper.contains(character)) {
      return true;
    }
  }
  return false;
}

/// Menormalisasi recovery key: trim, hapus spasi/tanda hubung, huruf besar.
///
/// Melempar [RecoveryKeyFormatException] bila panjang atau karakter tidak
/// sesuai. Pesan exception tidak memuat isi recovery key.
String normalizeRecoveryKey(String input) {
  final compact = input.trim().replaceAll(RegExp(r'[\s-]+'), '').toUpperCase();
  if (compact.length != kRecoveryKeyLength) {
    throw const RecoveryKeyFormatException(
      'Recovery key harus 25 karakter setelah spasi/tanda hubung dihapus.',
    );
  }
  for (var i = 0; i < compact.length; i++) {
    if (!kRecoveryKeyAlphabet.contains(compact[i])) {
      throw const RecoveryKeyFormatException(
        'Recovery key memuat karakter yang tidak valid atau ambigu.',
      );
    }
  }
  return compact;
}

/// True bila format [input] valid (tanpa memeriksa checksum).
bool isRecoveryKeyFormatValid(String input) {
  try {
    normalizeRecoveryKey(input);
    return true;
  } on RecoveryKeyFormatException {
    return false;
  }
}

/// Memformat recovery key menjadi grup 5 karakter dengan tanda hubung.
String formatRecoveryKey(String input) {
  final normalized = normalizeRecoveryKey(input);
  final buffer = StringBuffer();
  for (var i = 0; i < normalized.length; i += kRecoveryKeyGroupSize) {
    if (i > 0) {
      buffer.write('-');
    }
    buffer.write(
      normalized.substring(
        i,
        min(i + kRecoveryKeyGroupSize, normalized.length),
      ),
    );
  }
  return buffer.toString();
}

/// Membuat recovery key acak kriptografis.
///
/// Alfabet berukuran 32 (pangkat dua), sehingga lima bit terbawah dari setiap
/// byte acak dapat dipakai langsung tanpa modulo bias.
String generateRecoveryKey() {
  final random = Random.secure();
  final randomBytes = Uint8List(kRecoveryKeyPayloadLength);
  try {
    final payload = StringBuffer();
    for (var i = 0; i < randomBytes.length; i++) {
      randomBytes[i] = random.nextInt(256);
      payload.write(kRecoveryKeyAlphabet[randomBytes[i] & 0x1f]);
    }
    final payloadString = payload.toString();
    return formatRecoveryKey(
      '$payloadString${computeRecoveryKeyChecksum(payloadString)}',
    );
  } finally {
    randomBytes.fillRange(0, randomBytes.length, 0);
  }
}

/// Menghitung karakter checksum untuk [payload] 24 karakter.
String computeRecoveryKeyChecksum(String payload) {
  final compact = payload
      .trim()
      .replaceAll(RegExp(r'[\s-]+'), '')
      .toUpperCase();
  if (compact.length != kRecoveryKeyPayloadLength) {
    throw const RecoveryKeyFormatException(
      'Payload recovery key harus 24 karakter.',
    );
  }
  for (var i = 0; i < compact.length; i++) {
    if (!kRecoveryKeyAlphabet.contains(compact[i])) {
      throw const RecoveryKeyFormatException(
        'Payload recovery key memuat karakter yang tidak valid.',
      );
    }
  }
  final digest = _sha256(utf8.encode(compact));
  try {
    return kRecoveryKeyAlphabet[digest[0] & 0x1f];
  } finally {
    digest.fillRange(0, digest.length, 0);
  }
}

/// Memeriksa format dan checksum recovery key.
bool isRecoveryKeyValid(String input) {
  final normalized = normalizeRecoveryKey(input);
  final payload = normalized.substring(0, kRecoveryKeyPayloadLength);
  final checksum = normalized.substring(kRecoveryKeyPayloadLength);
  final expected = computeRecoveryKeyChecksum(payload);
  return expected == checksum;
}

const List<int> _sha256RoundConstants = <int>[
  0x428a2f98,
  0x71374491,
  0xb5c0fbcf,
  0xe9b5dba5,
  0x3956c25b,
  0x59f111f1,
  0x923f82a4,
  0xab1c5ed5,
  0xd807aa98,
  0x12835b01,
  0x243185be,
  0x550c7dc3,
  0x72be5d74,
  0x80deb1fe,
  0x9bdc06a7,
  0xc19bf174,
  0xe49b69c1,
  0xefbe4786,
  0x0fc19dc6,
  0x240ca1cc,
  0x2de92c6f,
  0x4a7484aa,
  0x5cb0a9dc,
  0x76f988da,
  0x983e5152,
  0xa831c66d,
  0xb00327c8,
  0xbf597fc7,
  0xc6e00bf3,
  0xd5a79147,
  0x06ca6351,
  0x14292967,
  0x27b70a85,
  0x2e1b2138,
  0x4d2c6dfc,
  0x53380d13,
  0x650a7354,
  0x766a0abb,
  0x81c2c92e,
  0x92722c85,
  0xa2bfe8a1,
  0xa81a664b,
  0xc24b8b70,
  0xc76c51a3,
  0xd192e819,
  0xd6990624,
  0xf40e3585,
  0x106aa070,
  0x19a4c116,
  0x1e376c08,
  0x2748774c,
  0x34b0bcb5,
  0x391c0cb3,
  0x4ed8aa4a,
  0x5b9cca4f,
  0x682e6ff3,
  0x748f82ee,
  0x78a5636f,
  0x84c87814,
  0x8cc70208,
  0x90befffa,
  0xa4506ceb,
  0xbef9a3f7,
  0xc67178f2,
];

int _rotateRight(int value, int count) =>
    ((value >> count) | (value << (32 - count))) & 0xffffffff;

/// SHA-256 sinkron untuk checksum satu karakter; API publiknya harus sinkron.
Uint8List _sha256(List<int> input) {
  final data = Uint8List.fromList(input);
  final bitLength = data.length * 8;
  final padded = Uint8List(((data.length + 9 + 63) ~/ 64) * 64);
  final words = Uint32List(64);
  final digest = Uint8List(32);
  final state = Uint32List.fromList(const <int>[
    0x6a09e667,
    0xbb67ae85,
    0x3c6ef372,
    0xa54ff53a,
    0x510e527f,
    0x9b05688c,
    0x1f83d9ab,
    0x5be0cd19,
  ]);
  try {
    padded.setAll(0, data);
    padded[data.length] = 0x80;
    for (var i = 0; i < 8; i++) {
      padded[padded.length - 1 - i] = (bitLength >> (8 * i)) & 0xff;
    }

    for (var offset = 0; offset < padded.length; offset += 64) {
      for (var i = 0; i < 16; i++) {
        final at = offset + i * 4;
        words[i] =
            (padded[at] << 24) |
            (padded[at + 1] << 16) |
            (padded[at + 2] << 8) |
            padded[at + 3];
      }
      for (var i = 16; i < 64; i++) {
        final x = words[i - 15];
        final y = words[i - 2];
        final sigma0 = _rotateRight(x, 7) ^ _rotateRight(x, 18) ^ (x >> 3);
        final sigma1 = _rotateRight(y, 17) ^ _rotateRight(y, 19) ^ (y >> 10);
        words[i] =
            (words[i - 16] + sigma0 + words[i - 7] + sigma1) & 0xffffffff;
      }

      var a = state[0];
      var b = state[1];
      var c = state[2];
      var d = state[3];
      var e = state[4];
      var f = state[5];
      var g = state[6];
      var h = state[7];
      for (var i = 0; i < 64; i++) {
        final sum1 =
            _rotateRight(e, 6) ^ _rotateRight(e, 11) ^ _rotateRight(e, 25);
        final choose = (e & f) ^ ((~e) & g);
        final temp1 =
            (h + sum1 + choose + _sha256RoundConstants[i] + words[i]) &
            0xffffffff;
        final sum0 =
            _rotateRight(a, 2) ^ _rotateRight(a, 13) ^ _rotateRight(a, 22);
        final majority = (a & b) ^ (a & c) ^ (b & c);
        final temp0 = (sum0 + majority) & 0xffffffff;
        h = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xffffffff;
        d = c;
        c = b;
        b = a;
        a = (temp0 + temp1) & 0xffffffff;
      }
      state[0] = (state[0] + a) & 0xffffffff;
      state[1] = (state[1] + b) & 0xffffffff;
      state[2] = (state[2] + c) & 0xffffffff;
      state[3] = (state[3] + d) & 0xffffffff;
      state[4] = (state[4] + e) & 0xffffffff;
      state[5] = (state[5] + f) & 0xffffffff;
      state[6] = (state[6] + g) & 0xffffffff;
      state[7] = (state[7] + h) & 0xffffffff;
    }

    for (var i = 0; i < state.length; i++) {
      digest[i * 4] = (state[i] >> 24) & 0xff;
      digest[i * 4 + 1] = (state[i] >> 16) & 0xff;
      digest[i * 4 + 2] = (state[i] >> 8) & 0xff;
      digest[i * 4 + 3] = state[i] & 0xff;
    }
    return digest;
  } finally {
    data.fillRange(0, data.length, 0);
    padded.fillRange(0, padded.length, 0);
    words.fillRange(0, words.length, 0);
    state.fillRange(0, state.length, 0);
  }
}
