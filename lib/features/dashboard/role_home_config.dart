/// Konfigurasi beranda per peran RBAC.
///
/// Satu shell (`RoleHomeShell`) membaca [StaffRole] operator aktif lalu memakai
/// konfigurasi di sini untuk menentukan kartu ringkasan dan menu yang tampil.
/// Kapabilitas tetap berasal dari `staff_roles.dart`; konfigurasi ini hanya
/// memilih bagian yang relevan, bukan sumber izin baru.
library;

import '../../domain/services/staff_roles.dart';

/// Menu yang bisa dibuka dari beranda.
enum HomeMenuKind {
  /// Layar Kasir/POS.
  pos,

  /// Manajemen produk.
  products,

  /// Stok, restok, koreksi, dan transfer.
  stock,

  /// Laporan omzet/laba/void.
  reports,

  /// Cadangan dan pemulihan.
  backup,

  /// Profil toko, PIN, dan diagnostik.
  settings,

  /// Riwayat transaksi.
  history,

  /// Riwayat transaksi dengan panduan mengajukan void.
  voidHistory,

  /// Menu Audit: impor paket perangkat dan Tutup Buku.
  audit,

  /// Sinkronisasi Data: impor paket, perbarui undangan, batas sesi C&W.
  sync,
}

/// Kapabilitas yang menjaga tiap menu beranda.
extension HomeMenuKindCapability on HomeMenuKind {
  Capability get capability => switch (this) {
    HomeMenuKind.pos => Capability.sell,
    HomeMenuKind.products => Capability.manageProducts,
    HomeMenuKind.stock => Capability.viewStock,
    HomeMenuKind.reports => Capability.viewSalesReports,
    HomeMenuKind.backup => Capability.createBackup,
    HomeMenuKind.settings => Capability.manageStoreProfile,
    HomeMenuKind.history => Capability.sell,
    HomeMenuKind.voidHistory => Capability.requestVoid,
    HomeMenuKind.audit => Capability.auditBatchClosing,
    HomeMenuKind.sync => Capability.auditBatchClosing,
  };
}

/// Kartu ringkasan yang bisa tampil di beranda.
enum HomeMetric {
  /// Omzet hari toko ini.
  revenueToday,

  /// Laba kotor hari toko ini.
  grossProfitToday,

  /// Nilai modal persediaan.
  inventoryValue,

  /// Jumlah produk stok habis/minus.
  criticalStock,

  /// Jumlah produk yang modalnya belum diketahui.
  unknownCost,

  /// Jumlah gudang aktif.
  warehouseCount,

  /// Void terakhir hari ini.
  lastVoid,

  /// Cadangan terakhir yang tercatat.
  lastBackup,
}

/// Susunan beranda untuk satu peran.
final class RoleHomeConfig {
  const RoleHomeConfig({
    required this.menus,
    required this.metrics,
    this.primaryMenu,
  });

  /// Menu yang ditampilkan, sudah dalam urutan tampil.
  final List<HomeMenuKind> menus;

  /// Kartu ringkasan yang dimuat.
  final List<HomeMetric> metrics;

  /// Aksi utama besar (mis. "Mulai Jualan" untuk Kasir).
  final HomeMenuKind? primaryMenu;

  /// Pemilik: penjualan, persediaan, void, dan cadangan.
  static const RoleHomeConfig ownerConfig = RoleHomeConfig(
    menus: <HomeMenuKind>[
      HomeMenuKind.pos,
      HomeMenuKind.products,
      HomeMenuKind.stock,
      HomeMenuKind.reports,
      HomeMenuKind.audit,
      HomeMenuKind.sync,
      HomeMenuKind.backup,
      HomeMenuKind.settings,
    ],
    metrics: <HomeMetric>[
      HomeMetric.revenueToday,
      HomeMetric.grossProfitToday,
      HomeMetric.inventoryValue,
      HomeMetric.criticalStock,
      HomeMetric.lastVoid,
      HomeMetric.lastBackup,
    ],
  );

  /// Admin: operasional harian tanpa ekspos laba/persediaan keuangan.
  static const RoleHomeConfig adminConfig = RoleHomeConfig(
    menus: <HomeMenuKind>[
      HomeMenuKind.pos,
      HomeMenuKind.products,
      HomeMenuKind.stock,
      HomeMenuKind.reports,
      HomeMenuKind.audit,
      HomeMenuKind.sync,
      HomeMenuKind.backup,
      HomeMenuKind.settings,
    ],
    metrics: <HomeMetric>[
      HomeMetric.criticalStock,
      HomeMetric.unknownCost,
      HomeMetric.lastVoid,
      HomeMetric.lastBackup,
    ],
  );

  /// Gudang: stok dan produk saja.
  static const RoleHomeConfig warehouseConfig = RoleHomeConfig(
    menus: <HomeMenuKind>[HomeMenuKind.products, HomeMenuKind.stock],
    metrics: <HomeMetric>[
      HomeMetric.criticalStock,
      HomeMetric.inventoryValue,
      HomeMetric.warehouseCount,
    ],
  );

  /// Kasir: mulai jualan + riwayat/ajukan void.
  static const RoleHomeConfig cashierConfig = RoleHomeConfig(
    menus: <HomeMenuKind>[HomeMenuKind.history, HomeMenuKind.voidHistory],
    metrics: <HomeMetric>[],
    primaryMenu: HomeMenuKind.pos,
  );

  /// Tanpa operator: tidak ada menu atau ringkasan (deny by default).
  static const RoleHomeConfig none = RoleHomeConfig(
    menus: <HomeMenuKind>[],
    metrics: <HomeMetric>[],
  );

  /// Konfigurasi untuk [role]; `null` berarti belum ada operator.
  static RoleHomeConfig forRole(StaffRole? role) => switch (role) {
    StaffRole.owner => ownerConfig,
    StaffRole.admin => adminConfig,
    StaffRole.warehouse => warehouseConfig,
    StaffRole.cashier => cashierConfig,
    null => none,
  };
}

/// Judul beranda per peran.
String roleHomeTitle(StaffRole? role) => switch (role) {
  StaffRole.owner => 'Beranda Pemilik',
  StaffRole.admin => 'Beranda Admin',
  StaffRole.warehouse => 'Beranda Gudang',
  StaffRole.cashier => 'Beranda Kasir',
  null => 'Beranda',
};
