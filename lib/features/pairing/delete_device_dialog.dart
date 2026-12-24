/// Dialog konfirmasi "Hapus perangkat" di Menu Audit `O&A`.
///
/// Berbeda dengan "Putuskan", aksi ini menyembunyikan baris perangkat dari
/// daftar hidup (`deleted_at`). Baris tetap tersimpan sebagai riwayat paket dan
/// audit, dan kode perangkat tidak bisa dipakai ulang. Bukti kehadiran tetap
/// diminta: kunci layar/biometrik di Android, kata sandi admin di Windows.
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/services/device_credential_guard.dart';

/// Dialog konfirmasi hapus permanen perangkat.
///
/// Mengembalikan `true` hanya setelah kredensial perangkat terverifikasi.
class DeleteDeviceDialog extends StatefulWidget {
  const DeleteDeviceDialog({
    super.key,
    required this.deviceCode,
    required this.roleLabel,
    required this.useDeviceCredential,
    required this.credentialGuard,
    required this.verifyPassword,
  });

  final String deviceCode;
  final String roleLabel;

  /// True di Android: minta kunci layar/biometrik, bukan kata sandi.
  final bool useDeviceCredential;
  final DeviceCredentialGuard credentialGuard;

  /// Verifikasi kata sandi admin; melempar error dengan pesan ramah.
  final Future<void> Function(String password) verifyPassword;

  @override
  State<DeleteDeviceDialog> createState() => _DeleteDeviceDialogState();
}

class _DeleteDeviceDialogState extends State<DeleteDeviceDialog> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _confirmWithCredential() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.credentialGuard.confirm();
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on DeviceCredentialException catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error.message;
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Kunci layar perangkat tidak dapat diverifikasi.';
        });
      }
    }
  }

  Future<void> _confirmWithPassword() async {
    if (_password.text.isEmpty) {
      setState(() => _error = 'Isi kata sandi admin dulu.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.verifyPassword(_password.text);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _messageFor(error);
        });
      }
    }
  }

  static String _messageFor(Object error) {
    final text = error.toString();
    if (text.contains('salah')) {
      return 'Kata sandi admin salah. Perangkat belum dihapus.';
    }
    return 'Kata sandi admin tidak dapat diverifikasi. Coba lagi.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('pair-delete-dialog'),
      title: Text('Hapus perangkat ${widget.deviceCode}?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Perangkat ${widget.deviceCode} (${widget.roleLabel}) hilang dari '
            'daftar dan tidak bisa dipasangkan lagi dengan kode yang sama. '
            'Riwayat paket, transaksi, dan audit tetap tersimpan.',
          ),
          const SizedBox(height: 12),
          Text(
            widget.useDeviceCredential
                ? 'Konfirmasi dengan kunci layar/biometrik perangkat.'
                : 'Masukkan kata sandi admin untuk melanjutkan.',
            style: theme.textTheme.bodySmall,
          ),
          if (!widget.useDeviceCredential) ...[
            const SizedBox(height: 8),
            TextField(
              key: const Key('pair-delete-password'),
              controller: _password,
              obscureText: true,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Kata sandi admin',
              ),
              onSubmitted: (_) => _confirmWithPassword(),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              key: const Key('pair-delete-error'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('pair-delete-confirm'),
          onPressed: _busy
              ? null
              : widget.useDeviceCredential
              ? _confirmWithCredential
              : _confirmWithPassword,
          child: const Text('Hapus'),
        ),
      ],
    );
  }
}
