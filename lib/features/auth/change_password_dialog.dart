/// Dialog ganti kata sandi admin tanpa mengenkripsi ulang database.
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/services/app_bootstrap.dart';
import '../common/loading_texts.dart';
import '../common/password_field.dart';

/// Menampilkan dialog ganti kata sandi. Mengembalikan `true` bila berhasil.
Future<bool> showChangePasswordDialog(
  BuildContext context, {
  required Future<void> Function(String oldPassword, String newPassword)
  onChange,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _ChangePasswordDialog(onChange: onChange),
  );
  return result ?? false;
}

class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog({required this.onChange});

  final Future<void> Function(String oldPassword, String newPassword) onChange;

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _oldPassword = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirmPassword = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _oldPassword.dispose();
    _newPassword.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) {
      return;
    }
    if (_oldPassword.text.isEmpty) {
      setState(() => _error = 'Isi kata sandi lama dulu.');
      return;
    }
    if (_newPassword.text.length < 8) {
      setState(() => _error = 'Kata sandi baru minimal 8 karakter.');
      return;
    }
    if (_newPassword.text != _confirmPassword.text) {
      setState(() => _error = 'Kata sandi baru dan ulangannya belum sama.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onChange(_oldPassword.text, _newPassword.text);
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = error is BootstrapException
            ? error.message
            : 'Kata sandi gagal diganti. Coba lagi.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Ganti Kata Sandi Admin'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Database tidak dienkripsi ulang. Hanya bungkus kunci yang '
                'diganti, jadi prosesnya tetap perlu waktu.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              PasswordField(
                controller: _oldPassword,
                labelText: 'Kata sandi lama',
              ),
              const SizedBox(height: 12),
              PasswordField(
                controller: _newPassword,
                labelText: 'Kata sandi baru',
              ),
              const SizedBox(height: 12),
              PasswordField(
                controller: _confirmPassword,
                labelText: 'Ulangi kata sandi baru',
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
              if (_busy) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
                const SizedBox(height: 6),
                Text(
                  kChangePasswordText,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: const Text('Simpan'),
        ),
      ],
    );
  }
}
