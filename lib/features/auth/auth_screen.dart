/// Layar masuk admin: kata sandi, lupa kata sandi (recovery key), dan ganti
/// kata sandi tanpa enkripsi ulang database.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/crypto/recovery_key.dart';
import '../../domain/services/app_bootstrap.dart';
import '../common/keyboard_dismiss.dart';
import '../common/loading_texts.dart';
import '../common/password_field.dart';
import 'animated_lock_login_transition.dart';

/// Layar autentikasi admin.
class AuthScreen extends StatefulWidget {
  const AuthScreen({
    super.key,
    required this.onLogin,
    required this.onResetPassword,
    required this.onUnlocked,
    this.onRestore,
    this.homeBuilder,
    this.loadDeviceVaultStatus,
    this.onFastUnlock,
    this.autoPrompt = true,
  });

  /// Membuka sesi dengan kata sandi admin.
  final Future<AppSession> Function(String password) onLogin;

  /// Mengatur ulang kata sandi admin dengan recovery key.
  final Future<void> Function(String recoveryKey, String newPassword)
  onResetPassword;

  /// Dipanggil setelah sesi terbuka.
  final void Function(AppSession session) onUnlocked;

  /// Membuka layar pulihkan dari cadangan `.enc`; null untuk menyembunyikan.
  final VoidCallback? onRestore;

  /// Bila diisi, login sukses membuka layar utama lewat rute fade sendiri.
  final Widget Function(BuildContext context, AppSession session)? homeBuilder;

  /// Membaca status Buka Cepat; null menyembunyikan tombol biometrik.
  final Future<DeviceVaultStatus> Function()? loadDeviceVaultStatus;

  /// Membuka sesi harian lewat vault perangkat tanpa PBKDF2.
  final Future<FastUnlockOutcome> Function()? onFastUnlock;

  /// Tampilkan prompt biometrik otomatis sekali saat layar ini tampil.
  ///
  /// Gerbang mengirim `false` setelah "Kunci Toko" manual (termasuk dari
  /// penawaran Buka Cepat #1/#2) supaya prompt tidak muncul berulang; tombol
  /// sidik jari tetap bisa ditekan sendiri. Prompt otomatis hanya untuk start
  /// aplikasi yang sebenarnya.
  final bool autoPrompt;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> with WidgetsBindingObserver {
  final _password = TextEditingController();
  final _recoveryKey = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirmNewPassword = TextEditingController();
  bool _recoveryMode = false;
  bool _busy = false;
  bool _navigating = false;
  LockLoginState _lockState = LockLoginState.idle;
  AppSession? _pendingSession;
  String? _error;
  String? _notice;
  DeviceVaultStatus? _vaultStatus;
  bool _autoPromptAttempted = false;
  bool _autoPromptScheduled = false;
  bool _wentToBackground = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _autoPromptAttempted = !widget.autoPrompt;
    _refreshVaultStatus();
  }

