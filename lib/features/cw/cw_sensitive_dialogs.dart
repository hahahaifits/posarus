/// Dialog aksi sensitif `C&W`: hapus petugas lokal dan putuskan pairing.
///
/// Keduanya meminta bukti kehadiran perangkat lebih dulu: kunci layar/biometrik
/// di Android, kata sandi perangkat `C&W` di Windows. Putuskan pairing wajib
/// diketik `PUTUSKAN` karena menghapus berkas temp (transaksi yang belum
/// dikirim ikut hilang).
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/services/device_credential_guard.dart';

/// Konfirmasi hapus satu petugas lokal dari berkas temp perangkat.
Future<bool?> showCwDeleteStaffDialog(
  BuildContext context, {
  required String staffName,
  required bool useDeviceCredential,
  required DeviceCredentialGuard guard,
  required Future<void> Function(String password) verifyPassword,
}) => showDialog<bool>(
  context: context,
  builder: (context) => _CwSensitiveDialog(
    dialogKey: const Key('cw-delete-staff-dialog'),
    title: 'Hapus petugas $staffName?',
    message:
        'Petugas ini dihapus dari perangkat ini beserta PIN-nya. Kelola Staf '
        'di O&A tidak berubah; bila undangan berikutnya masih membawa petugas '
        'ini, ia akan muncul lagi dengan PIN baru.',
    confirmLabel: 'Hapus petugas',
    confirmKey: const Key('cw-delete-staff-confirm'),
    passwordKey: const Key('cw-delete-staff-password'),
    errorKey: const Key('cw-delete-staff-error'),
    useDeviceCredential: useDeviceCredential,
    guard: guard,
    verifyPassword: verifyPassword,
  ),
);

/// Konfirmasi putuskan pairing: hapus identitas + berkas temp perangkat.
///
/// [remainingRoleLabels] berisi label peran lain yang berkasnya masih ada di
/// perangkat ini. Jumlahnya menentukan apakah seed tanda tangan ikut dihapus.
Future<bool?> showCwForgetPairingDialog(
  BuildContext context, {
  required String deviceCode,
  required String roleLabel,
  List<String> remainingRoleLabels = const [],
  required bool useDeviceCredential,
  required DeviceCredentialGuard guard,
  required Future<void> Function(String password) verifyPassword,
}) => showDialog<bool>(
  context: context,
  builder: (context) => _CwSensitiveDialog(
    dialogKey: const Key('cw-unpair-dialog'),
    title: 'Putuskan pairing $deviceCode?',
    message: _forgetPairingMessage(
      roleLabel: roleLabel,
      remainingRoleLabels: remainingRoleLabels,
    ),
    confirmLabel: 'Putuskan pairing',
    confirmKey: const Key('cw-unpair-confirm'),
    passwordKey: const Key('cw-unpair-password'),
    errorKey: const Key('cw-unpair-error'),
    requirePhrase: 'PUTUSKAN',
    phraseKey: const Key('cw-unpair-phrase'),
    useDeviceCredential: useDeviceCredential,
    guard: guard,
    verifyPassword: verifyPassword,
  ),
);

String _forgetPairingMessage({
  required String roleLabel,
  required List<String> remainingRoleLabels,
}) {
  final base =
      'Berkas data peran $roleLabel di perangkat ini dihapus beserta DEK-nya. '
      'Transaksi yang belum dikirim ke O&A ikut hilang.';
  if (remainingRoleLabels.isEmpty) {
    return '$base Kunci tanda tangan perangkat ikut dihapus, jadi perangkat '
        'ini harus dipasangkan ulang dengan undangan baru.';
  }
  final others = remainingRoleLabels.join(' dan ');
  return '$base Kunci tanda tangan perangkat tetap disimpan karena peran '
      '$others masih terpasang; berkas peran itu tidak terpengaruh.';
}

class _CwSensitiveDialog extends StatefulWidget {
  const _CwSensitiveDialog({
    required this.dialogKey,
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.confirmKey,
    required this.passwordKey,
    required this.errorKey,
    required this.useDeviceCredential,
    required this.guard,
    required this.verifyPassword,
    this.requirePhrase,
    this.phraseKey,
  });

  final Key dialogKey;
  final String title;
  final String message;
  final String confirmLabel;
  final Key confirmKey;
  final Key passwordKey;
  final Key errorKey;
  final bool useDeviceCredential;
  final DeviceCredentialGuard guard;
  final Future<void> Function(String password) verifyPassword;

  /// Frasa yang wajib diketik (mis. `PUTUSKAN`); null bila tidak perlu.
  final String? requirePhrase;
  final Key? phraseKey;

  @override
  State<_CwSensitiveDialog> createState() => _CwSensitiveDialogState();
}

class _CwSensitiveDialogState extends State<_CwSensitiveDialog> {
  final _password = TextEditingController();
  final _phrase = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _phrase.dispose();
    super.dispose();
  }

  bool get _phraseOk {
    final wanted = widget.requirePhrase;
    if (wanted == null) {
      return true;
    }
    return _phrase.text.trim().toUpperCase() == wanted;
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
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
      return 'Kata sandi perangkat salah. Aksi tidak dijalankan.';
    }
    if (text.contains('dibatalkan') || text.contains('cancel')) {
      return 'Konfirmasi dibatalkan. Aksi tidak dijalankan.';
    }
    return 'Konfirmasi perangkat gagal. Aksi tidak dijalankan.';
  }

  Future<void> _confirm() async {
    if (!_phraseOk) {
      setState(() => _error = 'Ketik ${widget.requirePhrase} untuk melanjutkan.');
      return;
    }
    if (widget.useDeviceCredential) {
      await _run(widget.guard.confirm);
      return;
    }
    if (_password.text.isEmpty) {
      setState(() => _error = 'Isi kata sandi perangkat dulu.');
      return;
    }
    await _run(() => widget.verifyPassword(_password.text));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: widget.dialogKey,
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.message),
          if (widget.requirePhrase != null) ...[
            const SizedBox(height: 12),
            TextField(
              key: widget.phraseKey,
              controller: _phrase,
              enabled: !_busy,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: 'Ketik ${widget.requirePhrase}',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
          const SizedBox(height: 12),
          Text(
            widget.useDeviceCredential
                ? 'Konfirmasi dengan kunci layar/biometrik perangkat.'
                : 'Masukkan kata sandi perangkat C&W (bukan kata sandi O&A).',
            style: theme.textTheme.bodySmall,
          ),
          if (!widget.useDeviceCredential) ...[
            const SizedBox(height: 8),
            TextField(
              key: widget.passwordKey,
              controller: _password,
              obscureText: true,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Kata sandi perangkat',
              ),
              onSubmitted: (_) => _confirm(),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              key: widget.errorKey,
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
          key: widget.confirmKey,
          onPressed: _busy || !_phraseOk ? null : _confirm,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
