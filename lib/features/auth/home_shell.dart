/// Shell menu utama setelah login.
///
/// Keenam menu (POS, produk, stok, laporan, backup, pengaturan) sudah aktif.
/// Profil toko dibaca ulang setiap kembali dari Pengaturan agar nama/zona waktu
/// langsung terlihat tanpa membuka ulang database.
///
/// Layar lebar (desktop) membatasi konten 980 px dan menyusun menu dua kolom;
/// layar sempit tetap satu kolom.
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/fast_unlock_offer_store.dart';
import '../../domain/services/staff_roles.dart';
import '../../domain/services/store_backup_service.dart';
import '../backup/backup_screen.dart';
import '../pos/pos_screen.dart';
import '../products/products_screen.dart';
import '../reports/reports_screen.dart';
import '../settings/settings_screen.dart';
import '../setup/setup_screen.dart';
import '../stock/stock_screen.dart';
import 'change_password_dialog.dart';
import 'fast_unlock_offer_dialog.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.session,
    required this.paths,
    required this.onLock,
    required this.onChangePassword,
    required this.onRestoreComplete,
    this.showReadyBanner = false,
    this.onChangeStaff,
    this.loadDeviceVaultStatus,
    this.onSetDeviceVaultEnabled,
    this.onTakeFastUnlockOffer,
    this.onRecordFastUnlockOfferChoice,
  });

  final AppSession session;
  final AppDataPaths paths;
  final VoidCallback onLock;
  final Future<void> Function(String oldPassword, String newPassword)
  onChangePassword;
  final VoidCallback onRestoreComplete;

  /// True tepat setelah toko baru selesai dibuat: tampilkan banner
  /// `Aplikasi siap digunakan` sekali saja (3 detik) lalu hilang.
  final bool showReadyBanner;

  /// Ganti operator tanpa menutup DEK. Null menyembunyikan aksi ini.
  final VoidCallback? onChangeStaff;

  /// Status Buka Cepat untuk kartu Pengaturan.
  final Future<DeviceVaultStatus> Function()? loadDeviceVaultStatus;

  /// Menyalakan/mematikan Buka Cepat dari Pengaturan.
  ///
  /// Kata sandi admin diverifikasi di lapisan domain; UI hanya meneruskan
  /// input pengguna dan tidak pernah menerima DEK.
  final Future<void> Function(bool enabled, String password)?
  onSetDeviceVaultEnabled;

  /// Penawaran Buka Cepat #2 setelah login kata sandi berikutnya.
  final Future<FastUnlockOffer?> Function()? onTakeFastUnlockOffer;

  /// Menyimpan pilihan penawaran Buka Cepat #2.
  final Future<void> Function(FastUnlockOffer offer, bool enabled)?
  onRecordFastUnlockOfferChoice;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

