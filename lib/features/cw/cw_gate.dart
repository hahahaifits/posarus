/// Layar aplikasi `C&W` (Kasir/Gudang): pilih peran, buka berkas temp,
/// pasangkan perangkat, lalu masuk dengan PIN staf lokal (ADR `0006` §2/§10).
///
/// Layar ini hanya memakai `lib/domain/services/`; berkas temp dan kunci
/// perangkat tidak pernah dibuka langsung dari `lib/core/db/`.
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../domain/services/cw_device_service.dart';
import '../../domain/services/cw_environment.dart';
import '../../domain/services/cw_local_staff_service.dart';
import '../../domain/services/cw_pos_facade.dart';
import '../../domain/services/cw_temp_db_service.dart';
import '../../domain/services/device_credential_guard.dart';
import '../pairing/pairing_file_io.dart';
import 'cw_pos_screen.dart';
import 'cw_sensitive_dialogs.dart';
import 'cw_warehouse_screen.dart';

/// Aplikasi `C&W`.
class CwApp extends StatelessWidget {
  const CwApp({
    super.key,
    this.environmentLoader,
    this.opener,
    this.pairingIo,
    this.deviceServiceFactory,
    this.tempExists,
    this.credentialGuard,
  });

  final Future<CwEnvironment> Function()? environmentLoader;
  final CwTempOpener? opener;
  final PairingFileIo? pairingIo;
  final CwDeviceService Function(CwEnvironment environment, CwTempDb temp)?
  deviceServiceFactory;

  /// Pemeriksa berkas temp untuk membedakan buka vs buat kata sandi baru.
  final bool Function(CwEnvironment environment, String role)? tempExists;

  /// Konfirmasi kunci layar/biometrik Android; tes boleh memakai tiruan.
  final DeviceCredentialGuard? credentialGuard;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Posarus Kasir & Gudang',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF00695C)),
        visualDensity: VisualDensity.adaptivePlatformDensity,
      ),
      home: CwGate(
        environmentLoader: environmentLoader ?? loadDefaultCwEnvironment,
        opener: opener ?? openCwTemp,
        pairingIo: pairingIo,
        deviceServiceFactory: deviceServiceFactory,
        tempExists: tempExists,
        credentialGuard: credentialGuard,
      ),
    );
  }
}

enum _CwStage { loading, role, unlock, pairing, login, home, error }

/// Penentu layar `C&W`: peran -> berkas temp -> pairing -> PIN staf lokal.
class CwGate extends StatefulWidget {
  const CwGate({
    super.key,
    required this.environmentLoader,
    required this.opener,
    this.pairingIo,
    this.deviceServiceFactory,
    this.tempExists,
    this.credentialGuard,
  });

  final Future<CwEnvironment> Function() environmentLoader;
  final CwTempOpener opener;
  final PairingFileIo? pairingIo;
  final CwDeviceService Function(CwEnvironment environment, CwTempDb temp)?
  deviceServiceFactory;

  /// Pemeriksa berkas temp; baku membaca berkas di folder data.
  final bool Function(CwEnvironment environment, String role)? tempExists;

  /// Konfirmasi kunci layar/biometrik Android; tes boleh memakai tiruan.
  final DeviceCredentialGuard? credentialGuard;

  @override
  State<CwGate> createState() => _CwGateState();
}

class _CwGateState extends State<CwGate> {
  _CwStage _stage = _CwStage.loading;
  CwEnvironment? _environment;
  CwTempDb? _temp;
  CwDeviceService? _service;
  late final DeviceCredentialGuard _guard;
  String? _role;
  String? _error;
  String? _notice;
  bool _needsPassword = false;
  bool _isNewFile = false;
  bool _busy = false;
  CwLocalStaff? _staff;
  CwPairingSummary? _paired;
  _CwStage? _pairingReturnStage;

  @override
  void initState() {
    super.initState();
    _guard = widget.credentialGuard ?? SecureStorageDeviceCredentialGuard();
    _loadEnvironment();
  }

  Future<void> _loadEnvironment() async {
    setState(() {
      _stage = _CwStage.loading;
      _error = null;
    });
    try {
      final environment = await widget.environmentLoader();
      final supported = await environment.keyStore.isSupported();
      if (!mounted) {
        return;
      }
      setState(() {
        _environment = environment;
        _needsPassword = !supported;
        _stage = _CwStage.role;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _stage = _CwStage.error;
        _error = error is CwTempDbException
            ? error.message
            : 'Data perangkat tidak dapat dibuka. Periksa penyimpanan.';
      });
    }
  }

