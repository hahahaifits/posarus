/// Layar masuk admin: kata sandi, lupa kata sandi (recovery key), dan ganti
/// kata sandi tanpa enkripsi ulang database.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/crypto/recovery_key.dart';
import '../../domain/services/app_bootstrap.dart';

/// Layar autentikasi admin.
class AuthScreen extends StatefulWidget {
  const AuthScreen({
    super.key,
    required this.onLogin,
    required this.onResetPassword,
    required this.onUnlocked,
  });

  /// Membuka sesi dengan kata sandi admin.
  final Future<AppSession> Function(String password) onLogin;

  /// Mengatur ulang kata sandi admin dengan recovery key.
  final Future<void> Function(String recoveryKey, String newPassword)
  onResetPassword;

  /// Dipanggil setelah sesi terbuka.
  final void Function(AppSession session) onUnlocked;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _password = TextEditingController();
  final _recoveryKey = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirmNewPassword = TextEditingController();
  bool _recoveryMode = false;
  bool _busy = false;
  String? _error;
  String? _notice;

  @override
  void dispose() {
    _password.dispose();
    _recoveryKey.dispose();
    _newPassword.dispose();
    _confirmNewPassword.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (_busy) {
      return;
    }
    if (_password.text.isEmpty) {
      setState(() => _error = 'Isi kata sandi admin dulu.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final session = await widget.onLogin(_password.text);
      if (!mounted) {
        session.lock();
        return;
      }
      _password.clear();
      widget.onUnlocked(session);
      setState(() => _busy = false);
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = _friendlyError(error);
      });
    }
  }

  Future<void> _resetPassword() async {
    if (_busy) {
      return;
    }
    final recoveryMessage = _validateRecoveryKey(_recoveryKey.text);
    if (recoveryMessage != null) {
      setState(() => _error = recoveryMessage);
      return;
    }
    if (_newPassword.text.length < 8) {
      setState(() => _error = 'Kata sandi baru minimal 8 karakter.');
      return;
    }
    if (_newPassword.text != _confirmNewPassword.text) {
      setState(() => _error = 'Kata sandi baru dan ulangannya belum sama.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await widget.onResetPassword(
        normalizeRecoveryKey(_recoveryKey.text),
        _newPassword.text,
      );
      if (!mounted) {
        return;
      }
      _recoveryKey.clear();
      _newPassword.clear();
      _confirmNewPassword.clear();
      setState(() {
        _busy = false;
        _recoveryMode = false;
        _notice =
            'Kata sandi baru sudah tersimpan. Masuk dengan kata sandi baru.';
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = _friendlyError(error);
      });
    }
  }

  String? _validateRecoveryKey(String input) {
    try {
      final normalized = normalizeRecoveryKey(input);
      if (!isRecoveryKeyValid(normalized)) {
        return 'Kunci pemulihan tidak cocok. Periksa satu-satu hurufnya.';
      }
      return null;
    } on RecoveryKeyFormatException {
      return 'Kunci pemulihan harus 25 karakter, boleh dengan tanda hubung.';
    }
  }

  String _friendlyError(Object error) {
    if (error is BootstrapException) {
      return error.message;
    }
    return 'Ada masalah saat membuka data. Coba lagi tanpa menutup aplikasi.';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Masuk Toko')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: _recoveryMode
                  ? _buildRecovery(context)
                  : _buildLogin(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLogin(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(Icons.lock_outline, size: 48, color: theme.colorScheme.primary),
        const SizedBox(height: 12),
        Text(
          'Masukkan kata sandi admin',
          style: theme.textTheme.headlineSmall,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          'Data toko tersimpan terkunci di perangkat ini.',
          style: theme.textTheme.bodyMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _password,
          obscureText: true,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Kata sandi admin',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (_) => _login(),
        ),
        if (_notice != null) ...[
          const SizedBox(height: 12),
          Text(
            _notice!,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(
            _error!,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
        const SizedBox(height: 20),
        if (_busy) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Text(
            'Sedang memeriksa kata sandi... Di Windows bisa sekitar 7 detik. '
            'Jangan tutup aplikasi.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
        ],
        FilledButton(
          onPressed: _busy ? null : _login,
          child: const Text('Masuk'),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _busy
              ? null
              : () {
                  setState(() {
                    _recoveryMode = true;
                    _error = null;
                    _notice = null;
                  });
                },
          child: const Text('Lupa kata sandi?'),
        ),
      ],
    );
  }

  Widget _buildRecovery(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(Icons.vpn_key, size: 48, color: theme.colorScheme.primary),
        const SizedBox(height: 12),
        Text(
          'Buka dengan Kunci Pemulihan',
          style: theme.textTheme.headlineSmall,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          'Masukkan kunci pemulihan yang Anda catat saat pertama membuat toko, '
          'lalu tentukan kata sandi admin baru.',
          style: theme.textTheme.bodyMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _recoveryKey,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: 'Kunci pemulihan',
            hintText: 'Contoh: ABCDE-FGHJK-LMNPQ-RSTUV-WXYZ2',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _newPassword,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Kata sandi admin baru',
            helperText: 'Minimal 8 karakter.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _confirmNewPassword,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Ulangi kata sandi baru',
            border: OutlineInputBorder(),
          ),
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
        const SizedBox(height: 20),
        if (_busy) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Text(
            'Sedang membuka dan menyimpan kata sandi baru... Di Windows bisa '
            '15 detik. Jangan tutup aplikasi.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
        ],
        FilledButton(
          onPressed: _busy ? null : _resetPassword,
          child: const Text('Buka & Simpan Kata Sandi Baru'),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _busy
              ? null
              : () {
                  setState(() {
                    _recoveryMode = false;
                    _error = null;
                  });
                },
          child: const Text('Kembali ke masuk'),
        ),
      ],
    );
  }
}
