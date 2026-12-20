/// Format uang rupiah utuh untuk layar produk dan kasir.
///
/// Uang selalu `INTEGER` rupiah tanpa desimal; pemisah ribuan hanya tampilan.
library;

import 'package:flutter/services.dart';

/// Memformat [value] menjadi `Rp 15.000` (tanda minus di depan).
String formatRupiah(int value) {
  final prefix = value < 0 ? '-' : '';
  return '${prefix}Rp ${groupRupiahDigits(value.abs().toString())}';
}

/// Angka rupiah tanpa awalan `Rp`, mis. `15.000` untuk isian form.
String formatRupiahInput(int value) {
  final prefix = value < 0 ? '-' : '';
  return '$prefix${groupRupiahDigits(value.abs().toString())}';
}

/// Membaca angka rupiah dari input bebas (`15.000`, `15000`, `Rp 15.000`).
///
/// Mengembalikan `null` bila tidak ada digit.
int? parseRupiah(String text) {
  final digits = text.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.isEmpty) return null;
  return int.tryParse(digits);
}

/// Membuang nol di depan tetapi menyisakan satu nol (`01000` -> `1000`).
String stripLeadingZeros(String digits) {
  var start = 0;
  while (start < digits.length - 1 && digits[start] == '0') {
    start++;
  }
  return digits.substring(start);
}

/// Memberi titik ribuan Indonesia pada [digits] (`100000` -> `100.000`).
String groupRupiahDigits(String digits) {
  final buffer = StringBuffer();
  for (var index = 0; index < digits.length; index++) {
    if (index > 0 && (digits.length - index) % 3 == 0) {
      buffer.write('.');
    }
    buffer.write(digits[index]);
  }
  return buffer.toString();
}

/// Memformat isi [TextEditingValue] menjadi angka rupiah bertitik.
///
/// Hanya digit yang dipertahankan, nol di depan dibuang (satu `0` tetap
/// diizinkan), lalu titik ribuan ditambahkan langsung saat mengetik. Kursor
/// dipindah mengikuti jumlah digit di kiri kursor supaya tidak meloncat.
TextEditingValue formatRupiahEditingValue(TextEditingValue value) {
  final rawDigits = value.text.replaceAll(RegExp(r'[^0-9]'), '');
  if (rawDigits.isEmpty) {
    return const TextEditingValue();
  }
  final digits = stripLeadingZeros(rawDigits);
  final formatted = groupRupiahDigits(digits);

  final rawOffset = value.selection.baseOffset;
  final selectionEnd = rawOffset < 0
      ? value.text.length
      : (rawOffset > value.text.length ? value.text.length : rawOffset);
  final digitsBeforeCursor = value.text
      .substring(0, selectionEnd)
      .replaceAll(RegExp(r'[^0-9]'), '')
      .length;
  final digitIndex = digitsBeforeCursor > digits.length
      ? digits.length
      : digitsBeforeCursor;

  return TextEditingValue(
    text: formatted,
    selection: TextSelection.collapsed(
      offset: _offsetAfterDigits(formatted, digitIndex),
    ),
  );
}

/// Posisi setelah [digitIndex] digit pertama pada [formatted].
int _offsetAfterDigits(String formatted, int digitIndex) {
  if (digitIndex <= 0) {
    return 0;
  }
  var seen = 0;
  for (var index = 0; index < formatted.length; index++) {
    if (formatted[index] != '.') {
      seen++;
      if (seen == digitIndex) {
        return index + 1;
      }
    }
  }
  return formatted.length;
}

/// [TextInputFormatter] rupiah: digit saja, tanpa nol depan, bertitik ribuan.
class RupiahInputFormatter extends TextInputFormatter {
  const RupiahInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) => formatRupiahEditingValue(newValue);
}
