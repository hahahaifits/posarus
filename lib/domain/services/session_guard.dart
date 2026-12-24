/// Penjaga kapabilitas untuk operasi domain yang peka peran.
///
/// Tidak ada fallback ke `adminStaffId`: bila sesi belum punya staf aktif
/// ([AppSession.activeStaffRole] null), semua operasi dijaga ditolak.
library;

import 'app_bootstrap.dart';
import 'domain_errors.dart';
import 'staff_roles.dart';

/// Memastikan staf aktif di [session] boleh melakukan [capability].
///
/// Melempar [DomainAuthorizationException] bila belum ada staf aktif atau
/// matriks peran tidak memuat kapabilitas tersebut.
StaffRole requireCapability(AppSession session, Capability capability) {
  final role = session.activeStaffRole;
  if (role == null) {
    throw const DomainAuthorizationException(
      'Pilih staf yang bertugas terlebih dahulu. Aksi ini butuh peran yang '
      'berwenang.',
    );
  }
  if (!role.can(capability)) {
    throw DomainAuthorizationException(
      'Akses ditolak. Peran ${role.label} tidak berwenang untuk aksi ini.',
    );
  }
  return role;
}

/// Memastikan staf [staffId] (mis. pemegang sesi) boleh melakukan
/// [capability], tanpa mengubah staf aktif.
///
/// Dipakai untuk aksi yang diotorisasi PIN staf lain, seperti persetujuan void
/// oleh owner/admin saat kasir yang sedang bertugas.
StaffRole requireStaffCapability(
  AppSession session,
  String? staffId,
  Capability capability,
) {
  if (staffId == null) {
    throw const DomainAuthorizationException(
      'Staf yang berwenang tidak ditemukan. Masuk kembali sebagai Pemilik '
      'atau Admin.',
    );
  }
  final rows = session.database.select(
    'SELECT role, is_active FROM staff_users '
    'WHERE id = ? AND deleted_at IS NULL',
    [staffId],
  );
  if (rows.isEmpty || (rows.first['is_active'] as int) != 1) {
    throw const DomainAuthorizationException(
      'Staf yang berwenang tidak ditemukan atau sudah dinonaktifkan.',
    );
  }
  final role = StaffRole.tryParse(rows.first['role'] as String?);
  if (role == null || !role.can(capability)) {
    throw const DomainAuthorizationException(
      'Akses ditolak. Staf yang berwenang untuk aksi ini tidak tersedia.',
    );
  }
  return role;
}
