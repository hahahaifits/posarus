/// Shell menu utama setelah login.
///
/// Keenam menu (POS, produk, stok, laporan, backup, pengaturan) sudah aktif.
/// Profil toko dibaca ulang setiap kembali dari Pengaturan agar nama/zona waktu
/// langsung terlihat tanpa membuka ulang database.
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/services/app_bootstrap.dart';
import '../backup/backup_screen.dart';
import '../pos/pos_screen.dart';
import '../products/products_screen.dart';
import '../reports/reports_screen.dart';
import '../settings/settings_screen.dart';
import '../setup/setup_screen.dart';
import '../stock/stock_screen.dart';
import 'change_password_dialog.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.session,
    required this.paths,
    required this.onLock,
    required this.onChangePassword,
    required this.onRestoreComplete,
  });

  final AppSession session;
  final AppDataPaths paths;
  final VoidCallback onLock;
  final Future<void> Function(String oldPassword, String newPassword)
  onChangePassword;
  final VoidCallback onRestoreComplete;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  AppSession get session => widget.session;

  String get _timezoneLabel =>
      kTimezoneChoices[session.storeTimezone] ?? session.storeTimezone;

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
        builder: (_) => SettingsScreen(session: session, paths: widget.paths),
      ),
    );
    if (mounted) {
      // Nama toko/zona waktu di AppBar memakai nilai sesi terbaru.
      setState(() {});
    }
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
          IconButton(
            tooltip: 'Kunci / Keluar',
            onPressed: widget.onLock,
            icon: const Icon(Icons.lock),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              color: theme.colorScheme.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Toko siap digunakan',
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 6),
                    Text('Zona waktu: $_timezoneLabel'),
                    const SizedBox(height: 6),
                    Text(
                      'Data tersimpan terkunci di perangkat ini. Tekan '
                      '"Kunci / Keluar" bila meninggalkan perangkat.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text('Menu Utama', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Card(
              child: ListTile(
                leading: const Icon(Icons.point_of_sale),
                title: const Text('Kasir / POS'),
                subtitle: const Text('Scan barcode, bayar, dan lihat struk'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openPos(context),
              ),
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.inventory_2),
                title: const Text('Produk'),
                subtitle: const Text(
                  'Tambah produk, satuan, barcode, dan harga jual',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openProducts(context),
              ),
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.warehouse),
                title: const Text('Stok & Gudang'),
                subtitle: const Text(
                  'Cek stok, riwayat mutasi, restok, koreksi, dan transfer',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openStock(context),
              ),
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.bar_chart),
                title: const Text('Laporan'),
                subtitle: const Text(
                  'Omzet, laba, nilai persediaan, terlaris, dan void',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openReports(context),
              ),
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.backup),
                title: const Text('Cadangan / Backup'),
                subtitle: const Text(
                  'Buat berkas .enc, cek cadangan terakhir, dan pulihkan',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openBackup(context),
              ),
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.settings),
                title: const Text('Pengaturan'),
                subtitle: const Text(
                  'Profil toko, identitas struk, PIN, dan diagnostik',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openSettings(context),
              ),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: widget.onLock,
              icon: const Icon(Icons.lock_outline),
              label: const Text('Kunci / Keluar'),
            ),
          ],
        ),
      ),
    );
  }
}
