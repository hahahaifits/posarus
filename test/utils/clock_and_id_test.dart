import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/utils/clock.dart';
import 'package:kasir_app/core/utils/id_gen.dart';

import 'dart:math';

void main() {
  group('Clock', () {
    test('Clock.fixed mengembalikan UTC yang sama', () {
      final clock = Clock.fixed(DateTime.utc(2026, 12, 19, 3, 4, 5, 6));
      expect(clock.nowUtc(), DateTime.utc(2026, 12, 19, 3, 4, 5, 6));
      expect(clock.nowIso8601(), '2026-12-19T03:04:05.006Z');
    });

    test('input waktu lokal dikonversi ke UTC', () {
      final local = DateTime(2026, 12, 19, 10, 4, 5, 6);
      final clock = Clock.fixed(local);
      expect(clock.nowUtc().isUtc, isTrue);
      expect(clock.nowUtc(), local.toUtc());
    });

    test('formatUtcIso8601 memakai milidetik dan akhiran Z', () {
      final text = formatUtcIso8601(DateTime.utc(2026, 1, 2, 3, 4, 5, 7));
      expect(text, '2026-01-02T03:04:05.007Z');
      expect(text.endsWith('Z'), isTrue);
      expect(text.length, 24);
    });
  });

  group('UuidV7Generator', () {
    test('format UUIDv7 kanonik, versi 7, varian RFC', () {
      final gen = UuidV7Generator(
        random: Random(1),
        clock: Clock.fixed(DateTime.utc(2026, 12, 19)),
      );
      final id = gen.nextId();
      expect(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-'
          r'[0-9a-f]{12}$',
        ).hasMatch(id),
        isTrue,
        reason: id,
      );
      expect(isUuidV7(id), isTrue);
      expect(isUuidV7('00000000-0000-4000-8000-000000000000'), isFalse);
    });

    test('timestamp embedded dan urutan naik mengikuti waktu', () {
      var now = DateTime.utc(2026, 12, 19, 3, 4, 5);
      final gen = UuidV7Generator(
        random: Random(2),
        clock: Clock(nowUtc: () => now),
      );
      final first = gen.nextId();
      now = now.add(const Duration(milliseconds: 1));
      final second = gen.nextId();
      expect(second.compareTo(first), greaterThan(0));

      final millis = DateTime.utc(2026, 12, 19, 3, 4, 5).millisecondsSinceEpoch;
      final encoded = int.parse(first.substring(0, 8), radix: 16);
      expect(encoded, (millis >> 16) & 0xFFFFFFFF);
    });

    test('unik untuk banyak ID pada timestamp sama', () {
      final gen = UuidV7Generator(
        random: Random(3),
        clock: Clock.fixed(DateTime.utc(2026, 12, 19)),
      );
      final ids = {for (var i = 0; i < 2000; i++) gen.nextId()};
      expect(ids, hasLength(2000));
    });

    test('jam mundur tetap menghasilkan ID yang naik', () {
      var now = DateTime.utc(2026, 12, 19, 3, 4, 5, 500);
      final gen = UuidV7Generator(
        random: Random(4),
        clock: Clock(nowUtc: () => now),
      );
      final first = gen.nextId();
      now = DateTime.utc(2026, 12, 19, 3, 4, 5, 100);
      final second = gen.nextId();
      expect(second.compareTo(first), greaterThan(0));
      expect(_embeddedMillis(second), _embeddedMillis(first));
    });

    test('sequence penuh menaikkan milidetik logis tanpa berputar', () {
      final gen = UuidV7Generator(
        random: _FixedRandom([0xFFF, 0, 0]),
        clock: Clock.fixed(DateTime.utc(2026, 12, 19)),
      );
      final first = gen.nextId();
      final second = gen.nextId();
      final third = gen.nextId();
      expect(_embeddedMillis(second), _embeddedMillis(first) + 1);
      expect(second.compareTo(first), greaterThan(0));
      expect(third.compareTo(second), greaterThan(0));
      expect(_embeddedMillis(third), _embeddedMillis(second));
      expect(second.substring(14, 18), '7000');
    });
  });
}

int _embeddedMillis(String id) =>
    int.parse('${id.substring(0, 8)}${id.substring(9, 13)}', radix: 16);

final class _FixedRandom implements Random {
  _FixedRandom(this._values);

  final List<int> _values;
  int _index = 0;

  @override
  int nextInt(int max) {
    final value = _values[_index % _values.length];
    _index += 1;
    return value % max;
  }

  @override
  double nextDouble() => 0;

  @override
  bool nextBool() => false;
}
