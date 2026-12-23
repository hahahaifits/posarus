/// Peran staf dan matriks kapabilitas RBAC 4 tingkat.
///
/// Token peran disimpan apa adanya di `staff_users.role`:
/// `owner`, `admin`, `warehouse`, `cashier`. Label hanya untuk UI.
/// Deny by default: kapabilitas yang tidak ada di matriks peran ditolak.
library;

/// Peran staf yang dikenali skema v004.
enum StaffRole {
  /// Pemilik: akses penuh termasuk restore, retensi, dan kelola staf.
  owner(token: 'owner', label: 'Pemilik'),

  /// Admin: operasional harian tanpa hak pemilik (restore/staf).
  admin(token: 'admin', label: 'Admin'),

  /// Gudang: produk, stok, restok, koreksi, transfer; tanpa POS/laporan.
  warehouse(token: 'warehouse', label: 'Gudang'),

  /// Kasir: checkout POS, lihat katalog, ajukan void, kunci sesi.
  cashier(token: 'cashier', label: 'Kasir');

  const StaffRole({required this.token, required this.label});

  /// Token yang disimpan di `staff_users.role`.
  final String token;

  /// Label ramah untuk UI.
  final String label;

  /// Kapabilitas yang diberikan peran ini (deny by default untuk sisanya).
  Set<Capability> get capabilities => switch (this) {
    StaffRole.owner => Capability.values.toSet(),
    StaffRole.admin => const <Capability>{
      Capability.sell,
      Capability.requestVoid,
      Capability.approveVoid,
      Capability.auditBatchClosing,
      Capability.manageProducts,
      Capability.viewStock,
      Capability.manageStock,
      Capability.viewSalesReports,
      Capability.createBackup,
      Capability.manageStoreProfile,
      Capability.viewDiagnostics,
      Capability.changeOwnPin,
      Capability.quickUnlock,
      Capability.lockSession,
    },
    StaffRole.warehouse => const <Capability>{
      Capability.manageProducts,
      Capability.viewStock,
      Capability.manageStock,
      Capability.lockSession,
    },
    StaffRole.cashier => const <Capability>{
      Capability.sell,
      Capability.requestVoid,
      Capability.lockSession,
    },
  };

  /// True bila peran ini boleh melakukan [capability].
  bool can(Capability capability) => capabilities.contains(capability);

  /// Membaca token role; `null`/tidak dikenal dikembalikan sebagai `null`.
  ///
  /// Pemanggil wajib memperlakukan `null` sebagai "tanpa kapabilitas".
  static StaffRole? tryParse(String? token) {
    final normalized = token?.trim();
    if (normalized == null || normalized.isEmpty) {
      return null;
    }
    for (final role in StaffRole.values) {
      if (role.token == normalized) {
        return role;
      }
    }
    return null;
  }
}

/// Satu aksi yang dijaga di lapisan layanan.
enum Capability {
  /// Checkout penjualan dan baca katalog lewat POS.
  sell,

  /// Mengajukan void (kasir boleh meminta, bukan menyetujui).
  requestVoid,

  /// Menyetujui void dengan PIN owner/admin.
  approveVoid,

  /// Menu Audit: impor paket perangkat dan Tutup Buku/Batch Closing.
  auditBatchClosing,

  /// Buat/ubah produk, harga, satuan, aktif/nonaktif.
  manageProducts,

  /// Hapus produk permanen (khusus Pemilik).
  deleteProductPermanently,

  /// Lihat stok, mutasi, dan nilai persediaan.
  viewStock,

  /// Restok, koreksi stok, dan transfer antar gudang.
  manageStock,

  /// Laporan omzet, laba, terlaris, dan void.
  viewSalesReports,

  /// Buat/ekspor cadangan dan atur jadwal otomatis.
  createBackup,

  /// Pulihkan database dari paket `.enc` (khusus Pemilik).
  restoreBackup,

  /// Retensi/hapus berkas cadangan lama (khusus Pemilik).
  deleteBackup,

  /// Profil toko dan identitas struk.
  manageStoreProfile,

  /// Diagnostik dan info sistem.
  viewDiagnostics,

  /// Ganti kata sandi toko/pembuka database (khusus Pemilik).
  changeStorePassword,

  /// Kelola staf, peran, dan status aktif (khusus Pemilik).
  manageStaff,

  /// Reset/unlock PIN staf lain (khusus Pemilik).
  resetStaffPin,

  /// Ganti PIN sendiri.
  changeOwnPin,

  /// Buka Cepat biometrik (khusus Owner/Admin).
  quickUnlock,

  /// Kunci sesi. Semua peran boleh mengunci sesi sendiri.
  lockSession,
}
