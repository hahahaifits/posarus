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
import '../../domain/services/cw_temp_db_service.dart';
import '../pairing/pairing_file_io.dart';

/// Aplikasi `C&W`.
class CwApp extends StatelessWidget {
  const CwApp({
    super.key,
    this.environmentLoader,
    this.opener,
    this.pairingIo,
    this.deviceServiceFactory,
  });

  final Future<CwEnvironment> Function()? environmentLoader;
  final CwTempOpener? opener;
  final PairingFileIo? pairingIo;
  final CwDeviceService Function(CwEnvironment environment, CwTempDb temp)?
  deviceServiceFactory;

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
  });

  final Future<CwEnvironment> Function() environmentLoader;
  final CwTempOpener opener;
  final PairingFileIo? pairingIo;
  final CwDeviceService Function(CwEnvironment environment, CwTempDb temp)?
  deviceServiceFactory;

  @override
  State<CwGate> createState() => _CwGateState();
}

class _CwGateState extends State<CwGate> {
  _CwStage _stage = _CwStage.loading;
  CwEnvironment? _environment;
  CwTempDb? _temp;
  CwDeviceService? _service;
  String? _role;
  String? _error;
  bool _needsPassword = false;
  bool _busy = false;
  CwLocalStaff? _staff;
  CwPairingSummary? _paired;

