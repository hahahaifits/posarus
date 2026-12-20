/// Exception domain untuk operasi backup dan restore.
///
/// Semua pesan sengaja tidak memuat DEK, password, recovery key, path rahasia,
/// atau isi data pelanggan. Detail teknis internal cukup dicatat di lapisan
/// pemanggil bila perlu.
library;

import '../../core/db/db_audit.dart';
import '../../core/errors.dart';

/// Kesalahan umum saat membuat paket backup.
class BackupException extends CoreException {
  const BackupException(super.message);
}

/// Backup dibatalkan karena cache stok/nilai tidak cocok dengan buku besar.
final class BackupAuditException extends BackupException {
  BackupAuditException(this.mismatches)
    : super(
        'Backup dibatalkan: audit cache stok menemukan '
        '${mismatches.length} produk tidak konsisten dengan buku besar.',
      );

  /// Daftar produk yang cache-nya tidak cocok.
  final List<StockCacheMismatch> mismatches;
}

/// Format paket/manifest backup tidak valid.
class BackupFormatException extends BackupException {
  const BackupFormatException(super.message);
}

/// Gagal menulis paket backup ke tujuan.
class BackupWriteException extends BackupException {
  const BackupWriteException(super.message);
}

/// Kunci paket belum disediakan saat membaca/menulis paket.
class BackupKeyRequiredException extends BackupException {
  const BackupKeyRequiredException()
    : super('Password atau kunci DEK paket wajib disediakan.');
}

/// Kesalahan umum saat restore.
class RestoreException extends CoreException {
  const RestoreException(super.message);
}

/// Autentikasi paket gagal: password/kunci salah atau ciphertext diubah.
class RestoreAuthenticationException extends RestoreException {
  const RestoreAuthenticationException()
    : super('Restore dibatalkan: autentikasi paket backup gagal.');
}

/// Paket restore berasal dari aplikasi dengan skema lebih baru.
///
/// Tipe ini menjadi penanda terstruktur untuk pemetaan kode log
/// `version_newer`, sehingga pemetaan tidak bergantung pada teks pesan.
final class RestoreVersionNewerException extends RestoreException {
  const RestoreVersionNewerException({
    required this.packageUserVersion,
    required this.appUserVersion,
  }) : super(
         'Restore dibatalkan: versi skema backup '
         '($packageUserVersion) lebih baru dari versi aplikasi '
         '($appUserVersion).',
       );

  /// `user_version` DB di dalam paket restore.
  final int packageUserVersion;

  /// `user_version` aplikasi yang sedang berjalan.
  final int appUserVersion;
}

/// Format paket restore tidak valid atau tidak lengkap.
class RestoreFormatException extends RestoreException {
  const RestoreFormatException(super.message);
}

/// Isi paket tidak cocok dengan manifest.
final class ManifestMismatchException extends RestoreException {
  const ManifestMismatchException(this.field)
    : super('Restore dibatalkan: manifest tidak cocok pada $field.');

  /// Nama field manifest yang tidak cocok (tanpa nilai rahasia).
  final String field;
}

/// Pemeriksaan integritas snapshot gagal.
class RestoreIntegrityException extends RestoreException {
  const RestoreIntegrityException(super.message);
}
