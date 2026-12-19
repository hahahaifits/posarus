/// Shell menu utama sementara untuk fitur-fitur setelah login.
///
/// Fitur POS, produk, stok, laporan, backup, dan pengaturan akan mengisi menu
/// ini pada gelombang berikutnya.
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/services/app_bootstrap.dart';
import '../pos/pos_screen.dart';
import '../products/products_screen.dart';
import '../setup/setup_screen.dart';
import 'change_password_dialog.dart';

class HomeShell extends StatelessWidget {
  const HomeShell({
    super.key,
    required this.session,
    required this.onLock,
    required this.onChangePassword,
  });

  final AppSession session;
  final VoidCallback onLock;
  final Future<void> Function(String oldPassword, String newPassword)
  onChangePassword;

  String get _timezoneLabel =>
      kTimezoneChoices[session.storeTimezone] ?? session.storeTimezone;

  Future<void> _changePassword(BuildContext context) async {
    final changed = await showChangePasswordDialog(
      context,
      onChange: onChangePassword,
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
            onPressed: onLock,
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
            for (final item in const <({IconData icon, String label})>[
              (icon: Icons.warehouse, label: 'Stok & Gudang'),
              (icon: Icons.bar_chart, label: 'Laporan'),
              (icon: Icons.backup, label: 'Cadangan / Backup'),
              (icon: Icons.settings, label: 'Pengaturan'),
            ])
              Card(
                child: ListTile(
                  leading: Icon(item.icon),
                  title: Text(item.label),
                  subtitle: const Text('Belum tersedia di tahap ini'),
                  trailing: const Icon(Icons.lock_clock),
                  enabled: false,
                ),
              ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onLock,
              icon: const Icon(Icons.lock_outline),
              label: const Text('Kunci / Keluar'),
            ),
          ],
        ),
      ),
    );
  }
}