  @override
  void initState() {
    super.initState();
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

  void _chooseRole(String role) {
    setState(() {
      _role = role;
      _error = null;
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
      final device = service.device();
      setState(() {
        _temp = temp;
        _service = service;
        _staff = null;
        _paired = null;
        _busy = false;
        _stage = device == null ? _CwStage.pairing : _CwStage.login;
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
        _error = 'Kata sandi salah atau berkas perangkat rusak.';
      });
    }
  }

  PairingFileIo get _pairingIo => widget.pairingIo ?? PlatformPairingFileIo();

  Future<void> _pairDevice() async {
    final service = _service;
    if (service == null || _busy) {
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
    try {
      final paired = await service.pair(picked.bytes);
      if (!mounted) {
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
      _paired = null;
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

  Future<void> _activateStaffPin({
    required String staffId,
    required String name,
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
      await service.setStaffPin(staffId: staffId, name: name, pin: pin);
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = 'PIN $name diaktifkan. Pilih petugas untuk masuk.';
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

  void _switchStaff() {
    setState(() {
      _staff = null;
      _error = null;
      _stage = _CwStage.login;
    });
  }

  void _lock() {
    _temp?.close();
    setState(() {
      _temp = null;
      _service = null;
      _staff = null;
      _paired = null;
      _role = null;
      _error = null;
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
          paired: _paired,
          onPair: _pairDevice,
          onSave: _savePairingResponse,
        );
      case _CwStage.login:
        return _LoginScreen(
          role: _role ?? 'cashier',
          staff: _service?.staff() ?? const [],
          busy: _busy,
          error: _error,
          onLogin: _login,
          onActivatePin: _activateStaffPin,
        );
      case _CwStage.home:
        final device = _service?.device();
        return _HomeScreen(
          role: _role ?? 'cashier',
          staffName: _staff?.name ?? '',
          deviceCode: device?.deviceCode ?? '',
          catalogVersion: _service?.catalogVersion() ?? '0',
          sessionMinutes: _service?.sessionPolicy().timeoutMinutes ?? 15,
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
                      ? 'Perangkat ini membuka berkas dengan kata sandi.'
                      : 'Berkas dibuka dengan Keystore perangkat.',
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
    required this.busy,
    required this.error,
    required this.onUnlock,
    required this.onBack,
  });

  final String role;
  final bool needsPassword;
  final bool busy;
  final String? error;
  final Future<void> Function({String? password}) onUnlock;
  final VoidCallback onBack;

  @override
  State<_UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<_UnlockScreen> {
  late final TextEditingController _password;

  @override
  void initState() {
    super.initState();
    _password = TextEditingController();
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Buka berkas ${_roleLabel(widget.role)}'),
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
                  'Berkas peran ini terenkripsi SQLCipher dengan kunci '
                  'perangkat sendiri. DB Utama tidak pernah dibuka di sini.',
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
                  TextField(
                    key: const Key('cw-password'),
                    controller: _password,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Kata sandi perangkat',
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    key: const Key('cw-unlock'),
                    onPressed: widget.busy
                        ? null
                        : () => widget.onUnlock(password: _password.text),
                    icon: const Icon(Icons.lock_open),
                    label: const Text('Buka berkas'),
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
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PairingScreen extends StatelessWidget {
  const _PairingScreen({
    required this.role,
    required this.busy,
    required this.error,
    required this.paired,
    required this.onPair,
    required this.onSave,
  });

  final String role;
  final bool busy;
  final String? error;
  final CwPairingSummary? paired;
  final Future<void> Function() onPair;
  final Future<void> Function() onSave;

  @override
  Widget build(BuildContext context) {
    final device = paired?.device;
    return Scaffold(
      appBar: AppBar(title: const Text('Pasangkan Perangkat')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  'Berkas ${_roleLabel(role)} ini belum dipasangkan ke toko. '
                  'Impor berkas undangan dari Menu Audit aplikasi Pemilik/Admin.',
                ),
                const SizedBox(height: 16),
                if (device == null) ...[
                  FilledButton.icon(
                    key: const Key('cw-pair-pick'),
                    onPressed: busy ? null : onPair,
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
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Text('Gudang: ${device.warehouseId}'),
                          const SizedBox(height: 8),
                          const Text(
                            'Simpan berkas balasan, lalu impor berkas itu di '
                            'Menu Audit aplikasi Pemilik/Admin.',
                          ),
                          const SizedBox(height: 8),
                          FilledButton.icon(
                            key: const Key('cw-pair-save'),
                            onPressed: busy ? null : onSave,
                            icon: const Icon(Icons.save_alt),
                            label: const Text('Simpan berkas balasan'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    error!,
                    key: const Key('cw-pair-error'),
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

class _LoginScreen extends StatefulWidget {
  const _LoginScreen({
    required this.role,
    required this.staff,
    required this.busy,
    required this.error,
    required this.onLogin,
    required this.onActivatePin,
  });

  final String role;
  final List<CwLocalStaff> staff;
  final bool busy;
  final String? error;
  final Future<void> Function(String staffId, String pin) onLogin;
  final Future<void> Function({
    required String staffId,
    required String name,
    required String pin,
  })
  onActivatePin;

  @override
  State<_LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<_LoginScreen> {
  late final TextEditingController _pin;
  late final TextEditingController _staffId;
  late final TextEditingController _staffName;
  late final TextEditingController _newPin;
  String? _selectedStaffId;

  @override
  void initState() {
    super.initState();
    _pin = TextEditingController();
    _staffId = TextEditingController();
    _staffName = TextEditingController();
    _newPin = TextEditingController();
  }

  @override
  void dispose() {
    _pin.dispose();
    _staffId.dispose();
    _staffName.dispose();
    _newPin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final staff = widget.staff;
    return Scaffold(
      appBar: AppBar(title: Text('Masuk ${_roleLabel(widget.role)}')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (staff.isEmpty)
                  const Text(
                    'Belum ada petugas lokal di perangkat ini. Aktifkan PIN '
                    'petugas resmi lebih dulu di bawah.',
                  )
                else ...[
                  Text(
                    'Pilih petugas shift',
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
                        row.isActive
                            ? '${_roleLabel(row.role)} • aktif'
                            : '${_roleLabel(row.role)} • nonaktif',
                      ),
                      onTap: () => setState(() => _selectedStaffId = row.id),
                    ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('cw-pin'),
                    controller: _pin,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'PIN petugas'),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    key: const Key('cw-login'),
                    onPressed: widget.busy || _selectedStaffId == null
                        ? null
                        : () => widget.onLogin(_selectedStaffId!, _pin.text),
                    icon: const Icon(Icons.login),
                    label: const Text('Masuk'),
                  ),
                ],
                const SizedBox(height: 20),
                Text(
                  'Aktifkan PIN petugas di perangkat ini',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('cw-activate-staff-id'),
                  controller: _staffId,
                  decoration: const InputDecoration(
                    labelText: 'ID petugas (dari O&A)',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('cw-activate-staff-name'),
                  controller: _staffName,
                  decoration: const InputDecoration(labelText: 'Nama petugas'),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('cw-activate-staff-pin'),
                  controller: _newPin,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'PIN baru'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const Key('cw-activate-staff'),
                  onPressed: widget.busy
                      ? null
                      : () => widget.onActivatePin(
                          staffId: _staffId.text.trim(),
                          name: _staffName.text.trim(),
                          pin: _newPin.text,
                        ),
                  icon: const Icon(Icons.pin),
                  label: const Text('Aktifkan PIN'),
                ),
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
    required this.onSwitchStaff,
    required this.onLock,
  });

  final String role;
  final String staffName;
  final String deviceCode;
  final String catalogVersion;
  final int sessionMinutes;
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
