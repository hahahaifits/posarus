/// Validasi PIN staf, hash + salt per user, verifikasi constant-time, dan
/// perhitungan state backoff.
///
/// PIN adalah otorisasi UI + jejak audit, bukan lapisan enkripsi. Hash memakai
/// salt acak per user dan PBKDF2-HMAC-SHA256 tanpa bergantung pada DB.
library;

import 'dart:typed_data';

import '../errors.dart';
import 'kdf.dart';

/// Panjang PIN minimum.
const int kPinMinLength = 4;

/// Panjang PIN maksimum.
const int kPinMaxLength = 6;

/// Pola PIN `kPinMinLength`-`kPinMaxLength` digit angka, satu sumber aturan
/// untuk validasi di `core/` maupun `features/`.
final RegExp _pinFormatPattern = RegExp(
  '^[0-9]{$kPinMinLength,$kPinMaxLength}\$',
);

/// Panjang salt PIN per user dalam byte.
const int kPinSaltLengthBytes = 16;

/// Panjang hash PIN dalam byte.
const int kPinHashLengthBytes = 32;

/// Jumlah kegagalan sebelum akun dikunci.
const int kPinLockThreshold = 5;

/// Durasi kunci dasar dalam menit pada kegagalan ke-5.
const int kPinBaseLockMinutes = 5;

/// Durasi kunci maksimum dalam menit.
const int kPinMaxLockMinutes = 60;

/// Kesalahan format PIN.
class PinFormatException extends CoreException {
  const PinFormatException() : super('PIN harus 4-6 digit angka.');
}

/// Data PIN tersimpan per user (tanpa PIN mentah).
class PinRecord {
  PinRecord({
    required List<int> salt,
    required List<int> hash,
    this.failedAttempts = 0,
    this.lockedUntil,
  }) : salt = Uint8List.fromList(salt),
       hash = Uint8List.fromList(hash) {
    if (this.salt.length != kPinSaltLengthBytes) {
      throw const PinFormatException();
    }
    if (this.hash.length != kPinHashLengthBytes) {
      throw const PinFormatException();
    }
    if (failedAttempts < 0) {
      throw const PinFormatException();
    }
  }

  /// Salt acak per user.
  final Uint8List salt;

  /// Hash PIN.
  final Uint8List hash;

  /// Jumlah percobaan gagal beruntun.
  final int failedAttempts;

  /// Waktu kunci berakhir, atau null bila tidak terkunci.
  final DateTime? lockedUntil;

  /// State backoff dari record ini.
  PinBackoffState get backoff =>
      PinBackoffState(failedAttempts: failedAttempts, lockedUntil: lockedUntil);
}

/// State backoff PIN.
class PinBackoffState {
  const PinBackoffState({this.failedAttempts = 0, this.lockedUntil});

  /// Jumlah percobaan gagal beruntun.
  final int failedAttempts;

  /// Waktu kunci berakhir, atau null bila tidak terkunci.
  final DateTime? lockedUntil;
}

/// Layanan PIN.
class PinService {
  const PinService();

  /// True bila [pin] terdiri dari [kPinMinLength]-[kPinMaxLength] digit angka.
  bool isValidPinFormat(String pin) => _pinFormatPattern.hasMatch(pin);

  /// Melempar [PinFormatException] bila [pin] tidak valid.
  void requireValidPinFormat(String pin) {
    if (!isValidPinFormat(pin)) {
      throw const PinFormatException();
    }
  }

  /// Membuat record PIN baru dengan salt acak.
  ///
  /// [iterations] baku 600.000 untuk akun DB Utama; berkas temp `C&W` memakai
  /// [kCwPinPbkdf2Iterations] (25.000) lewat layanan staf lokal.
  Future<PinRecord> createPin(
    String pin, {
    int iterations = kPbkdf2DefaultIterations,
  }) async {
    requireValidPinFormat(pin);
    final salt = generateKdfSalt(length: kPinSaltLengthBytes);
    final hash = await deriveKeyFromPasswordInBackground(
      password: pin,
      salt: salt,
      iterations: iterations,
      outputLength: kPinHashLengthBytes,
    );
    try {
      return PinRecord(salt: salt, hash: hash);
    } finally {
      hash.fillRange(0, hash.length, 0);
    }
  }

  /// Memverifikasi [pin] terhadap [record] secara constant-time.
  ///
  /// PIN dengan format salah atau akun yang terkunci mengembalikan `false`.
  Future<bool> verifyPin({
    required String pin,
    required PinRecord record,
    DateTime? now,
    int iterations = kPbkdf2DefaultIterations,
  }) async {
    if (!isValidPinFormat(pin)) {
      return false;
    }
    if (isLocked(record.backoff, now: now)) {
      return false;
    }
    final candidate = await deriveKeyFromPasswordInBackground(
      password: pin,
      salt: record.salt,
      iterations: iterations,
      outputLength: kPinHashLengthBytes,
    );
    try {
      return constantTimeEquals(candidate, record.hash);
    } finally {
      candidate.fillRange(0, candidate.length, 0);
    }
  }

  /// Menghitung state setelah satu kegagalan.
  ///
  /// Kegagalan ke-1..4 belum mengunci. Mulai kegagalan ke-5 akun dikunci
  /// `5 * 2^(n-5)` menit, dibatasi maksimum 60 menit.
  PinBackoffState nextStateOnFailure(PinBackoffState state, {DateTime? now}) {
    final at = now ?? DateTime.now();
    final attempts = state.failedAttempts + 1;
    DateTime? lockedUntil;
    if (attempts >= kPinLockThreshold) {
      final exponent = (attempts - kPinLockThreshold).clamp(0, 4);
      final minutes = kPinBaseLockMinutes * (1 << exponent);
      final capped = minutes > kPinMaxLockMinutes
          ? kPinMaxLockMinutes
          : minutes;
      lockedUntil = at.add(Duration(minutes: capped));
    }
    return PinBackoffState(failedAttempts: attempts, lockedUntil: lockedUntil);
  }

  /// Mereset state setelah verifikasi berhasil.
  PinBackoffState nextStateOnSuccess() => const PinBackoffState();

  /// True bila [state] masih terkunci pada [now].
  bool isLocked(PinBackoffState state, {DateTime? now}) {
    final until = state.lockedUntil;
    if (until == null) {
      return false;
    }
    return (now ?? DateTime.now()).isBefore(until);
  }

  /// Membandingkan dua byte secara constant-time.
  bool constantTimeEquals(List<int> a, List<int> b) {
    var difference = a.length ^ b.length;
    final maxLength = a.length > b.length ? a.length : b.length;
    for (var i = 0; i < maxLength; i++) {
      final left = i < a.length ? a[i] : 0;
      final right = i < b.length ? b[i] : 0;
      difference |= left ^ right;
    }
    return difference == 0;
  }
}
