/// Entry point posarus (`kasir_app`).
///
/// Routing dasar:
/// * belum ada `auth_meta.json` -> layar setup,
/// * sudah ada -> layar masuk admin,
/// * sesi terbuka -> shell menu utama sementara.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'domain/services/app_bootstrap.dart';
import 'features/auth/auth_screen.dart';
import 'features/auth/home_shell.dart';
import 'features/setup/setup_screen.dart';

void main() {
  runApp(const PosarusApp());
}

/// Folder data bawaan: `<application support>/posarus`.
Future<AppDataPaths> loadDefaultAppDataPaths() async {
  final base = await getApplicationSupportDirectory();
  final directory = Directory('${base.path}${Platform.pathSeparator}posarus');
  return AppDataPaths(directory: directory);
}

/// Aplikasi posarus.
class PosarusApp extends StatelessWidget {
  const PosarusApp({
    super.key,
    this.pathsLoader,
    this.preparePaths,
    this.hasAuthMeta,
    this.bootstrap = const AppBootstrap(),
  });

  /// Injeksi lokasi data untuk tes; bawaan memakai `path_provider`.
  final Future<AppDataPaths> Function()? pathsLoader;

  /// Injeksi penyiapan folder; bawaan membuat folder bila belum ada.
  final Future<void> Function(AppDataPaths paths)? preparePaths;

  /// Injeksi pemeriksaan `auth_meta.json`; bawaan membaca berkas asli.
  final Future<bool> Function(AppDataPaths paths)? hasAuthMeta;

  /// Layanan bootstrap; tes boleh mengganti.
  final AppBootstrap bootstrap;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Posarus',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF00695C)),
        visualDensity: VisualDensity.adaptivePlatformDensity,
      ),
      home: AppGate(
        pathsLoader: pathsLoader ?? loadDefaultAppDataPaths,
        preparePaths: preparePaths,
        hasAuthMeta: hasAuthMeta,
        bootstrap: bootstrap,
      ),
    );
  }
}

enum _GateStage { loading, setup, auth, home, error }

/// Penentu layar awal berdasarkan keberadaan `auth_meta.json`.
class AppGate extends StatefulWidget {
  const AppGate({
    super.key,
    required this.pathsLoader,
    required this.bootstrap,
    this.preparePaths,
    this.hasAuthMeta,
  });

  final Future<AppDataPaths> Function() pathsLoader;
  final AppBootstrap bootstrap;
  final Future<void> Function(AppDataPaths paths)? preparePaths;
  final Future<bool> Function(AppDataPaths paths)? hasAuthMeta;

  @override
  State<AppGate> createState() => _AppGateState();
}

class _AppGateState extends State<AppGate> {
  _GateStage _stage = _GateStage.loading;
  AppDataPaths? _paths;
  AppSession? _session;
  String? _error;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _prepare() async {
    setState(() {
      _stage = _GateStage.loading;
      _error = null;
    });
    try {
      final paths = await widget.pathsLoader();
      final prepare = widget.preparePaths;
      if (prepare != null) {
        await prepare(paths);
      } else {
        await paths.ensureDirectory();
      }
      final check = widget.hasAuthMeta;
      final hasAuthMeta = check != null
          ? await check(paths)
          : await widget.bootstrap.hasAuthMeta(paths);
      if (!mounted) {
        return;
      }
      setState(() {
        _paths = paths;
        _stage = hasAuthMeta ? _GateStage.auth : _GateStage.setup;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _stage = _GateStage.error;
        _error = error is BootstrapException
            ? error.message
            : 'Data toko tidak dapat dibuka. Periksa ruang penyimpanan.';
      });
    }
  }

  Future<SetupResult> _createStore(SetupRequest request) {
    final paths = _paths;
    if (paths == null) {
      throw const BootstrapStateException('Folder data belum siap.');
    }
    return widget.bootstrap.createStore(paths: paths, request: request);
  }

  Future<AppSession> _login(String password) {
    final paths = _paths;
    if (paths == null) {
      throw const BootstrapStateException('Folder data belum siap.');
    }
    return widget.bootstrap.unlockWithPassword(
      paths: paths,
      password: password,
    );
  }

  Future<void> _resetPassword(String recoveryKey, String newPassword) {
    final paths = _paths;
    if (paths == null) {
      throw const BootstrapStateException('Folder data belum siap.');
    }
    return widget.bootstrap.resetAdminPasswordWithRecoveryKey(
      paths: paths,
      recoveryKey: recoveryKey,
      newPassword: newPassword,
    );
  }

  Future<void> _changePassword(String oldPassword, String newPassword) {
    final paths = _paths;
    if (paths == null) {
      throw const BootstrapStateException('Folder data belum siap.');
    }
    return widget.bootstrap.changeAdminPassword(
      paths: paths,
      oldPassword: oldPassword,
      newPassword: newPassword,
    );
  }

  void _onSetupDone(AppSession session) {
    setState(() {
      _session = session;
      _stage = _GateStage.home;
    });
  }

  void _onUnlocked(AppSession session) {
    setState(() {
      _session = session;
      _stage = _GateStage.home;
    });
  }

  void _lock() {
    _session?.lock();
    setState(() {
      _session = null;
      _stage = _GateStage.auth;
    });
  }

  /// Dipanggil setelah restore sukses: sesi lama sudah ditutup oleh layanan
  /// backup, jadi aplikasi kembali ke layar masuk dengan kunci dari cadangan.
  void _onRestoreComplete() {
    setState(() {
      _session = null;
      _stage = _GateStage.auth;
    });
  }

  @override
  Widget build(BuildContext context) {
    switch (_stage) {
      case _GateStage.loading:
        return const _LoadingScreen();
      case _GateStage.setup:
        return SetupScreen(onSetup: _createStore, onDone: _onSetupDone);
      case _GateStage.auth:
        return AuthScreen(
          onLogin: _login,
          onResetPassword: _resetPassword,
          onUnlocked: _onUnlocked,
        );
      case _GateStage.home:
        final session = _session;
        final paths = _paths;
        if (session == null || paths == null || !session.isOpen) {
          return AuthScreen(
            onLogin: _login,
            onResetPassword: _resetPassword,
            onUnlocked: _onUnlocked,
          );
        }
        return HomeShell(
          session: session,
          paths: paths,
          onLock: _lock,
          onChangePassword: _changePassword,
          onRestoreComplete: _onRestoreComplete,
        );
      case _GateStage.error:
        return _ErrorScreen(
          message: _error ?? 'Terjadi masalah.',
          onRetry: _prepare,
        );
    }
  }
}

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Menyiapkan toko...'),
          ],
        ),
      ),
    );
  }
}

class _ErrorScreen extends StatelessWidget {
  const _ErrorScreen({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 48,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(height: 12),
                Text(
                  'Toko belum bisa dibuka',
                  style: theme.textTheme.headlineSmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(message, textAlign: TextAlign.center),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: onRetry,
                  child: const Text('Coba Lagi'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
