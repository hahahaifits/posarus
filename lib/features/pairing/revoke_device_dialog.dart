/// Dialog konfirmasi "Putuskan perangkat" di Menu Audit/Sinkronisasi Data.
///
/// Aksi ini tidak menghapus baris: `revoked_at` diisi sekali dan paket
/// berikutnya dikarantina `device_revoked` (ADR `0006` §2). Bukti kehadiran
/// perangkat diminta lebih dulu — kunci layar/biometrik di Android, kata sandi
/// admin di Windows.
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/services/device_credential_guard.dart';

/// Dialog konfirmasi pencabutan perangkat.
///
/// Mengembalikan `true` hanya setelah kredensial perangkat terverifikasi.
class RevokeDeviceDialog extends StatefulWidget {
  const RevokeDeviceDialog({
    super.key,
    required this.deviceCode,
    required this.roleLabel,
    required this.paired,
    required this.useDeviceCredential,
    required this.credentialGuard,
    required this.verifyPassword,
  });

  final String deviceCode;
  final String roleLabel;
  final bool paired;

  /// True di Android: minta kunci layar/biometrik, bukan kata sandi.
  final bool useDeviceCredential;
  final DeviceCredentialGuard credentialGuard;

  /// Verifikasi kata sandi admin; melempar error dengan pesan ramah.
  final Future<void> Function(String password) verifyPassword;

  @override
  State<RevokeDeviceDialog> createState() => _RevokeDeviceDialogState();
}

class _RevokeDeviceDialogState extends State<RevokeDeviceDialog> {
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
      return 'Kata sandi admin salah. Perangkat belum diputuskan.';
    }
    return 'Kata sandi admin tidak dapat diverifikasi. Coba lagi.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('pair-revoke-dialog'),
      title: Text(
        widget.paired
            ? 'Putuskan perangkat ${widget.deviceCode}?'
            : 'Batalkan undangan ${widget.deviceCode}?',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.paired
                ? 'Perangkat ${widget.deviceCode} (${widget.roleLabel}) tidak '
                      'bisa mengirim paket baru setelah dicabut. Paket lama '
                      'tetap diterima, paket baru masuk karantina '
                      '"device_revoked". Riwayat perangkat tetap disimpan.'
                : 'Undangan ${widget.deviceCode} (${widget.roleLabel}) akan '
                      'dibatalkan. Balasan yang telanjur dibuat tidak bisa '
                      'diimpor lagi.',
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
              key: const Key('pair-revoke-password'),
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
              key: const Key('pair-revoke-error'),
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
          key: const Key('pair-revoke-confirm'),
          onPressed: _busy
              ? null
              : widget.useDeviceCredential
              ? _confirmWithCredential
              : _confirmWithPassword,
          child: Text(widget.paired ? 'Putuskan' : 'Batalkan'),
        ),
      ],
    );
  }
}
