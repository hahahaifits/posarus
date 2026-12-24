/// Konversi hex huruf kecil untuk lapisan kripto.
///
/// Dipisahkan dari `domain/backup/` agar `lib/core/crypto/` tidak bergantung
/// pada lapisan domain. Semua kunci/tanda tangan disimpan sebagai hex huruf
/// kecil agar `CHECK (... NOT GLOB '*[^0-9a-f]*')` di skema bisa dipakai.
library;

import 'dart:typed_data';

/// Mengubah byte menjadi hex huruf kecil.
String bytesToHex(List<int> bytes) {
  final buffer = StringBuffer();
  for (final byte in bytes) {
    if (byte < 0 || byte > 255) {
      throw ArgumentError('Byte harus 0..255.');
    }
    buffer.write(byte.toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

/// Mengubah hex menjadi byte.
///
/// Melempar [FormatException] bila panjang ganjil atau ada karakter bukan hex.
Uint8List hexToBytes(String hex) {
  if (hex.length.isOdd) {
    throw const FormatException('Hex harus berjumlah genap.');
  }
  final result = Uint8List(hex.length ~/ 2);
  for (var index = 0; index < result.length; index++) {
    final value = int.tryParse(hex.substring(index * 2, index * 2 + 2), radix: 16);
    if (value == null) {
      throw const FormatException('Hex memuat karakter tidak valid.');
    }
    result[index] = value;
  }
  return result;
}

/// True bila [value] hanya berisi hex huruf kecil dan panjangnya genap.
bool isLowerHex(String value) =>
    value.isNotEmpty && value.length.isEven && RegExp(r'^[0-9a-f]+$').hasMatch(value);
