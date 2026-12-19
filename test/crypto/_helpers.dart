import 'dart:typed_data';

Uint8List hex(String value) {
  if (value.length.isOdd) {
    throw ArgumentError('Panjang hex harus genap.');
  }
  final result = Uint8List(value.length ~/ 2);
  for (var i = 0; i < result.length; i++) {
    result[i] = int.parse(value.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return result;
}

String toHex(List<int> bytes) =>
    bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

Uint8List filled(int length, int value) =>
    Uint8List.fromList(List<int>.filled(length, value));