  /// Memilih peran lalu memeriksa apakah berkas peran itu sudah ada.
  ///
  /// Berkas baru meminta "buat kata sandi perangkat" (dua isian) agar kata
  /// sandi perangkat `C&W` tidak tertukar dengan kata sandi database `O&A`.
  void _chooseRole(String role) {
    final environment = _environment;
    var exists = true;
    if (environment != null) {
      try {
        exists = (widget.tempExists ?? cwTempExists)(environment, role);
      } on Object {
        // Gagal memeriksa berkas: tampilkan jalur buka biasa; galat sebenarnya
        // tetap muncul saat berkas dibuka.
        exists = true;
      }
    }
    setState(() {
      _role = role;
      _error = null;
      _busy = false;
      _isNewFile = !exists;
      _stage = _CwStage.unlock;
    });
  }

  Future<void> _openTemp({String? password}) async {
    final environment = _environment;
    final role = _role;
    if (environment == null || role == null || _busy) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final temp = await widget.opener(environment, role, password: password);
      if (!mounted) {
        temp.close();
        return;
      }
      final service = widget.deviceServiceFactory?.call(environment, temp) ??
          CwDeviceService(
            temp: temp,
            signingStore: environment.signingStore,
            appVersion: environment.appVersion,
          );
      final pairingLost = await service.dropStalePairing();
      final device = service.device();
      setState(() {
        _temp = temp;
        _service = service;
        _staff = null;
        _paired = null;
        _busy = false;
        _stage = device == null ? _CwStage.pairing : _CwStage.login;
        if (pairingLost) {
          _error =
              'Kunci tanda tangan perangkat tidak ditemukan. Impor undangan '
              'baru dari O&A untuk memasangkan ulang; staf dan data lokal '
              'tidak dihapus.';
        }
      });
    } on CwTempDbException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _needsPassword = true;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _needsPassword = true;
        _error = 'Kata sandi perangkat salah atau berkas rusak.';
      });
    }
  }

  PairingFileIo get _pairingIo => widget.pairingIo ?? PlatformPairingFileIo();

  Future<void> _pairDevice(String pairingPin) async {
    final service = _service;
    if (service == null || _busy) {
      return;
    }
    if (pairingPin.trim().length < 4) {
      setState(() => _error = 'Isi PIN pairing dari Admin (4-6 angka).');
      return;
    }
    PickedPairingFile? picked;
    try {
      picked = await _pairingIo.pickPairingFile();
    } on PairingFileIoException catch (error) {
      setState(() => _error = error.message);
      return;
    }
    if (picked == null) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final wasPaired = service.device() != null;
    try {
      final paired = await service.pair(
        picked.bytes,
        pairingPin: pairingPin.trim(),
      );
      if (!mounted) {
        return;
      }
      if (wasPaired) {
        // Undangan ulang tidak mengubah kunci perangkat; cukup segarkan
        // roster/batas sesi lalu kembali ke layar asal.
        setState(() {
          _busy = false;
          _error = null;
          _notice =
              'Undangan diimpor. Roster staf dan batas sesi perangkat '
              'diperbarui.';
          _paired = null;
          _pairingReturnStage = null;
          _stage = _CwStage.login;
        });
        return;
      }
      setState(() {
        _paired = paired;
        _busy = false;
        _error = null;
      });
    } on CwDeviceServiceException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = error.message;
      });
    }
  }

  /// Membuka layar undangan dari login/beranda tanpa menutup berkas temp.
  ///
  /// Dipakai juga saat perangkat sudah dipasangkan untuk menerima undangan
  /// baru (roster staf/batas sesi) pada identitas perangkat yang sama.
  void _openPairing({required _CwStage returnStage}) {
    setState(() {
      _pairingReturnStage = returnStage;
      _stage = _CwStage.pairing;
      _paired = null;
      _error = null;
      _notice = null;
    });
  }

  /// Kembali dari layar undangan ke layar asal; berkas temp tetap terbuka.
  void _closePairing() {
    final target =
        _pairingReturnStage ??
        (_service?.device() == null ? _CwStage.role : _CwStage.login);
    setState(() {
      _pairingReturnStage = null;
      _paired = null;
      _error = null;
      _notice = null;
      _stage = target;
    });
  }

  /// Menyimpan ulang berkas balasan pairing dari identitas tersimpan.
  Future<void> _exportExistingResponse(String pairingPin) async {
    final service = _service;
    if (service == null || _busy) {
      return;
    }
    if (pairingPin.trim().length < 4) {
      setState(() => _error = 'Isi PIN pairing dari Admin (4-6 angka).');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final bytes = await service.exportResponse(
        pairingPin: pairingPin.trim(),
      );
      final device = service.device();
      if (!mounted || device == null) {
        return;
      }
      final path = await _pairingIo.savePairingFile(
        suggestedName: CwDeviceService.responseFileName(device.deviceCode),
        bytes: Uint8List.fromList(bytes),
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _notice = path == null
            ? null
            : 'Berkas balasan ${device.deviceCode} tersimpan: $path';
      });
    } on CwDeviceServiceException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } on PairingFileIoException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = error.message;
      });
    }
  }

  Future<void> _savePairingResponse() async {
    final paired = _paired;
    if (paired == null) {
      return;
    }
    String? path;
    try {
      path = await _pairingIo.savePairingFile(
        suggestedName: CwDeviceService.responseFileName(
          paired.device.deviceCode,
        ),
        bytes: Uint8List.fromList(paired.responseBytes),
      );
    } on PairingFileIoException catch (error) {
      setState(() => _error = error.message);
      return;
    }
    if (path == null || !mounted) {
      return;
    }
    setState(() {
      _error = null;
      _notice = 'Berkas balasan ${paired.device.deviceCode} tersimpan: $path';
      _paired = null;
      _pairingReturnStage = null;
      _stage = _CwStage.login;
    });
  }

  Future<void> _login(String staffId, String pin) async {
    final service = _service;
    if (service == null || _busy) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final check = await service.verifyPin(staffId: staffId, pin: pin);
      final staff = service.staff().where((row) => row.id == staffId).firstOrNull;
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        switch (check.outcome) {
          case CwPinOutcome.verified:
            _staff = staff;
            _stage = _CwStage.home;
            _error = null;
          case CwPinOutcome.locked:
            _error = 'PIN terkunci. Coba lagi setelah '
                '${check.lockedUntil ?? 'beberapa menit'}.';
          case CwPinOutcome.roleViolation:
            _error = 'Petugas ini bukan untuk peran berkas aktif.';
          case CwPinOutcome.notConfigured:
            _error = 'PIN petugas belum diatur di perangkat ini.';
          case CwPinOutcome.rejected:
            _error = 'PIN salah. Percobaan ke-${check.failedAttempts}.';
        }
      });
    } on CwDeviceServiceException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = error.message;
      });
    }
  }

  Future<void> _createPersonalPin({
    required String staffId,
    required String pin,
  }) async {
    final service = _service;
    if (service == null || _busy) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await service.setPersonalPin(staffId: staffId, pin: pin);
      if (!mounted) {
        return;
      }
      final name =
          service.staff().where((row) => row.id == staffId).firstOrNull?.name ??
          'Petugas';
      setState(() {
        _busy = false;
        _error = null;
        _notice = 'PIN pribadi $name dibuat. Masuk dengan PIN itu.';
      });
    } on CwDeviceServiceException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = error.message;
      });
    }
  }

  /// Menghapus satu petugas lokal setelah konfirmasi kredensial perangkat.
  ///
  /// Kelola Staf `O&A` tidak berubah; undangan berikutnya bisa membawa petugas
  /// itu kembali dengan PIN baru.
  Future<void> _deleteLocalStaff(CwLocalStaff staff) async {
    final service = _service;
    final environment = _environment;
    final role = _role;
    if (service == null || environment == null || role == null || _busy) {
      return;
    }
    if (_staff?.id == staff.id) {
      setState(
        () => _error = 'Keluar dari sesi ${staff.name} dulu sebelum dihapus.',
      );
      return;
    }
    final useCredential = await _guard.isSupported();
    if (!mounted) {
      return;
    }
    final confirmed = await showCwDeleteStaffDialog(
      context,
      staffName: staff.name,
      useDeviceCredential: useCredential,
      guard: _guard,
      verifyPassword: (password) => verifyCwDevicePassword(
        dataDirectory: environment.dataDirectory,
        role: role,
        password: password,
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final name = await service.deleteStaff(staffId: staff.id);
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _notice = 'Petugas $name dihapus dari perangkat ini.';
      });
    } on CwDeviceServiceException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = error.message;
      });
    }
  }

  /// Memutuskan pairing: hapus identitas perangkat + berkas temp `C&W`.
  ///
  /// Wajib konfirmasi kredensial perangkat; transaksi yang belum dikirim ikut
  /// hilang (sesuai peringatan di dialog).
  Future<void> _forgetPairing() async {
    final service = _service;
    final environment = _environment;
    final role = _role;
    if (service == null || environment == null || role == null || _busy) {
      return;
    }
    final device = service.device();
    final useCredential = await _guard.isSupported();
    if (!mounted) {
      return;
    }
    final confirmed = await showCwForgetPairingDialog(
      context,
      deviceCode: device?.deviceCode ?? '-',
      roleLabel: _roleLabel(role),
      remainingRoleLabels: _otherPairedRoleLabels(environment, role),
      useDeviceCredential: useCredential,
      guard: _guard,
      verifyPassword: (password) => verifyCwDevicePassword(
        dataDirectory: environment.dataDirectory,
        role: role,
        password: password,
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      service.temp.close();
      _temp = null;
      _service = null;
      final summary = await forgetCwPairing(environment, role: role);
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _staff = null;
        _paired = null;
        _pairingReturnStage = null;
        _isNewFile = false;
        _stage = _CwStage.pairing;
        _notice = summary.seedCleared
            ? 'Perangkat diputuskan. Berkas data C&W di perangkat ini dihapus; '
                  'impor undangan baru dari O&A untuk memasangkan lagi.'
            : 'Peran ${_roleLabel(summary.role)} diputuskan dan berkasnya '
                  'dihapus. Kunci perangkat tetap disimpan karena peran '
                  '${summary.remainingRoles.map(_roleLabel).join(' dan ')} '
                  'masih terpasang di sini.';
      });
    } on CwTempDbException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = 'Perangkat tidak dapat diputuskan. Coba lagi.';
      });
    }
  }

  void _switchStaff() {
    setState(() {
      _staff = null;
      _error = null;
      _notice = null;
      _stage = _CwStage.login;
    });
  }

  /// Membuka layar POS Kasir atau Gudang di atas beranda.
  Future<void> _openPos() async {
    final temp = _temp;
    final staff = _staff;
    if (temp == null || staff == null || _busy) {
      return;
    }
    final role = _role ?? 'cashier';
    final facade = CwPosFacade(temp: temp);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => role == 'warehouse'
            ? CwWarehouseScreen(
                facade: facade,
                staffId: staff.id,
                staffName: staff.name,
              )
            : CwPosScreen(
                facade: facade,
                staffId: staff.id,
                staffName: staff.name,
              ),
      ),
    );
    if (!mounted) {
      return;
    }
    setState(() {});
  }

  void _lock() {
    _temp?.close();
    setState(() {
      _temp = null;
      _service = null;
      _staff = null;
      _paired = null;
      _role = null;
      _isNewFile = false;
      _error = null;
      _notice = null;
      _pairingReturnStage = null;
      _stage = _CwStage.role;
    });
  }

  @override
  Widget build(BuildContext context) {
    switch (_stage) {
      case _CwStage.loading:
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      case _CwStage.role:
        return _RoleScreen(
          needsPassword: _needsPassword,
          onChoose: _chooseRole,
        );
      case _CwStage.unlock:
        return _UnlockScreen(
          role: _role ?? 'cashier',
          needsPassword: _needsPassword,
          isNewFile: _isNewFile,
          busy: _busy,
          error: _error,
          onUnlock: _openTemp,
          onBack: () => setState(() => _stage = _CwStage.role),
        );
      case _CwStage.pairing:
        return _PairingScreen(
          role: _role ?? 'cashier',
          busy: _busy,
          error: _error,
          notice: _notice,
          existing: _service?.device(),
          paired: _paired,
          staff: _service?.staff() ?? const [],
          onPair: _pairDevice,
          onSave: _savePairingResponse,
          onExportResponse: _exportExistingResponse,
          onDeleteStaff: _deleteLocalStaff,
          onForgetPairing: _forgetPairing,
          onBack: _closePairing,
        );
      case _CwStage.login:
        return _LoginScreen(
          role: _role ?? 'cashier',
          staff: _service?.staff() ?? const [],
          busy: _busy,
          error: _error,
          notice: _notice,
          onLogin: _login,
          onCreatePin: _createPersonalPin,
          onSync: () => _openPairing(returnStage: _CwStage.login),
          onBack: _lock,
        );
      case _CwStage.home:
        final device = _service?.device();
        return _HomeScreen(
          role: _role ?? 'cashier',
          staffName: _staff?.name ?? '',
          deviceCode: device?.deviceCode ?? '',
          catalogVersion: _service?.catalogVersion() ?? '0',
          sessionMinutes: _service?.sessionPolicy().timeoutMinutes ?? 15,
          onOpen: _openPos,
          onSync: () => _openPairing(returnStage: _CwStage.home),
          onSwitchStaff: _switchStaff,
          onLock: _lock,
        );
      case _CwStage.error:
        return _ErrorScreen(
          message: _error ?? 'Terjadi masalah.',
          onRetry: _loadEnvironment,
        );
    }
  }
}

