/// Beranda tunggal yang berubah menurut peran operator aktif.
///
/// Pemilik, Admin, Gudang, dan Kasir memakai shell yang sama; konfigurasi di
/// `dashboard/role_home_config.dart` menentukan kartu ringkasan dan menu.
/// Menu utama ada di **side menu** (drawer) supaya badan beranda langsung
/// menampilkan ringkasan; kartu identitas staf tampil sebentar lalu naik dan
/// hilang agar tidak memakan ruang. Menu tetap dijaga kapabilitas di lapisan
/// domain; shell juga menolak pembukaan rute tanpa kapabilitas.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/fast_unlock_offer_store.dart';
import '../../domain/services/staff_roles.dart';
import '../../domain/services/store_backup_service.dart';
import '../audit/audit_screen.dart';
import '../backup/backup_screen.dart';
import '../common/help_screen.dart';
import '../dashboard/role_home_config.dart';
import '../dashboard/role_home_data.dart';
import '../pos/pos_history_screen.dart';
import '../pos/pos_screen.dart';
import '../products/products_screen.dart';
import '../reports/reports_screen.dart';
import '../settings/settings_screen.dart';
import '../setup/setup_screen.dart';
import '../stock/stock_screen.dart';
import '../sync/sync_screen.dart';
import 'change_password_dialog.dart';
import 'fast_unlock_offer_dialog.dart';

