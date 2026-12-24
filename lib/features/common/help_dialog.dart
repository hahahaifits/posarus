/// Dialog bantuan singkat dari beranda.
///
/// Isi sengaja pendek: satu baris per fungsi utama, disesuaikan dengan peran
/// yang sedang bertugas. Detail teknis tetap ada di dokumentasi, bukan di UI.
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/services/staff_roles.dart';

/// Membuka dialog bantuan untuk [role] aktif.
Future<void> showAppHelp(BuildContext context, {StaffRole? role}) {
  return showDialog<void>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      return AlertDialog(
        key: const Key('help-dialog'),
        title: const Row(
          children: [
            Icon(Icons.help_outline),
            SizedBox(width: 8),
            Text('Bantuan'),
          ],
        ),
        content: SizedBox(
          width: 380,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final entry in _entriesFor(role))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          entry.icon,
                          size: 18,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Text(entry.text)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            key: const Key('help-close'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Mengerti'),
          ),
        ],
      );
    },
  );
}

/// Satu baris bantuan.
final class _HelpEntry {
  const _HelpEntry(this.icon, this.text);

  final IconData icon;
  final String text;
}

List<_HelpEntry> _entriesFor(StaffRole? role) {
  final entries = <_HelpEntry>[
    const _HelpEntry(
      Icons.point_of_sale,
      'Bayar: pindai/ketik barcode, isi uang diterima, lalu tekan Bayar.',
    ),
    const _HelpEntry(
      Icons.share_outlined,
      'Struk: tombol Bagikan mengirim gambar struk ke WhatsApp atau aplikasi '
      'lain.',
    ),
    const _HelpEntry(
      Icons.switch_account,
      'Ganti staf: ikon akun di kanan atas. PIN staf tetap diminta.',
    ),
    const _HelpEntry(
      Icons.lock_outline,
      'Kunci toko: tombol di bawah menu. Buka lagi dengan kata sandi, PIN, '
      'atau Buka Cepat.',
    ),
    const _HelpEntry(
      Icons.backup_outlined,
      'Cadangan: Pengaturan → Cadangan. Simpan berkas .enc ke tempat aman.',
    ),
  ];
  if (role == StaffRole.owner || role == StaffRole.admin) {
    entries.add(
      const _HelpEntry(
        Icons.receipt_long,
        'Struk toko: Pengaturan → Identitas Struk dan Kustomisasi Struk.',
      ),
    );
  }
  return entries;
}
