/// Normalisasi nomor HP pelanggan Indonesia ke bentuk baku `628...`.
///
/// Aturan (selaras `docs/schema_v2.md` bagian `customers`):
/// - hanya digit; spasi, `-`, `.`, `(`, `)`, dan `+` dibuang;
/// - awalan `62` dipertahankan, awalan `0` diganti `62`, awalan `8`
///   ditambah `62`;
/// - hasil wajib diawali `628` dengan panjang 10-15 digit;
/// - kosong, nomor rumah (`021...`), atau teks tanpa digit mengembalikan
///   `null`.
///
/// Fungsi ini murni (tanpa I/O), sehingga dipakai migrasi v003 dan nanti
/// validasi form pelanggan/struk WhatsApp. `null` berarti "tidak ada nomor
/// valid"; pemanggil yang perlu membedakan kosong vs salah mengecek input
/// mentahnya sendiri.
String? normalizePhoneNumber(String? raw) {
  if (raw == null) return null;

  final digits = raw.replaceAll(RegExp('[^0-9]'), '');
  if (digits.isEmpty) return null;

  final String candidate;
  if (digits.startsWith('62')) {
    candidate = digits;
  } else if (digits.startsWith('0')) {
    candidate = '62${digits.substring(1)}';
  } else if (digits.startsWith('8')) {
    candidate = '62$digits';
  } else {
    return null;
  }

  if (candidate.length < 10 || candidate.length > 15) return null;
  if (!candidate.startsWith('628')) return null;
  return candidate;
}