class RoleHomeShell extends StatefulWidget {
  const RoleHomeShell({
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
  State<RoleHomeShell> createState() => _RoleHomeShellState();
}

class _RoleHomeShellState extends State<RoleHomeShell>
    with SingleTickerProviderStateMixin {
  /// Lama kartu identitas staf tampil sebelum naik dan hilang.
  static const Duration _headerVisibleFor = Duration(seconds: 5);

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  late final AnimationController _headerReveal;

  RoleHomeData _data = const RoleHomeData.empty();
  bool _loadingMetrics = false;
  HomeMenuKind? _activeMenu;
  Timer? _headerHideTimer;
  bool _headerHideScheduled = false;

  AppSession get session => widget.session;

  String get _timezoneLabel =>
      kTimezoneChoices[session.storeTimezone] ?? session.storeTimezone;

  @override
  void initState() {
    super.initState();
    _headerReveal = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
      value: 1,
    );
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
      _loadDashboard();
      _runAutoBackupCheck();
      _maybeOfferFastUnlock();
    });
  }

  @override
  void dispose() {
    _headerHideTimer?.cancel();
    _headerReveal.dispose();
    super.dispose();
  }

  /// Menjalankan animasi kartu identitas: tampil 5 detik, lalu naik dan hilang.
  void _scheduleHeaderHide() {
    if (_headerHideScheduled) {
      return;
    }
    _headerHideScheduled = true;
    _headerHideTimer = Timer(_headerVisibleFor, () {
      if (!mounted) {
        return;
      }
      _headerReveal.reverse();
    });
  }

  /// Memuat kartu ringkasan sesuai konfigurasi peran aktif.
  Future<void> _loadDashboard() async {
    final config = RoleHomeConfig.forRole(session.activeStaffRole);
    if (config.metrics.isEmpty) {
      if (mounted) {
        setState(() {
          _data = const RoleHomeData.empty();
          _loadingMetrics = false;
        });
      }
      return;
    }
    if (mounted) {
      setState(() => _loadingMetrics = true);
    }
    final data = await RoleHomeDataLoader(session: session).load(config);
    if (!mounted) {
      return;
    }
    setState(() {
      _data = data;
      _loadingMetrics = false;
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

  /// Memeriksa jadwal cadangan otomatis setelah sesi terbuka.
  ///
  /// Hanya peran dengan `createBackup` yang menjalankannya; berjalan di latar
  /// belakang tanpa menahan login dan kegagalan hanya menjadi pemberitahuan.
  Future<void> _runAutoBackupCheck() async {
    if (!(session.activeStaffRole?.can(Capability.createBackup) ?? false)) {
      return;
    }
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

  /// Pesan ramah bila menu/aksi dipanggil tanpa kapabilitas.
  void _showDenied(StaffRole? role) {
    final message = role == null
        ? 'Pilih staf dulu sebelum membuka menu.'
        : 'Menu ini tidak tersedia untuk peran ${role.label}. '
              'Minta Pemilik bila perlu.';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _changePassword() async {
    final role = session.activeStaffRole;
    if (role == null || !role.can(Capability.changeStorePassword)) {
      _showDenied(role);
      return;
    }
    final changed = await showChangePasswordDialog(
      context,
      onChange: widget.onChangePassword,
    );
    if (!mounted || !changed) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Kata sandi admin sudah diganti.')),
    );
  }

  void _closeDrawer() {
    _scaffoldKey.currentState?.closeDrawer();
  }

  /// Membuka panduan penuh; isinya mengikuti menu beranda per peran.
  void _openHelp() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => HelpScreen(role: session.activeStaffRole),
      ),
    );
  }

  /// Membuka menu setelah memeriksa kapabilitas peran aktif.
  Future<void> _openMenu(HomeMenuKind menu) async {
    final role = session.activeStaffRole;
    if (role == null || !role.can(menu.capability)) {
      _showDenied(role);
      return;
    }
    setState(() => _activeMenu = menu);
    switch (menu) {
      case HomeMenuKind.pos:
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => PosScreen(session: session)),
        );
      case HomeMenuKind.products:
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ProductsScreen(session: session),
          ),
        );
      case HomeMenuKind.stock:
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => StockScreen(session: session),
          ),
        );
      case HomeMenuKind.reports:
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ReportsScreen(session: session),
          ),
        );
      case HomeMenuKind.audit:
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => AuditScreen(session: session, paths: widget.paths),
          ),
        );
      case HomeMenuKind.sync:
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => SyncScreen(session: session, paths: widget.paths),
          ),
        );
      case HomeMenuKind.backup:
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => BackupScreen(
              session: session,
              paths: widget.paths,
              onRestoreComplete: widget.onRestoreComplete,
            ),
          ),
        );
      case HomeMenuKind.settings:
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
      case HomeMenuKind.history:
      case HomeMenuKind.voidHistory:
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PosHistoryScreen(session: session),
          ),
        );
    }
    if (!mounted) {
      return;
    }
    setState(() => _activeMenu = null);
    await _loadDashboard();
  }

  ({String label, IconData icon}) _menuPresentation(HomeMenuKind menu) =>
      switch (menu) {
        HomeMenuKind.pos => (label: 'Kasir / POS', icon: Icons.point_of_sale),
        HomeMenuKind.products => (label: 'Produk', icon: Icons.inventory_2),
        HomeMenuKind.stock => (label: 'Stok & Gudang', icon: Icons.warehouse),
        HomeMenuKind.reports => (label: 'Laporan', icon: Icons.bar_chart),
        HomeMenuKind.audit => (
          label: 'Audit & Tutup Buku',
          icon: Icons.fact_check,
        ),
        HomeMenuKind.sync => (label: 'Sinkronisasi Data', icon: Icons.sync),
        HomeMenuKind.backup => (label: 'Cadangan / Backup', icon: Icons.backup),
        HomeMenuKind.settings => (label: 'Pengaturan', icon: Icons.settings),
        HomeMenuKind.history => (
          label: 'Riwayat Transaksi',
          icon: Icons.receipt_long,
        ),
        HomeMenuKind.voidHistory => (label: 'Ajukan Void', icon: Icons.undo),
      };

  Widget _buildHeader(BuildContext context, StaffRole? role) {
    final theme = Theme.of(context);
    final name = session.activeStaffName;
    final initial = (name == null || name.isEmpty)
        ? '?'
        : name.substring(0, 1).toUpperCase();
    return Card(
      key: const Key('home-role-header'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            CircleAvatar(radius: 24, child: Text(initial)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    role == null ? 'Staf belum dipilih' : (name ?? 'Staf'),
                    key: const Key('home-staff-name'),
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  if (role == null)
                    Text(
                      'Pilih staf dulu untuk membuka menu.',
                      key: const Key('home-staff-role'),
                      style: theme.textTheme.bodySmall,
                    )
                  else
                    Chip(
                      key: const Key('home-staff-role'),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      avatar: const Icon(Icons.badge_outlined, size: 18),
                      label: Text(role.label),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    'Zona waktu: $_timezoneLabel',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Kartu identitas yang tampil 5 detik lalu naik dan hilang.
  Widget _buildRevealingHeader(BuildContext context, StaffRole? role) {
    final curved = CurvedAnimation(
      parent: _headerReveal,
      curve: Curves.easeInOut,
    );
    return SizeTransition(
      key: const Key('home-role-header-reveal'),
      sizeFactor: curved,
      alignment: Alignment.topCenter,
      child: FadeTransition(
        opacity: curved,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _buildHeader(context, role),
        ),
      ),
    );
  }

  Widget _buildNoRole(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      key: const Key('home-no-operator'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Icon(
              Icons.person_search,
              size: 48,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 12),
            Text(
              'Staf belum dipilih',
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Pilih staf yang bertugas untuk membuka menu.',
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
            if (widget.onChangeStaff != null) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const Key('home-choose-operator'),
                onPressed: widget.onChangeStaff,
                icon: const Icon(Icons.person),
                label: const Text('Pilih Staf'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMetricCard(RoleHomeMetricView view, double width) {
    final theme = Theme.of(context);
    return SizedBox(
      width: width,
      child: Card(
        key: Key('home-metric-${view.metric.name}'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(view.label, style: theme.textTheme.bodySmall),
              const SizedBox(height: 6),
              Text(
                view.value,
                key: Key('home-metric-${view.metric.name}-value'),
                style: theme.textTheme.titleLarge,
              ),
              if (view.hint != null) ...[
                const SizedBox(height: 4),
                Text(view.hint!, style: theme.textTheme.bodySmall),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Side menu: ringkasan di beranda, semua menu utama, aksi cepat di bawah.
  Widget _buildDrawer(BuildContext context, StaffRole? role) {
    final theme = Theme.of(context);
    final config = RoleHomeConfig.forRole(role);
    final menus = <HomeMenuKind>[
      for (final menu in config.menus)
        if (role != null && role.can(menu.capability)) menu,
    ];
    final name = session.activeStaffName;
    return Drawer(
      key: const Key('home-drawer'),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Row(
                children: [
                  CircleAvatar(
                    child: Text(
                      (name == null || name.isEmpty)
                          ? '?'
                          : name.substring(0, 1).toUpperCase(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          session.storeName,
                          style: theme.textTheme.titleSmall,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          role == null
                              ? 'Staf belum dipilih'
                              : (name ?? 'Staf'),
                          style: theme.textTheme.bodySmall,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  ListTile(
                    key: const Key('drawer-home'),
                    selected: _activeMenu == null,
                    leading: const Icon(Icons.dashboard_outlined),
                    title: const Text('Beranda'),
                    onTap: _closeDrawer,
                  ),
                  for (final menu in menus)
                    ListTile(
                      key: Key('home-menu-${menu.name}'),
                      selected: _activeMenu == menu,
                      leading: Icon(_menuPresentation(menu).icon),
                      title: Text(_menuPresentation(menu).label),
                      onTap: () {
                        _closeDrawer();
                        _openMenu(menu);
                      },
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.onChangeStaff != null) ...[
                    OutlinedButton.icon(
                      key: const Key('home-change-staff-button'),
                      onPressed: () {
                        _closeDrawer();
                        widget.onChangeStaff!();
                      },
                      icon: const Icon(Icons.switch_account),
                      label: const Text('Ganti Staf'),
                    ),
                    const SizedBox(height: 8),
                  ],
                  FilledButton.icon(
                    key: const Key('home-lock-button'),
                    onPressed: () {
                      _closeDrawer();
                      widget.onLock();
                    },
                    icon: const Icon(Icons.lock_outline),
                    label: const Text('Kunci Toko'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final role = session.activeStaffRole;
    final config = RoleHomeConfig.forRole(role);
    final primaryMenu = config.primaryMenu;
    final canUsePrimary =
        primaryMenu != null && (role?.can(primaryMenu.capability) ?? false);
    final hasPasswordAccess =
        role?.can(Capability.changeStorePassword) ?? false;

    if (role != null && !_headerReveal.isDismissed) {
      _scheduleHeaderHide();
    }

    return Scaffold(
      key: _scaffoldKey,
      drawer: _buildDrawer(context, role),
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: IconButton(
          key: const Key('home-menu-button'),
          tooltip: 'Menu',
          onPressed: () => _scaffoldKey.currentState?.openDrawer(),
          icon: const Icon(Icons.menu),
        ),
        title: Text(session.storeName),
        actions: [
          if (hasPasswordAccess)
            IconButton(
              key: const Key('home-change-password'),
              tooltip: 'Ganti kata sandi',
              onPressed: _changePassword,
              icon: const Icon(Icons.password),
            ),
          IconButton(
            key: const Key('home-help'),
            tooltip: 'Bantuan',
            onPressed: _openHelp,
            icon: const Icon(Icons.help_outline),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final available = constraints.maxWidth - 32;
                final wide = available >= 700;
                final metricWidth = wide ? (available - 24) / 3 : available;
                return SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildRevealingHeader(context, role),
                      if (role == null) ...[
                        _buildNoRole(context),
                      ] else ...[
                        if (config.metrics.isNotEmpty) ...[
                          Text(
                            'Ringkasan hari ini',
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 8),
                          if (_loadingMetrics && _data.metrics.isEmpty)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 12),
                              child: LinearProgressIndicator(),
                            )
                          else
                            Wrap(
                              spacing: 12,
                              runSpacing: 12,
                              children: [
                                for (final view in _data.metrics)
                                  _buildMetricCard(view, metricWidth),
                              ],
                            ),
                          if (_data.hasPartialError) ...[
                            const SizedBox(height: 8),
                            Text(
                              'Sebagian ringkasan belum bisa dimuat. '
                              'Muat ulang beranda untuk mencoba lagi.',
                              key: const Key('home-metric-partial'),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.error,
                              ),
                            ),
                          ],
                          const SizedBox(height: 20),
                        ],
                        if (canUsePrimary) ...[
                          SizedBox(
                            height: 56,
                            child: FilledButton.icon(
                              key: const Key('home-primary-action'),
                              onPressed: () => _openMenu(primaryMenu),
                              icon: const Icon(Icons.point_of_sale),
                              label: const Text('Mulai Jualan'),
                            ),
                          ),
                          const SizedBox(height: 20),
                        ],
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
