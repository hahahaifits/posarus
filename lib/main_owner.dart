/// Entry point aplikasi `O&A` (Pemilik/Admin) Posarus (`kasir_app`).
///
/// Aplikasi ini membuka DB Utama (satu-satunya sumber kebenaran) dan menjadi
/// tempat Menu Audit, Tutup Buku, laporan, serta pemasangan perangkat `C&W`
/// (ADR `0006` §2). Entry point aplikasi Kasir/Gudang ada di `main_cw.dart`.
///
/// Routing dasar:
/// * belum ada `auth_meta.json` -> layar awal (buat toko atau pulihkan),
/// * sudah ada -> layar masuk admin (dengan tautan pulihkan cadangan),
/// * sesi terbuka -> shell menu utama sementara.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'domain/services/app_bootstrap.dart';
import 'domain/services/fast_unlock_offer_store.dart';
import 'domain/services/session_guard.dart';
import 'domain/services/staff_pin_service.dart';
import 'domain/services/staff_roles.dart';
import 'domain/services/store_settings_service.dart';
import 'features/auth/auth_screen.dart';
import 'features/auth/fast_unlock_offer_page.dart';
import 'features/auth/home_shell.dart';
import 'features/auth/operator_gate_screen.dart';
import 'features/backup/restore_from_backup_screen.dart';
import 'features/landing/landing_screen.dart';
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

/// Aplikasi Posarus.
class PosarusApp extends StatelessWidget {
  const PosarusApp({
    super.key,
    this.pathsLoader,
    this.preparePaths,
    this.hasAuthMeta,
    this.bootstrap = const AppBootstrap(),
    this.staffPinService = const StaffPinService(),
  });

  /// Injeksi lokasi data untuk tes; bawaan memakai `path_provider`.
  final Future<AppDataPaths> Function()? pathsLoader;

  /// Injeksi penyiapan folder; bawaan membuat folder bila belum ada.
  final Future<void> Function(AppDataPaths paths)? preparePaths;

  /// Injeksi pemeriksaan `auth_meta.json`; bawaan membaca berkas asli.
  final Future<bool> Function(AppDataPaths paths)? hasAuthMeta;

  /// Layanan bootstrap; tes boleh mengganti.
  final AppBootstrap bootstrap;

  /// Layanan PIN operator; tes boleh memakai varian cepat.
  final StaffPinService staffPinService;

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
        staffPinService: staffPinService,
      ),
    );
  }
}

enum _GateStage {
  loading,
  landing,
  setup,
  fastUnlockOffer,
  auth,
  operator,
  home,
  error,
}

/// Penentu layar awal berdasarkan keberadaan `auth_meta.json`.
class AppGate extends StatefulWidget {
  const AppGate({
    super.key,
    required this.pathsLoader,
    required this.bootstrap,
    this.preparePaths,
    this.hasAuthMeta,
    this.staffPinService = const StaffPinService(),
  });

  final Future<AppDataPaths> Function() pathsLoader;
  final AppBootstrap bootstrap;
  final Future<void> Function(AppDataPaths paths)? preparePaths;
  final Future<bool> Function(AppDataPaths paths)? hasAuthMeta;
  final StaffPinService staffPinService;

  @override
  State<AppGate> createState() => _AppGateState();
}

class _AppGateState extends State<AppGate> {
  _GateStage _stage = _GateStage.loading;
  AppDataPaths? _paths;
  AppSession? _session;
  FastUnlockOffer? _setupOffer;
  String? _error;
  bool _showReadyBanner = false;

