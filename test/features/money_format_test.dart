/// Tes formatter rupiah: hanya digit, tanpa nol depan, titik ribuan langsung.
library;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/features/products/money_format.dart';

TextEditingValue _value(String text, {int? cursor}) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: cursor ?? text.length),
);

void main() {
  const formatter = RupiahInputFormatter();

  String apply(String input, {int? cursor}) => formatter
      .formatEditUpdate(_value(''), _value(input, cursor: cursor))
      .text;

  test('menambah titik ribuan tanpa mengubah angka', () {
    expect(apply('100000'), '100.000');
    expect(apply('1000'), '1.000');
    expect(apply('999'), '999');
    expect(apply('1000000'), '1.000.000');
  });

  test('membuang nol di depan dan tetap izinkan satu nol', () {
    expect(apply('01000'), '1.000');
    expect(apply('0001000'), '1.000');
    expect(apply('0'), '0');
    expect(apply('000'), '0');
  });

  test('isian kosong atau tanpa digit menghasilkan kosong', () {
    expect(apply(''), '');
    expect(apply('abc'), '');
  });

  test('karakter selain digit dibuang', () {
    expect(apply('Rp 15.000'), '15.000');
    expect(apply('12a3b4'), '1.234');
    expect(apply('-5000'), '5.000');
  });

  test('kursor tetap di ujung setelah digit terakhir', () {
    final result = formatter.formatEditUpdate(
      _value('10000'),
      _value('100000'),
    );
    expect(result.text, '100.000');
    expect(
      result.selection.baseOffset,
      result.text.length,
      reason: 'kursor mengikuti digit terakhir, bukan meloncat ke awal',
    );
  });

  test('parseRupiah membaca angka bertitik sebagai INTEGER', () {
    expect(parseRupiah('100.000'), 100000);
    expect(parseRupiah('Rp 15.000'), 15000);
    expect(parseRupiah('0'), 0);
    expect(parseRupiah(''), isNull);
    expect(parseRupiah('abc'), isNull);
    expect(formatRupiahInput(15000), '15.000');
  });
}