  @override
  void didUpdateWidget(covariant AuthScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.autoPrompt != widget.autoPrompt && !widget.autoPrompt) {
      // Gerbang menutup sesi manual: batalkan auto-prompt yang tertunda.
      _autoPromptAttempted = true;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _wentToBackground = true;
      return;
    }
    if (state == AppLifecycleState.resumed && _wentToBackground) {
      _wentToBackground = false;
      if (!widget.autoPrompt) {
        return;
      }
      // Kembali dari latar belakang: izinkan satu kali prompt otomatis lagi.
      // `inactive -> resumed` (mis. dialog sistem/notifikasi) tidak mereset.
      _autoPromptAttempted = false;
      _scheduleAutoPromptIfEligible();
    }
  }

  /// Membaca status Buka Cepat tanpa pernah menyentuh DEK.
  Future<void> _refreshVaultStatus() async {
    final load = widget.loadDeviceVaultStatus;
    if (load == null) {
      return;
    }
    try {
      final status = await load();
      if (mounted) {
        setState(() => _vaultStatus = status);
        _scheduleAutoPromptIfEligible();
      }
    } on Object {
      if (mounted) {
        setState(() {
          _vaultStatus = const DeviceVaultStatus.unavailable();
        });
      }
    }
  }

  bool _canShowFastUnlock() {
    final status = _vaultStatus;
    return status != null &&
        status.canFastUnlock &&
        widget.onFastUnlock != null;
  }

  /// Menjadwalkan prompt biometrik otomatis satu kali setelah frame pertama.
  void _scheduleAutoPromptIfEligible() {
    if (!mounted ||
        _autoPromptAttempted ||
        _autoPromptScheduled ||
        !_canShowFastUnlock()) {
      return;
    }
    if (_busy || _navigating || _lockState == LockLoginState.success) {
      return;
    }
    _autoPromptScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _autoPromptScheduled = false;
      if (!mounted ||
          _autoPromptAttempted ||
          !_canShowFastUnlock() ||
          _busy ||
          _navigating ||
          _lockState == LockLoginState.success) {
        return;
      }
      _autoPromptAttempted = true;
      _fastUnlock();
    });
    // Pastikan callback pasca-frame berjalan walau tidak ada setState lain
    // (mis. tepat setelah kembali dari latar belakang).
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final pending = _pendingSession;
    _pendingSession = null;
    if (pending != null && pending.isOpen) {
      pending.lock();
    }
    _password.dispose();
    _recoveryKey.dispose();
    _newPassword.dispose();
    _confirmNewPassword.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    FocusScope.of(context).unfocus();
    if (_busy || _navigating || _lockState == LockLoginState.success) {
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
      _lockState = LockLoginState.loading;
    });
    try {
      final session = await widget.onLogin(_password.text);
      if (!mounted) {
        session.lock();
        return;
      }
      _password.clear();
      setState(() {
        _busy = false;
        _pendingSession = session;
        _lockState = LockLoginState.success;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _lockState = LockLoginState.failure;
        _error = _friendlyError(error);
      });
    }
  }

  /// Membuka sesi lewat vault perangkat setelah opt-in eksplisit.
  Future<void> _fastUnlock() async {
    FocusScope.of(context).unfocus();
    if (_busy || _navigating || _lockState == LockLoginState.success) {
      return;
    }
    final open = widget.onFastUnlock;
    if (open == null) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
      _lockState = LockLoginState.loading;
    });
    try {
      final outcome = await open();
      if (!mounted) {
        outcome.session.lock();
        return;
      }
      _password.clear();
      setState(() {
        _busy = false;
        _pendingSession = outcome.session;
        _lockState = LockLoginState.success;
      });
    } on FastUnlockCancelledException {
      if (!mounted) {
        return;
      }
      // Pengguna menutup prompt: diam saja, tanpa galat merah.
      setState(() {
        _busy = false;
        _lockState = LockLoginState.idle;
        _error = null;
      });
    } on FastUnlockUnavailableException catch (error) {
      if (!mounted) {
        return;
      }
      // Alasan sebenarnya (kunci layar belum dipasang, biometrik belum
      // terdaftar, Keystore tidak berlaku, dsb.), bukan teks khusus platform.
      final code = error.unavailableCode;
      setState(() {
        _busy = false;
        _lockState = LockLoginState.failure;
        _error = code == null ? error.message : '${error.message} Kode: $code';
        // Entri lama sudah dihapus bootstrap; sembunyikan ikon sidik jari dan
        // kembalikan tombol Masuk selebar penuh.
        _vaultStatus = DeviceVaultStatus.unavailable(unavailableCode: code);
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      final current = _vaultStatus;
      setState(() {
        _busy = false;
        _lockState = LockLoginState.failure;
        _error = error is BootstrapException
            ? error.message
            : 'Buka Cepat gagal dipakai. Masuk dengan kata sandi admin untuk '
                  'membuka data.';
        if (current != null) {
          // Entri sudah dihapus bootstrap; sembunyikan tombol biometrik.
          _vaultStatus = DeviceVaultStatus(
            supported: current.supported,
            optedIn: current.optedIn,
            hasEntry: false,
            entryInvalid: true,
          );
        }
      });
    }
  }

  /// Dipanggil setelah gembok sukses selesai memudar.
  Future<void> _onSuccessAnimationComplete() async {
    final session = _pendingSession;
    if (session == null || _navigating) {
      return;
    }
    final homeBuilder = widget.homeBuilder;
    if (homeBuilder == null) {
      _pendingSession = null;
      widget.onUnlocked(session);
      _autoPromptAttempted = !widget.autoPrompt;
      await _refreshVaultStatus();
      if (mounted) {
        setState(() => _lockState = LockLoginState.idle);
      }
      return;
    }
    _navigating = true;
    final manualLock =
        await Navigator.of(context).push<bool>(
          PageRouteBuilder<bool>(
            transitionDuration: const Duration(milliseconds: 300),
            reverseTransitionDuration: const Duration(milliseconds: 250),
            pageBuilder: (context, animation, secondaryAnimation) =>
                homeBuilder(context, session),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  return FadeTransition(
                    opacity: CurvedAnimation(
                      parent: animation,
                      curve: Curves.easeInOut,
                    ),
                    child: child,
                  );
                },
          ),
        ) ??
        false;
    // Rute ditutup lewat kunci, tombol kembali, atau restore.
    if (session.isOpen) {
      session.lock();
    }
    _pendingSession = null;
    _navigating = false;
    if (!mounted) {
      return;
    }
    _autoPromptAttempted = manualLock || !widget.autoPrompt;
    await _refreshVaultStatus();
    if (!mounted) {
      return;
    }
    setState(() {
      _lockState = LockLoginState.idle;
      _error = null;
    });
  }

  Future<void> _resetPassword() async {
    FocusScope.of(context).unfocus();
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
    return DismissKeyboard(
      child: Scaffold(
        appBar: AppBar(title: const Text('Masuk / Buka Kunci')),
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
      ),
    );
  }

  Widget _buildLogin(BuildContext context) {
    final theme = Theme.of(context);
    final canFastUnlock = _canShowFastUnlock();
    return AnimatedLockLoginTransition(
      state: _lockState,
      onSuccessAnimationComplete: _onSuccessAnimationComplete,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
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
          PasswordField(
            controller: _password,
            autofocus: true,
            labelText: 'Kata sandi admin',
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
              kVerifyPasswordText,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
          ],
          if (canFastUnlock)
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    key: const Key('auth-login-button'),
                    onPressed: _busy ? null : _login,
                    child: const Text('Masuk'),
                  ),
                ),
                const SizedBox(width: 12),
                Semantics(
                  button: true,
                  label: 'Masuk dengan biometrik',
                  excludeSemantics: true,
                  child: SizedBox(
                    width: 52,
                    height: 52,
                    child: IconButton.filledTonal(
                      key: const Key('auth-fast-unlock-button'),
                      tooltip: 'Masuk dengan biometrik',
                      padding: EdgeInsets.zero,
                      iconSize: 26,
                      onPressed: _busy ? null : _fastUnlock,
                      icon: const Icon(Icons.fingerprint),
                    ),
                  ),
                ),
              ],
            )
          else
            FilledButton(
              key: const Key('auth-login-button'),
              onPressed: _busy ? null : _login,
              child: const Text('Masuk'),
            ),
          const SizedBox(height: 12),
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
          if (widget.onRestore != null)
            TextButton(
              key: const Key('auth-restore-link'),
              onPressed: _busy ? null : widget.onRestore,
              child: const Text('Pulihkan dari cadangan'),
            ),
        ],
      ),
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
        PasswordField(
          controller: _newPassword,
          labelText: 'Kata sandi admin baru',
          helperText: 'Minimal 8 karakter.',
        ),
        const SizedBox(height: 16),
        PasswordField(
          controller: _confirmNewPassword,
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
        const SizedBox(height: 20),
        if (_busy) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Text(
            kChangePasswordText,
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
