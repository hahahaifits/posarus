/// Format uang rupiah utuh untuk layar produk dan kasir.
///
/// Uang selalu `INTEGER` rupiah tanpa desimal; pemisah ribuan hanya tampilan.
library;

/// Memformat [value] menjadi `Rp 15.000` (tanda minus di depan).
String formatRupiah(int value) {
  final negative = value < 0;
  final digits = value.abs().toString();
  final buffer = StringBuffer();
  for (var index = 0; index < digits.length; index++) {
    if (index > 0 && (digits.length - index) % 3 == 0) {
      buffer.write('.');
    }
    buffer.write(digits[index]);
  }
  return '${negative ? '-' : ''}Rp $buffer';
}

/// Membaca angka rupiah dari input bebas (`15.000`, `15000`, `Rp 15.000`).
///
/// Mengembalikan `null` bila tidak ada digit.
int? parseRupiah(String text) {
  final digits = text.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.isEmpty) return null;
  return int.tryParse(digits);
}