/// Satu kartu menu utama.
class _MenuItem {
  const _MenuItem({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
}

class _HomeShellState extends State<HomeShell> {
  AppSession get session => widget.session;

  String get _timezoneLabel =>
      kTimezoneChoices[session.storeTimezone] ?? session.storeTimezone;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      if (widget.showReadyBanner) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('Aplikasi siap digunakan'),
              duration: Duration(seconds: 3),
            ),
          );
      }
      _runAutoBackupCheck();
      _maybeOfferFastUnlock();
    });
  }

  /// Menampilkan penawaran Buka Cepat #2 sekali setelah login berhasil.
  ///
  /// Buka Cepat hanya untuk peran yang berwenang (Pemilik/Admin); peran lain
  /// tidak ditawari agar tidak menyimpan kunci di luar batas perannya.
  Future<void> _maybeOfferFastUnlock() async {
    if (!(session.activeStaffRole?.can(Capability.quickUnlock) ?? false)) {
      return;
    }
    final take = widget.onTakeFastUnlockOffer;
    if (take == null) {
      return;
    }
    FastUnlockOffer? offer;
    try {
      offer = await take();
    } on Object {
      return;
    }
    if (!mounted || offer == null) {
      return;
    }
    final enabled = await showFastUnlockOfferDialog(context, offer: offer);
    if (!mounted) {
      return;
    }
    final record = widget.onRecordFastUnlockOfferChoice;
    if (record != null) {
      try {
        await record(offer, enabled);
      } on Object {
        // Gagal menyimpan preferensi tidak boleh mengganggu sesi berjalan.
      }
    }
    if (!mounted) {
      return;
    }
    if (enabled) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Buka Cepat aktif. Kunci harian disimpan di perangkat ini.',
            ),
          ),
        );
    }
  }

  /// Memeriksa jadwal cadangan otomatis setelah sesi admin terbuka.
  ///
  /// Berjalan di latar belakang tanpa menahan login; kegagalan hanya menjadi
  /// pemberitahuan ringan dan tidak pernah membuat aplikasi crash.
  Future<void> _runAutoBackupCheck() async {
    final StoreBackupService service;
    try {
      service = StoreBackupService();
    } on Object {
      return;
    }
    AutoBackupRunResult result;
    try {
      result = await service.runAutoBackupIfDue(
        session: session,
        paths: widget.paths,
      );
    } on Object {
      return;
    }
    if (!mounted || !result.hasNotice) {
      return;
    }
    final message =
        result.errorMessage ??
        (result.retention != null && result.retention!.deletedCount > 0
            ? 'Cadangan otomatis dibuat. ${result.retention!.deletedCount} '
                  'cadangan lama dibersihkan.'
            : 'Cadangan otomatis sudah dibuat.');
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 4)),
      );
  }

  Future<void> _changePassword(BuildContext context) async {
    final changed = await showChangePasswordDialog(
      context,
      onChange: widget.onChangePassword,
    );
    if (!context.mounted || !changed) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Kata sandi admin sudah diganti.')),
    );
  }

  void _openPos(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => PosScreen(session: session)),
    );
  }

  void _openProducts(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ProductsScreen(session: session)),
    );
  }

  void _openStock(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => StockScreen(session: session)),
    );
  }

  void _openReports(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ReportsScreen(session: session)),
    );
  }

  void _openBackup(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BackupScreen(
          session: session,
          paths: widget.paths,
          onRestoreComplete: widget.onRestoreComplete,
        ),
      ),
    );
  }

  Future<void> _openSettings(BuildContext context) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(
          session: session,
          paths: widget.paths,
          loadDeviceVaultStatus: widget.loadDeviceVaultStatus,
          onSetDeviceVaultEnabled: widget.onSetDeviceVaultEnabled,
        ),
      ),
    );
    if (mounted) {
      // Nama toko/zona waktu di AppBar memakai nilai sesi terbaru.
      setState(() {});
    }
  }

  List<_MenuItem> _menus(BuildContext context) => [
    _MenuItem(
      icon: Icons.point_of_sale,
      title: 'Kasir / POS',
      subtitle: 'Scan barcode, bayar, dan lihat struk',
      onTap: () => _openPos(context),
    ),
    _MenuItem(
      icon: Icons.inventory_2,
      title: 'Produk',
      subtitle: 'Tambah produk, satuan, barcode, dan harga jual',
      onTap: () => _openProducts(context),
    ),
    _MenuItem(
      icon: Icons.warehouse,
      title: 'Stok & Gudang',
      subtitle: 'Cek stok, riwayat mutasi, restok, koreksi, dan transfer',
      onTap: () => _openStock(context),
    ),
    _MenuItem(
      icon: Icons.bar_chart,
      title: 'Laporan',
      subtitle: 'Omzet, laba, nilai persediaan, terlaris, dan void',
      onTap: () => _openReports(context),
    ),
    _MenuItem(
      icon: Icons.backup,
      title: 'Cadangan / Backup',
      subtitle: 'Buat berkas .enc, cek cadangan terakhir, dan pulihkan',
      onTap: () => _openBackup(context),
    ),
    _MenuItem(
      icon: Icons.settings,
      title: 'Pengaturan',
      subtitle: 'Profil toko, identitas struk, PIN, dan diagnostik',
      onTap: () => _openSettings(context),
    ),
  ];

  Widget _menuCard(_MenuItem menu) {
    return Card(
      child: ListTile(
        leading: Icon(menu.icon),
        title: Text(menu.title),
        subtitle: Text(menu.subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: menu.onTap,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(session.storeName),
        actions: [
          IconButton(
            tooltip: 'Ganti kata sandi',
            onPressed: () => _changePassword(context),
            icon: const Icon(Icons.password),
          ),
          if (widget.onChangeStaff != null)
            IconButton(
              key: const Key('home-change-staff'),
              tooltip: 'Ganti staf',
              onPressed: widget.onChangeStaff,
              icon: const Icon(Icons.switch_account),
            ),
          IconButton(
            key: const Key('home-lock'),
            tooltip: 'Kunci toko',
            onPressed: widget.onLock,
            icon: const Icon(Icons.lock),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 900;
                final menus = _menus(context);
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text(
                      'Zona waktu: $_timezoneLabel',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    Text('Menu Utama', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    if (wide)
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          for (final menu in menus)
                            SizedBox(
                              width: (constraints.maxWidth - 32 - 12) / 2,
                              child: _menuCard(menu),
                            ),
                        ],
                      )
                    else
                      for (final menu in menus) ...[
                        _menuCard(menu),
                        const SizedBox(height: 8),
                      ],
                    const SizedBox(height: 20),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: wide ? 460 : double.infinity,
                        child: widget.onChangeStaff == null
                            ? FilledButton.icon(
                                key: const Key('home-lock-button'),
                                onPressed: widget.onLock,
                                icon: const Icon(Icons.lock_outline),
                                label: const Text('Kunci Toko'),
                              )
                            : Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      key: const Key(
                                        'home-change-staff-button',
                                      ),
                                      onPressed: widget.onChangeStaff,
                                      icon: const Icon(Icons.switch_account),
                                      label: const Text('Ganti Staf'),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: FilledButton.icon(
                                      key: const Key('home-lock-button'),
                                      onPressed: widget.onLock,
                                      icon: const Icon(Icons.lock_outline),
                                      label: const Text('Kunci Toko'),
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