  /// True setelah pengguna menekan "Kunci Toko" manual.
  ///
  /// `AuthScreen` memakai ini untuk mematikan prompt biometrik otomatis sekali,
  /// sehingga bug "Buka Cepat 1st-run/2nd-run" tidak lagi memaksa prompt tepat
  /// setelah kunci. Prompt otomatis hanya untuk start aplikasi sebenarnya.
  bool _manualLock = false;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _prepare() async {
    setState(() {
      _stage = _GateStage.loading;
      _error = null;
      _manualLock = false;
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
        _stage = hasAuthMeta ? _GateStage.auth : _GateStage.landing;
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
    final session = _session;
    if (paths == null || session == null) {
      throw const BootstrapStateException('Folder data belum siap.');
    }
    return StoreSettingsService().changeAdminPassword(
      session: session,
      paths: paths,
      schemaVersion: session.database.userVersion,
      oldPassword: oldPassword,
      newPassword: newPassword,
    );
  }

  Future<DeviceVaultStatus> _deviceVaultStatus() =>
      widget.bootstrap.deviceVaultStatus();

  /// Menyalakan/mematikan Buka Cepat dari Pengaturan.
  ///
  /// Kata sandi admin diverifikasi di domain dan DEK sesi (saat menyalakan)
  /// langsung disimpan ke vault dalam operasi yang sama; DEK tidak pernah
  /// melewati lapisan UI.
  Future<void> _setDeviceVaultEnabledWithPassword(
    bool enabled,
    String password,
  ) {
    final paths = _paths;
    final session = _session;
    if (paths == null || session == null) {
      throw const BootstrapStateException('Folder data belum siap.');
    }
    requireCapability(session, Capability.quickUnlock);
    return widget.bootstrap.setFastUnlockWithPassword(
      paths: paths,
      password: password,
      enabled: enabled,
    );
  }

  Future<FastUnlockOffer?> _takeSetupFastUnlockOffer() {
    final paths = _paths;
    if (paths == null) {
      return Future<FastUnlockOffer?>.value(null);
    }
    return widget.bootstrap.takeFastUnlockOffer(paths: paths, atSetup: true);
  }

  Future<FastUnlockOffer?> _takeLoginFastUnlockOffer() {
    final paths = _paths;
    if (paths == null) {
      return Future<FastUnlockOffer?>.value(null);
    }
    return widget.bootstrap.takeFastUnlockOffer(paths: paths, atSetup: false);
  }

  Future<void> _recordFastUnlockOfferChoice(
    FastUnlockOffer offer,
    bool enabled,
    AppSession session,
  ) {
    final paths = _paths;
    if (paths == null) {
      throw const BootstrapStateException('Folder data belum siap.');
    }
    return widget.bootstrap.recordFastUnlockOfferChoice(
      paths: paths,
      offer: offer,
      enabled: enabled,
      session: session,
    );
  }

  Future<FastUnlockOutcome> _fastUnlock() {
    final paths = _paths;
    if (paths == null) {
      throw const BootstrapStateException('Folder data belum siap.');
    }
    return widget.bootstrap.unlockWithDeviceVault(paths: paths);
  }

  /// Menyimpan PIN admin pertama kali setelah database terenkripsi.
  Future<void> _setAdminPin(AppSession session, String pin) {
    final paths = _paths;
    if (paths == null) {
      throw const BootstrapStateException('Folder data belum siap.');
    }
    return StoreSettingsService().setAdminPin(
      session: session,
      paths: paths,
      pin: pin,
    );
  }

  void _onSetupDone(AppSession session) {
    setState(() {
      _session = session;
      _stage = _stageForSession(session);
      _showReadyBanner = true;
    });
  }

  /// Menampilkan halaman penuh tawaran #1 (hanya alur toko baru).
  void _showSetupOffer(FastUnlockOffer offer, AppSession session) {
    setState(() {
      _session = session;
      _setupOffer = offer;
      _stage = _GateStage.fastUnlockOffer;
    });
  }

  Future<void> _enableSetupOffer() async {
    final paths = _paths;
    final session = _session;
    final offer = _setupOffer;
    if (paths == null || session == null || offer == null) {
      throw const BootstrapStateException('Data toko belum siap.');
    }
    // Prompt biometrik muncul sekali di sini; bila dibatalkan, halaman tetap
    // tampil dan pengguna dapat mencoba lagi atau memilih Lewati.
    await widget.bootstrap.recordFastUnlockOfferChoice(
      paths: paths,
      offer: offer,
      enabled: true,
      session: session,
    );
  }

  Future<void> _skipSetupOffer() async {
    final paths = _paths;
    final session = _session;
    final offer = _setupOffer;
    if (paths == null || session == null || offer == null) {
      return;
    }
    try {
      await widget.bootstrap.recordFastUnlockOfferChoice(
        paths: paths,
        offer: offer,
        enabled: false,
        session: session,
      );
    } on Object {
      // Gagal mencatat preferensi tidak boleh menahan masuk ke beranda.
    }
  }

  void _finishSetupOffer() {
    final session = _session;
    setState(() {
      _setupOffer = null;
      _stage = session == null ? _GateStage.home : _stageForSession(session);
      _showReadyBanner = true;
    });
  }

  void _onUnlocked(AppSession session) {
    setState(() {
      _session = session;
      _stage = _stageForSession(session);
      _showReadyBanner = false;
    });
  }

  /// Mengaktifkan operator bila belum ada operator terpilih.
  ///
  /// Aplikasi `O&A` hanya bisa dibuka dengan kata sandi admin/kunci pemulihan,
  /// jadi lapisan itu sudah menjadi pagar. Login mendarat di **beranda Admin**
  /// bila toko punya staf Admin aktif; tanpa staf Admin dipakai Pemilik. PIN
  /// staf tetap diminta saat berpindah peran lewat **Ganti Staf**.
  void _ensureAdminOperator(AppSession session) {
    if (session.activeStaffRole != null) {
      return;
    }
    final landingStaffId = session.landingStaffId ?? session.adminStaffId;
    if (landingStaffId == null) {
      return;
    }
    try {
      session.activateStaff(staffId: landingStaffId);
    } on Object {
      // Staf admin tidak terbaca: jatuh ke pemilih operator.
    }
  }

  /// Menentukan layar setelah sesi siap; beranda O&A langsung milik admin.
  _GateStage _stageForSession(AppSession session) {
    _ensureAdminOperator(session);
    return session.activeStaffRole == null
        ? _GateStage.operator
        : _GateStage.home;
  }

  /// Membangun `RoleHomeShell` sebagai halaman rute saat login sukses.
  ///
  /// `AuthScreen` mendorong rute ini lewat `PageRouteBuilder` + `FadeTransition`
  /// setelah animasi gembok selesai. Kunci/keluar menutup sesi lalu menutup rute
  /// sehingga layar masuk tampil lagi tanpa membuka ulang aplikasi.
  Widget _buildHome(BuildContext context, AppSession session) {
    // `AuthScreen` mendorong rute ini tanpa lewat `_stageForSession`, jadi
    // operator admin dipastikan aktif juga di sini.
    _ensureAdminOperator(session);
    final paths = _paths;
    if (paths == null) {
      return const _LoadingScreen();
    }
    return _SessionHome(
      session: session,
      paths: paths,
      staffPinService: widget.staffPinService,
      onLock: () {
        session.lock();
        if (mounted) {
          setState(() {
            _session = null;
            _showReadyBanner = false;
            _manualLock = true;
            _stage = _GateStage.auth;
          });
        }
        // Hasil `true` memberi tahu AuthScreen bahwa kunci ini manual.
        Navigator.of(context).maybePop(true);
      },
      onChangePassword: _changePassword,
      onRestoreComplete: () {
        if (mounted) {
          setState(() {
            _session = null;
            _showReadyBanner = false;
          });
        }
      },
      loadDeviceVaultStatus: _deviceVaultStatus,
      onSetDeviceVaultEnabled: _setDeviceVaultEnabledWithPassword,
      onTakeFastUnlockOffer: _takeLoginFastUnlockOffer,
      onRecordFastUnlockOfferChoice: (offer, enabled) =>
          _recordFastUnlockOfferChoice(offer, enabled, session),
    );
  }

  void _lock() {
    _session?.lock();
    setState(() {
      _session = null;
      _showReadyBanner = false;
      _manualLock = true;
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

  /// Membuka layar pulihkan `.enc`; setelah sukses gate membaca ulang data.
  Future<void> _openRestore() async {
    final paths = _paths;
    if (paths == null) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RestoreFromBackupScreen(
          paths: paths,
          onRestored: () {
            if (mounted) {
              _prepare();
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    switch (_stage) {
      case _GateStage.loading:
        return const _LoadingScreen();
      case _GateStage.landing:
        return LandingScreen(
          onCreateStore: () => setState(() => _stage = _GateStage.setup),
          onRestore: _openRestore,
        );
      case _GateStage.setup:
        return SetupScreen(
          onSetup: _createStore,
          onDone: _onSetupDone,
          onSetPin: _setAdminPin,
          paths: _paths,
          onBack: () => setState(() => _stage = _GateStage.landing),
          onTakeFastUnlockOffer: _takeSetupFastUnlockOffer,
          onOfferFastUnlock: _showSetupOffer,
        );
      case _GateStage.fastUnlockOffer:
        final session = _session;
        if (session == null || !session.isOpen) {
          return _authScreen();
        }
        return FastUnlockOfferPage(
          onEnable: _enableSetupOffer,
          onSkip: _skipSetupOffer,
          onDone: _finishSetupOffer,
        );
      case _GateStage.auth:
        return _authScreen(homeBuilder: _buildHome);
      case _GateStage.operator:
      case _GateStage.home:
        final session = _session;
        final paths = _paths;
        if (session == null || paths == null || !session.isOpen) {
          return _authScreen();
        }
        return _SessionHome(
          session: session,
          paths: paths,
          staffPinService: widget.staffPinService,
          onLock: _lock,
          onChangePassword: _changePassword,
          onRestoreComplete: _onRestoreComplete,
          showReadyBanner: _showReadyBanner,
          loadDeviceVaultStatus: _deviceVaultStatus,
          onSetDeviceVaultEnabled: _setDeviceVaultEnabledWithPassword,
          onTakeFastUnlockOffer: _takeLoginFastUnlockOffer,
          onRecordFastUnlockOfferChoice: (offer, enabled) =>
              _recordFastUnlockOfferChoice(offer, enabled, session),
        );
      case _GateStage.error:
        return _ErrorScreen(
          message: _error ?? 'Terjadi masalah.',
          onRetry: _prepare,
        );
    }
  }

  /// Layar masuk dengan status auto-prompt sesuai asal kunci sesi.
  Widget _authScreen({
    Widget Function(BuildContext context, AppSession session)? homeBuilder,
  }) {
    return AuthScreen(
      onLogin: _login,
      onResetPassword: _resetPassword,
      onUnlocked: _onUnlocked,
      onRestore: _openRestore,
      homeBuilder: homeBuilder,
      loadDeviceVaultStatus: _deviceVaultStatus,
      onFastUnlock: _fastUnlock,
      autoPrompt: !_manualLock,
    );
  }
}

/// Beranda sesi: pemilih operator bila identitas belum dipilih, lalu
/// [RoleHomeShell].
///
/// "Ganti Staf" hanya mengosongkan operator (DB tetap terbuka, DEK tidak
/// dinolkan) dan kembali ke pemilih; "Kunci Toko" menutup sesi lewat
/// [onLock].
class _SessionHome extends StatefulWidget {
  const _SessionHome({
    required this.session,
    required this.paths,
    required this.staffPinService,
    required this.onLock,
    required this.onChangePassword,
    required this.onRestoreComplete,
    this.showReadyBanner = false,
    this.loadDeviceVaultStatus,
    this.onSetDeviceVaultEnabled,
    this.onTakeFastUnlockOffer,
    this.onRecordFastUnlockOfferChoice,
  });

  final AppSession session;
  final AppDataPaths paths;
  final StaffPinService staffPinService;
  final VoidCallback onLock;
  final Future<void> Function(String oldPassword, String newPassword)
  onChangePassword;
  final VoidCallback onRestoreComplete;
  final bool showReadyBanner;
  final Future<DeviceVaultStatus> Function()? loadDeviceVaultStatus;
  final Future<void> Function(bool enabled, String password)?
  onSetDeviceVaultEnabled;
  final Future<FastUnlockOffer?> Function()? onTakeFastUnlockOffer;
  final Future<void> Function(FastUnlockOffer offer, bool enabled)?
  onRecordFastUnlockOfferChoice;

  @override
  State<_SessionHome> createState() => _SessionHomeState();
}

class _SessionHomeState extends State<_SessionHome> {
  void _changeStaff() {
    widget.session.clearActiveStaff();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    if (session.activeStaffRole == null) {
      return OperatorGateScreen(
        session: session,
        staffPinService: widget.staffPinService,
        onActivated: () => setState(() {}),
        onLock: widget.onLock,
      );
    }
    return RoleHomeShell(
      session: session,
      paths: widget.paths,
      onLock: widget.onLock,
      onChangeStaff: _changeStaff,
      onChangePassword: widget.onChangePassword,
      onRestoreComplete: widget.onRestoreComplete,
      showReadyBanner: widget.showReadyBanner,
      loadDeviceVaultStatus: widget.loadDeviceVaultStatus,
      onSetDeviceVaultEnabled: widget.onSetDeviceVaultEnabled,
      onTakeFastUnlockOffer: widget.onTakeFastUnlockOffer,
      onRecordFastUnlockOfferChoice: widget.onRecordFastUnlockOfferChoice,
    );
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
