/// Kesalahan domain untuk layanan `lib/domain/services/`.
///
/// Pesan tidak boleh memuat data rahasia (kunci, PIN, data pelanggan).
library;

/// Kesalahan dasar lapisan domain.
class DomainException implements Exception {
  const DomainException(this.message);

  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// Hasil operasi uang/qty melewati batas integer 64-bit bertanda.
class IntegerOverflowException extends DomainException {
  const IntegerOverflowException()
    : super('Operasi uang/qty melewati batas integer 64-bit.');
}

/// Payload retry berbeda untuk idempotency key yang sama.
class IdempotencyConflictException extends DomainException {
  const IdempotencyConflictException()
    : super('Payload berbeda untuk idempotency key yang sama.');
}

/// Stok tidak cukup saat opsi "tolak jika stok kurang" aktif.
class InsufficientStockException extends DomainException {
  const InsufficientStockException() : super('Stok tidak mencukupi.');
}

/// Input domain tidak valid (field kosong, qty <= 0, dsb).
class DomainValidationException extends DomainException {
  const DomainValidationException(super.message);
}

/// Operasi ditolak karena peran staf aktif tidak berwenang.
class DomainAuthorizationException extends DomainException {
  const DomainAuthorizationException(super.message);
}

/// Entitas yang dirujuk tidak ditemukan.
class DomainNotFoundException extends DomainException {
  const DomainNotFoundException(super.message);
}

/// Void ditolak karena mutasi cermin akan melanggar invarian persediaan.
class VoidInvariantConflictException extends DomainValidationException {
  const VoidInvariantConflictException()
    : super(
        'Void akan melanggar invarian persediaan; void transaksi yang lebih '
        'baru terlebih dahulu.',
      );
}

/// Nomor invoice eksplisit/otomatis bentrok dengan transaksi yang sudah ada.
class InvoiceConflictException extends DomainValidationException {
  const InvoiceConflictException()
    : super('Nomor invoice bentrok dengan transaksi yang sudah ada.');
}

/// Agregat SQL (`SUM`) melewati batas integer 64-bit.
class QueryOverflowException extends DomainException {
  const QueryOverflowException()
    : super('Agregat query melewati batas integer 64-bit.');
}
