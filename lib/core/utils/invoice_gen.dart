/// Pembuat nomor invoice `{4 kode perangkat}-{yymmdd zona toko}-{urutan}`.
///
/// Zona waktu toko diubah menjadi offset tetap. Database IANA/DST penuh tidak
/// dipakai (tanpa paket eksternal); lihat `StoreOffset.parse`.
library;

final RegExp _deviceCodePattern = RegExp(r'^[0-9A-Za-z]{4}$');

const Map<String, int> _fixedOffsets = {
  'utc': 0,
  'gmt': 0,
  'wib': 420,
  'wita': 480,
  'wit': 540,
  'asia/jakarta': 420,
  'asia/pontianak': 420,
  'asia/makassar': 480,
  'asia/ujung_pandang': 480,
  'asia/jayapura': 540,
};

final RegExp _numericOffsetPattern = RegExp(r'^([+-])(\d{2}):?(\d{2})$');
final RegExp _hourOffsetPattern = RegExp(r'^([+-])(\d{1,2})$');
final RegExp _prefixedPattern = RegExp(
  r'^(?:utc|gmt)(.+)$',
  caseSensitive: false,
);

/// Offset zona toko tetap dalam menit dari UTC.
final class StoreOffset implements Comparable<StoreOffset> {
  const StoreOffset(this.minutes);

  final int minutes;

  /// Nilai baku Indonesia (WIB/WITA/WIT) sebagai konstanta.
  static const StoreOffset wib = StoreOffset(420);
  static const StoreOffset wita = StoreOffset(480);
  static const StoreOffset wit = StoreOffset(540);
  static const StoreOffset utc = StoreOffset(0);

  /// Membaca nama zona/offset dari `settings.store_timezone`.
  ///
  /// Menerima nama baku Indonesia (`Asia/Jakarta`, `Asia/Makassar`,
  /// `Asia/Jayapura`), `UTC`/`GMT`, `WIB`/`WITA`/`WIT`, serta offset numerik
  /// `+07:00`, `-0330`, `UTC+7`, dan `GMT-3`.
  factory StoreOffset.parse(String value) {
    final raw = value.trim();
    if (raw.isEmpty) {
      throw ArgumentError('store_timezone kosong.');
    }

    final lower = raw.toLowerCase();
    final known = _fixedOffsets[lower];
    if (known != null) return StoreOffset(known);

    final numeric = _numericOffsetPattern.firstMatch(raw);
    if (numeric != null) {
      return StoreOffset(
        _signedMinutes(numeric.group(1)!, numeric.group(2)!, numeric.group(3)!),
      );
    }

    final hourOnly = _hourOffsetPattern.firstMatch(raw);
    if (hourOnly != null) {
      return StoreOffset(
        _signedMinutes(hourOnly.group(1)!, hourOnly.group(2)!, '00'),
      );
    }

    final prefixed = _prefixedPattern.firstMatch(raw);
    if (prefixed != null) {
      return StoreOffset.parse(prefixed.group(1)!);
    }

    throw ArgumentError('store_timezone tidak dikenal: "$value".');
  }

  static int _signedMinutes(String sign, String hours, String minutes) {
    final h = int.parse(hours);
    final m = int.parse(minutes);
    if (m > 59) {
      throw ArgumentError('Menit offset tidak valid.');
    }
    final total = h * 60 + m;
    return sign == '-' ? -total : total;
  }

  /// Menggeser waktu UTC ke waktu toko (masih bertipe UTC).
  DateTime toStoreTime(DateTime utc) =>
      utc.toUtc().add(Duration(minutes: minutes));

  @override
  int compareTo(StoreOffset other) => minutes.compareTo(other.minutes);
}

/// Komponen `yymmdd` menurut zona toko.
String invoiceDateYYMMDD(DateTime utc, StoreOffset storeOffset) {
  final local = storeOffset.toStoreTime(utc);
  final year = (local.year % 100).toString().padLeft(2, '0');
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  return '$year$month$day';
}

/// Nomor invoice sesuai format skema; [sequence] wajib >= 1.
String formatInvoiceNumber({
  required String deviceCode,
  required DateTime utc,
  required StoreOffset storeOffset,
  required int sequence,
}) {
  if (!_deviceCodePattern.hasMatch(deviceCode)) {
    throw ArgumentError('deviceCode harus tepat 4 karakter alfanumerik.');
  }
  if (sequence < 1) {
    throw ArgumentError('sequence invoice wajib >= 1.');
  }
  final date = invoiceDateYYMMDD(utc, storeOffset);
  return '$deviceCode-$date-${sequence.toString().padLeft(4, '0')}';
}
