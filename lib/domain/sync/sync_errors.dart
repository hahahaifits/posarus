/// Kesalahan lapisan sync (ADR `0006`).
///
/// Pesan tidak boleh memuat kunci, `pairing_secret`, atau data pelanggan.
library;

import '../services/domain_errors.dart';

/// Kesalahan dasar lapisan `lib/domain/sync/`.
class SyncException extends DomainException {
  const SyncException(super.message);
}

/// Masukan/urutan batch tidak valid (field kosong, perangkat asing, dsb).
class SyncValidationException extends SyncException {
  const SyncValidationException(super.message);
}

/// Audit ulang batch gagal; seluruh batch wajib rollback.
///
/// [check] adalah kode cek pendek yang aman untuk log (mis. `sum_match`).
class SyncReauditException extends SyncException {
  SyncReauditException(this.check, this.detail)
    : super('Audit ulang gagal [$check]: $detail');

  final String check;
  final String detail;
}

/// Jenis peristiwa belum aktif pada fase 1 Track Pemisahan 2 Aplikasi.
class SyncPhaseException extends SyncException {
  const SyncPhaseException(super.message);
}
