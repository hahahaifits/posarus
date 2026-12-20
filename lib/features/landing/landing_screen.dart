/// Layar awal saat perangkat belum punya toko (`auth_meta.json` belum ada).
///
/// Dua jalur: buat toko baru (setup) atau pulihkan dari berkas `.enc` yang
/// sudah ada. Layar ini sengaja ringkas: logo, nama aplikasi, satu kalimat
/// penjelas, lalu dua tombol.
library;

import 'package:material_ui/material_ui.dart';

import '../common/keyboard_dismiss.dart';

class LandingScreen extends StatelessWidget {
  const LandingScreen({
    super.key,
    required this.onCreateStore,
    required this.onRestore,
  });

  /// Membuka formulir `Buat Toko Baru`.
  final VoidCallback onCreateStore;

  /// Membuka layar pulihkan dari cadangan `.enc`.
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DismissKeyboard(
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Center(
                      child: Container(
                        width: 96,
                        height: 96,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.storefront,
                          size: 52,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'posarus',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Kasir, stok, dan laporan warung — jalan tanpa internet.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 32),
                    FilledButton.icon(
                      key: const Key('landing-create-store'),
                      onPressed: onCreateStore,
                      icon: const Icon(Icons.add_business),
                      label: const Text('Buat Toko Baru'),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      key: const Key('landing-restore'),
                      onPressed: onRestore,
                      icon: const Icon(Icons.restore),
                      label: const Text('Masuk / Pulihkan dari Cadangan'),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'Data toko disimpan terkunci di perangkat ini dan tidak '
                      'dikirim ke internet.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
