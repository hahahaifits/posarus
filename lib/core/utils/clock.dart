/// Sumber waktu UTC yang mudah di-inject untuk pengujian.
library;

/// Jam aplikasi. Default memakai waktu sistem dalam UTC.
class Clock {
  Clock({DateTime Function()? nowUtc}) : _nowUtc = nowUtc ?? _systemNowUtc;

  final DateTime Function() _nowUtc;

  /// Jam tetap untuk tes.
  factory Clock.fixed(DateTime value) => Clock(nowUtc: () => value);

  /// Waktu sekarang dalam UTC.
  DateTime nowUtc() {
    final value = _nowUtc();
    return value.isUtc ? value : value.toUtc();
  }

  /// Waktu sekarang sebagai ISO-8601 UTC dengan presisi milidetik.
  String nowIso8601() => formatUtcIso8601(nowUtc());

  static DateTime _systemNowUtc() => DateTime.now().toUtc();
}

/// Format ISO-8601 UTC berakhiran `Z` dengan presisi milidetik.
String formatUtcIso8601(DateTime value) {
  final utc = value.toUtc();
  final year = utc.year.toString().padLeft(4, '0');
  final month = utc.month.toString().padLeft(2, '0');
  final day = utc.day.toString().padLeft(2, '0');
  final hour = utc.hour.toString().padLeft(2, '0');
  final minute = utc.minute.toString().padLeft(2, '0');
  final second = utc.second.toString().padLeft(2, '0');
  final millisecond = utc.millisecond.toString().padLeft(3, '0');
  return '$year-$month-${day}T$hour:$minute:$second.${millisecond}Z';
}
