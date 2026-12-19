/// Kesalahan dasar yang dilempar lapisan `lib/core/`.
///
/// Semua pesan di sini tidak boleh memuat kunci database (hex DEK) atau
/// material rahasia lain. Hanya informasi yang aman untuk log/UI.
class CoreException implements Exception {
  const CoreException(this.message);

  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// Dilempar saat kunci database tidak berbentuk 64 karakter hex (32 byte).
class InvalidDatabaseKeyException extends CoreException {
  const InvalidDatabaseKeyException()
    : super('Kunci database harus tepat 64 karakter hex (32 byte).');
}

/// Dilempar saat binary yang dimuat bukan SQLCipher (anti-fallback).
///
/// Aplikasi wajib berhenti: jangan pernah lanjut dengan SQLite biasa.
class SqlCipherUnavailableException extends CoreException {
  const SqlCipherUnavailableException()
    : super(
        'PRAGMA cipher_version kosong atau gagal dibaca: binary aktif bukan '
        'SQLCipher atau status SQLCipher tidak dapat diverifikasi. '
        'Berhenti tanpa fallback ke SQLite biasa.',
      );
}

/// Kesalahan umum saat membuka/menyiapkan database.
class DatabaseException extends CoreException {
  const DatabaseException(super.message);
}

/// Kesalahan migrasi skema (versi tidak dikenal, gagal menerapkan, dsb).
class MigrationException extends CoreException {
  const MigrationException(super.message);
}

/// Satu baris pelanggaran dari `PRAGMA foreign_key_check`.
final class ForeignKeyViolation {
  const ForeignKeyViolation({
    required this.table,
    required this.rowId,
    required this.parentTable,
    required this.constraintIndex,
  });

  /// Tabel anak yang memuat baris bermasalah.
  final String table;

  /// `rowid` baris anak (null untuk WITHOUT ROWID).
  final int? rowId;

  /// Tabel induk yang tidak punya baris yang dimaksud.
  final String parentTable;

  /// Indeks constraint FK (kolom `fkid`).
  final int constraintIndex;

  @override
  String toString() =>
      'ForeignKeyViolation(table: $table, rowid: $rowId, '
      'parent: $parentTable, fkid: $constraintIndex)';
}

/// Dilempar saat rebuild/migrasi meninggalkan pelanggaran foreign key.
class ForeignKeyViolationException extends CoreException {
  ForeignKeyViolationException(this.violations)
    : super(
        'PRAGMA foreign_key_check menemukan ${violations.length} pelanggaran.',
      );

  final List<ForeignKeyViolation> violations;

  @override
  String toString() =>
      '${super.toString()} ${violations.map((v) => v.toString()).join('; ')}';
}