String _roleLabel(String role) => role == 'warehouse' ? 'Gudang' : 'Kasir';

/// Label peran lain yang berkas temp-nya masih ada di perangkat ini.
///
/// Seed tanda tangan bersifat satu per perangkat, jadi peran lain yang masih
/// punya berkas harus ikut diperhitungkan sebelum dialog pemutusan pairing.
List<String> _otherPairedRoleLabels(CwEnvironment environment, String role) => [
  for (final other in otherRolesWithTempFiles(environment, role))
    _roleLabel(other),
];

class _RoleScreen extends StatelessWidget {
  const _RoleScreen({required this.needsPassword, required this.onChoose});

  final bool needsPassword;
  final void Function(String role) onChoose;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Posarus Kasir & Gudang')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  'Pilih peran perangkat. Setiap peran punya berkas data '
                  'terpisah; ganti peran menutup berkas yang aktif.',
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  key: const Key('cw-role-cashier'),
                  onPressed: () => onChoose('cashier'),
                  icon: const Icon(Icons.point_of_sale),
                  label: const Text('Masuk sebagai Kasir'),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  key: const Key('cw-role-warehouse'),
                  onPressed: () => onChoose('warehouse'),
                  icon: const Icon(Icons.inventory_2),
                  label: const Text('Masuk sebagai Gudang'),
                ),
                const SizedBox(height: 16),
                Text(
                  needsPassword
                      ? 'Perangkat ini membuka berkas dengan kata sandi perangkat '
                            '(C&W), bukan kata sandi database/admin O&A.'
                      : 'Berkas dibuka dengan Keystore perangkat; tidak ada kata '
                            'sandi database O&A yang dipakai di sini.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _UnlockScreen extends StatefulWidget {
  const _UnlockScreen({
    required this.role,
    required this.needsPassword,
    required this.isNewFile,
    required this.busy,
    required this.error,
    required this.onUnlock,
    required this.onBack,
  });

  final String role;
  final bool needsPassword;
  final bool isNewFile;
  final bool busy;
  final String? error;
  final Future<void> Function({String? password}) onUnlock;
  final VoidCallback onBack;

  @override
  State<_UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<_UnlockScreen> {
  late final TextEditingController _password;
  late final TextEditingController _confirm;
  String? _formError;

  @override
  void initState() {
    super.initState();
    _password = TextEditingController();
    _confirm = TextEditingController();
  }

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    final password = _password.text;
    if (widget.isNewFile) {
      if (password.length < 8) {
        setState(
          () => _formError = 'Kata sandi perangkat minimal 8 karakter.',
        );
        return;
      }
      if (password != _confirm.text) {
        setState(
          () => _formError = 'Ulangi kata sandi perangkat dengan sama.',
        );
        return;
      }
    } else if (password.isEmpty) {
      setState(() => _formError = 'Isi kata sandi perangkat dulu.');
      return;
    }
    setState(() => _formError = null);
    widget.onUnlock(password: password);
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.isNewFile;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          isNew
              ? 'Buat berkas ${_roleLabel(widget.role)}'
              : 'Buka berkas ${_roleLabel(widget.role)}',
        ),
        leading: IconButton(
          onPressed: widget.onBack,
          icon: const Icon(Icons.arrow_back),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  'Berkas peran ini terenkripsi SQLCipher dengan kunci perangkat '
                  'sendiri (PBKDF2-HMAC-SHA256 600.000 iterasi + salt per berkas). '
                  'Kata sandi perangkat C&W ini terpisah dari kata sandi '
                  'database/admin O&A — jangan pakai kata sandi yang sama.',
                ),
                const SizedBox(height: 16),
                if (!widget.needsPassword)
                  FilledButton.icon(
                    key: const Key('cw-unlock-keystore'),
                    onPressed: widget.busy ? null : () => widget.onUnlock(),
                    icon: const Icon(Icons.fingerprint),
                    label: const Text('Buka dengan Keystore'),
                  )
                else ...[
                  if (isNew) ...[
                    TextField(
                      key: const Key('cw-password-new'),
                      controller: _password,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText:
                            'Kata sandi perangkat baru (min. 8 karakter)',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('cw-password-confirm'),
                      controller: _confirm,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Ulangi kata sandi perangkat',
                      ),
                    ),
                  ] else
                    TextField(
                      key: const Key('cw-password'),
                      controller: _password,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Kata sandi perangkat C&W',
                      ),
                    ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    key: const Key('cw-unlock'),
                    onPressed: widget.busy ? null : _submit,
                    icon: Icon(
                      isNew ? Icons.enhanced_encryption : Icons.lock_open,
                    ),
                    label: Text(isNew ? 'Buat & Buka Berkas' : 'Buka berkas'),
                  ),
                ],
                if (widget.error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    widget.error!,
                    key: const Key('cw-unlock-error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                if (_formError != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _formError!,
                    key: const Key('cw-unlock-form-error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PairingScreen extends StatefulWidget {
  const _PairingScreen({
    required this.role,
    required this.busy,
    required this.error,
    required this.notice,
    required this.existing,
    required this.paired,
    required this.staff,
    required this.onPair,
    required this.onSave,
    required this.onExportResponse,
    required this.onDeleteStaff,
    required this.onForgetPairing,
    required this.onBack,
  });

  final String role;
  final bool busy;
  final String? error;
  final String? notice;
  final CwDeviceSummary? existing;
  final CwPairingSummary? paired;

  /// Staf lokal berkas ini (bisa dihapus per perangkat setelah konfirmasi).
  final List<CwLocalStaff> staff;
  final Future<void> Function(String pairingPin) onPair;
  final Future<void> Function() onSave;
  final Future<void> Function(String pairingPin) onExportResponse;
  final Future<void> Function(CwLocalStaff staff) onDeleteStaff;
  final Future<void> Function() onForgetPairing;
  final VoidCallback onBack;

  @override
  State<_PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends State<_PairingScreen> {
  final _pin = TextEditingController();

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final result = widget.paired?.device;
    final existing = widget.existing;
    final device = result ?? existing;
    final alreadyPaired = existing != null;
    return Scaffold(
      appBar: AppBar(
        title: Text(alreadyPaired ? 'Sinkronisasi Perangkat' : 'Pasangkan Perangkat'),
        leading: IconButton(
          key: const Key('cw-pair-back'),
          onPressed: widget.onBack,
          icon: const Icon(Icons.arrow_back),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  alreadyPaired
                      ? 'Perangkat ini sudah terpasang. Impor undangan terbaru '
                            'dari aplikasi Pemilik/Admin untuk menambah staf '
                            'resmi atau memperbarui batas sesi tanpa mengubah '
                            'identitas perangkat.'
                      : 'Berkas ${_roleLabel(widget.role)} ini belum '
                            'dipasangkan ke toko. Impor berkas undangan dari '
                            'Menu Audit/Sinkronisasi Data aplikasi '
                            'Pemilik/Admin, lalu masukkan PIN pairing yang '
                            'Admin buat.',
                ),
                const SizedBox(height: 12),
                if (device == null) ...[
                  TextField(
                    key: const Key('cw-pair-pin'),
                    controller: _pin,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: const InputDecoration(
                      labelText: 'PIN pairing dari Admin (4-6 angka)',
                    ),
                  ),
                  const Text(
                    'PIN pairing hanya untuk impor/ekspor berkas pairing. '
                    'Nanti setiap petugas membuat PIN pribadi sendiri.',
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    key: const Key('cw-pair-pick'),
                    onPressed: widget.busy
                        ? null
                        : () => widget.onPair(_pin.text),
                    icon: const Icon(Icons.file_open),
                    label: const Text('Impor berkas undangan'),
                  ),
                ] else ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Perangkat ${device.deviceCode} '
                            '(${_roleLabel(device.allowedRole)})',
                            key: const Key('cw-pair-device'),
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Text('Gudang: ${device.warehouseId}'),
                          const SizedBox(height: 8),
                          if (result != null)
                            const Text(
                              'Simpan berkas balasan, lalu impor berkas itu di '
                              'Menu Audit/Sinkronisasi Data aplikasi '
                              'Pemilik/Admin.',
                            )
                          else
                            const Text(
                              'Kunci perangkat sudah terpasang. Perubahan '
                              'staf dan batas sesi masuk lewat undangan '
                              'terbaru dari Pemilik/Admin.',
                            ),
                          const SizedBox(height: 8),
                          FilledButton.icon(
                            key: const Key('cw-pair-save'),
                            onPressed: result == null || widget.busy
                                ? null
                                : widget.onSave,
                            icon: const Icon(Icons.save_alt),
                            label: const Text('Simpan berkas balasan'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Terima paket undangan',
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Pilih berkas undangan terbaru dari Admin, isi PIN '
                            'pairing yang menyertainya, lalu impor. Staf baru '
                            'langsung muncul di daftar login.',
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            key: const Key('cw-pair-import-pin'),
                            controller: _pin,
                            obscureText: true,
                            keyboardType: TextInputType.number,
                            maxLength: 6,
                            decoration: const InputDecoration(
                              labelText: 'PIN pairing dari Admin (4-6 angka)',
                            ),
                          ),
                          OutlinedButton.icon(
                            key: const Key('cw-pair-import'),
                            onPressed: widget.busy
                                ? null
                                : () => widget.onPair(_pin.text),
                            icon: const Icon(Icons.file_open),
                            label: const Text('Impor undangan terbaru'),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Berkas balasan hanya perlu diekspor ulang bila '
                            'Admin meminta. PIN pairing berbeda dari PIN '
                            'pribadi staf.',
                          ),
                          const SizedBox(height: 4),
                          OutlinedButton.icon(
                            key: const Key('cw-pair-reexport'),
                            onPressed: widget.busy
                                ? null
                                : () => widget.onExportResponse(_pin.text),
                            icon: const Icon(Icons.ios_share),
                            label: const Text('Ekspor ulang berkas balasan'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (alreadyPaired) ...[
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Petugas di perangkat ini',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Menghapus petugas di sini hanya berlaku untuk '
                              'perangkat ini. Kelola Staf di O&A tidak '
                              'berubah; undangan berikutnya bisa membawa '
                              'petugas itu kembali dengan PIN baru.',
                            ),
                            if (widget.staff.isEmpty)
                              const Padding(
                                padding: EdgeInsets.only(top: 8),
                                child: Text('Belum ada petugas lokal.'),
                              )
                            else
                              for (final row in widget.staff)
                                ListTile(
                                  key: Key('cw-pair-staff-${row.id}'),
                                  contentPadding: EdgeInsets.zero,
                                  leading: const Icon(Icons.person_outline),
                                  title: Text(row.name),
                                  subtitle: Text(
                                    row.needsPin
                                        ? '${_roleLabel(row.role)} • PIN belum '
                                              'dibuat'
                                        : '${_roleLabel(row.role)} • PIN siap',
                                  ),
                                  trailing: TextButton(
                                    key: Key(
                                      'cw-pair-staff-delete-${row.id}',
                                    ),
                                    onPressed: widget.busy
                                        ? null
                                        : () => widget.onDeleteStaff(row),
                                    child: const Text('Hapus'),
                                  ),
                                ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Putuskan pairing',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Identitas perangkat, kunci tanda tangan, dan '
                              'berkas data C&W di perangkat ini dihapus. '
                              'Transaksi yang belum dikirim ke O&A ikut '
                              'hilang. Perangkat harus dipasangkan ulang '
                              'dengan undangan baru.',
                            ),
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              key: const Key('cw-unpair'),
                              onPressed: widget.busy
                                  ? null
                                  : widget.onForgetPairing,
                              icon: const Icon(Icons.link_off),
                              label: const Text('Putuskan pairing'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
                if (widget.notice != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    widget.notice!,
                    key: const Key('cw-pair-notice'),
                    style: TextStyle(color: theme.colorScheme.primary),
                  ),
                ],
                if (widget.error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    widget.error!,
                    key: const Key('cw-pair-error'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LoginScreen extends StatefulWidget {
  const _LoginScreen({
    required this.role,
    required this.staff,
    required this.busy,
    required this.error,
    required this.notice,
    required this.onLogin,
    required this.onCreatePin,
    required this.onSync,
    required this.onBack,
  });

  final String role;
  final List<CwLocalStaff> staff;
  final bool busy;
  final String? error;
  final String? notice;
  final Future<void> Function(String staffId, String pin) onLogin;
  final Future<void> Function({
    required String staffId,
    required String pin,
  })
  onCreatePin;
  final VoidCallback onSync;
  final VoidCallback onBack;

  @override
  State<_LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<_LoginScreen> {
  static final RegExp _pinPattern = RegExp(r'^[0-9]{4,6}$');

  final _pin = TextEditingController();
  final _confirm = TextEditingController();
  String? _selectedStaffId;
  String? _formError;

  @override
  void dispose() {
    _pin.dispose();
    _confirm.dispose();
    super.dispose();
  }

  CwLocalStaff? get _selected {
    for (final row in widget.staff) {
      if (row.id == _selectedStaffId) {
        return row;
      }
    }
    return null;
  }

  void _submit() {
    final selected = _selected;
    if (selected == null) {
      setState(() => _formError = 'Pilih petugas shift dulu.');
      return;
    }
    final pin = _pin.text.trim();
    if (!_pinPattern.hasMatch(pin)) {
      setState(() => _formError = 'PIN harus 4-6 digit angka.');
      return;
    }
    if (selected.needsPin && pin != _confirm.text.trim()) {
      setState(() => _formError = 'Ulangi PIN pribadi dengan tepat.');
      return;
    }
    setState(() => _formError = null);
    if (selected.needsPin) {
      widget.onCreatePin(staffId: selected.id, pin: pin);
    } else {
      widget.onLogin(selected.id, pin);
    }
  }

  @override
  Widget build(BuildContext context) {
    final staff = widget.staff;
    final selected = _selected;
    final needsPin = selected?.needsPin ?? false;
    return Scaffold(
      appBar: AppBar(
        title: Text('Masuk ${_roleLabel(widget.role)}'),
        leading: IconButton(
          key: const Key('cw-login-back'),
          onPressed: widget.onBack,
          icon: const Icon(Icons.arrow_back),
        ),
        actions: [
          IconButton(
            key: const Key('cw-login-sync'),
            tooltip: 'Sinkronisasi / undangan perangkat',
            onPressed: widget.busy ? null : widget.onSync,
            icon: const Icon(Icons.sync),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (staff.isEmpty)
                  const Text(
                    'Roster staf belum ada di berkas ini. Pasangkan ulang '
                    'perangkat dengan undangan baru dari Menu Audit.',
                  )
                else ...[
                  Text(
                    'Pilih petugas shift (staf resmi Kelola Staf)',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final row in staff)
                    ListTile(
                      key: Key('cw-staff-${row.id}'),
                      selected: _selectedStaffId == row.id,
                      leading: Icon(
                        _selectedStaffId == row.id
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                      ),
                      title: Text(row.name),
                      subtitle: Text(
                        row.needsPin
                            ? '${_roleLabel(row.role)} • PIN belum dibuat'
                            : '${_roleLabel(row.role)} • PIN siap',
                      ),
                      onTap: () => setState(() {
                        _selectedStaffId = row.id;
                        _pin.clear();
                        _confirm.clear();
                        _formError = null;
                      }),
                    ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('cw-pin'),
                    controller: _pin,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: InputDecoration(
                      labelText: needsPin
                          ? 'Buat PIN pribadi (4-6 angka)'
                          : 'PIN pribadi petugas',
                    ),
                  ),
                  if (needsPin) ...[
                    TextField(
                      key: const Key('cw-pin-confirm'),
                      controller: _confirm,
                      obscureText: true,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: const InputDecoration(
                        labelText: 'Ulangi PIN pribadi',
                      ),
                    ),
                    const Text(
                      'PIN pribadi harus BERBEDA dari PIN pairing undangan. '
                      'PIN ini dipakai petugas untuk masuk setiap shift.',
                    ),
                  ],
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    key: Key(needsPin ? 'cw-create-pin' : 'cw-login'),
                    onPressed: widget.busy || selected == null ? null : _submit,
                    icon: Icon(needsPin ? Icons.pin : Icons.login),
                    label: Text(needsPin ? 'Buat PIN pribadi' : 'Masuk'),
                  ),
                ],
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const Key('cw-login-import-invitation'),
                  onPressed: widget.busy ? null : widget.onSync,
                  icon: const Icon(Icons.file_download_outlined),
                  label: const Text('Terima Paket Undangan / Sync Data'),
                ),
                if (widget.notice != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    widget.notice!,
                    key: const Key('cw-login-notice'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ],
                if (widget.error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    widget.error!,
                    key: const Key('cw-login-error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                if (_formError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _formError!,
                    key: const Key('cw-login-form-error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeScreen extends StatelessWidget {
  const _HomeScreen({
    required this.role,
    required this.staffName,
    required this.deviceCode,
    required this.catalogVersion,
    required this.sessionMinutes,
    required this.onOpen,
    required this.onSync,
    required this.onSwitchStaff,
    required this.onLock,
  });

  final String role;
  final String staffName;
  final String deviceCode;
  final String catalogVersion;
  final int sessionMinutes;
  final VoidCallback onOpen;
  final VoidCallback onSync;
  final VoidCallback onSwitchStaff;
  final VoidCallback onLock;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Posarus ${_roleLabel(role)}'),
        actions: [
          IconButton(
            key: const Key('cw-switch-staff'),
            tooltip: 'Ganti staf',
            onPressed: onSwitchStaff,
            icon: const Icon(Icons.switch_account),
          ),
          IconButton(
            key: const Key('cw-lock'),
            tooltip: 'Kunci perangkat',
            onPressed: onLock,
            icon: const Icon(Icons.lock),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  key: const Key('cw-home'),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          staffName,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 4),
                        Text('Peran: ${_roleLabel(role)}'),
                        Text('Kode perangkat: $deviceCode'),
                        Text('Katalog versi: $catalogVersion'),
                        Text('Batas sesi: $sessionMinutes menit'),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    key: const Key('cw-home-open-pos'),
                    leading: Icon(
                      role == 'warehouse'
                          ? Icons.inventory_2_outlined
                          : Icons.point_of_sale,
                    ),
                    title: Text(
                      role == 'warehouse' ? 'Buka Gudang' : 'Buka Kasir',
                    ),
                    subtitle: Text(
                      role == 'warehouse'
                          ? 'Katalog, stok masuk, dan usul barang baru.'
                          : 'Cari barang, bayar, dan batalkan penjualan '
                                'hari ini.',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onOpen,
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    key: const Key('cw-home-sync'),
                    leading: const Icon(Icons.sync),
                    title: const Text('Sinkronisasi Data'),
                    subtitle: const Text(
                      'Terima undangan terbaru, tambah staf, atau ekspor ulang '
                      'berkas balasan.',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onSync,
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Layar kasir/Gudang memakai katalog hasil sinkron dari O&A. '
                  'Transaksi ditulis ke berkas temp dan diantar lewat berkas '
                  'amplop saat Tutup Buku.',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ErrorScreen extends StatelessWidget {
  const _ErrorScreen({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: onRetry,
                child: const Text('Coba lagi'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
