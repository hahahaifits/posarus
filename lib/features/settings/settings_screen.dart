/// Layar Pengaturan: profil toko, identitas struk, keamanan, diagnostik.
///
/// Kartu dibungkus `RepaintBoundary` dan memakai `Card(elevation: 0)` dengan
/// garis tepi tipis agar menggulir tanpa bayangan berlapis. Rebuild dipersempit
/// lewat `ListenableBuilder`, bukan `setState` global pada seluruh layar.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/crypto/device_key_vault.dart'
    show DeviceVaultUnavailableCode;
import '../../core/crypto/pin_service.dart';
import '../../core/utils/clock.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/diagnostic_log_service.dart';
import '../../domain/services/staff_directory_service.dart';
import '../../domain/services/staff_pin_service.dart';
import '../../domain/services/staff_roles.dart';
import '../../domain/services/store_settings_service.dart';
import '../auth/fast_unlock_offer_dialog.dart';
import '../common/keyboard_dismiss.dart';
import '../common/loading_texts.dart';
import '../common/password_field.dart';
import '../common/pin_dot_field.dart';
import '../setup/setup_screen.dart';
import '../staff/staff_directory_screen.dart';
import 'settings_controller.dart';

/// Kode alasan yang layak ditampilkan, atau null untuk platform desktop.
///
/// `platform` (Windows/desktop) tetap memakai teks lama "Hanya tersedia di
/// Android". Kode lain di Android wajib tampil jujur beserta baris `Kode: ...`
/// supaya penyebab langsung terbaca di perangkat tanpa menebak.
String? _shownUnavailableCode(String? rawCode) {
  if (rawCode == null || rawCode == DeviceVaultUnavailableCode.platform) {
    return null;
  }
  return DeviceVaultUnavailableCode.normalized(rawCode);
}

/// Penjelasan sederhana per kode alasan (tanpa pesan exception mentah).
String _fastUnlockUnavailableHint(String code) {
  switch (code) {
    case DeviceVaultUnavailableCode.noDeviceLock:
      return 'Buka Cepat belum bisa dipakai: perangkat ini belum punya kunci '
          'layar (PIN, pola, atau kata sandi). Pasang kunci layar lebih dulu.';
    case DeviceVaultUnavailableCode.noEnrollment:
      return 'Buka Cepat belum siap: belum ada sidik jari atau kunci layar '
          'yang terdaftar. Daftarkan dulu di pengaturan keamanan Android.';
    case DeviceVaultUnavailableCode.permission:
      return 'Izin biometrik ditolak sistem Android. Selama izin itu ditolak, '
          'Buka Cepat tidak bisa dipakai.';
    case DeviceVaultUnavailableCode.pluginMissing:
      return 'Layanan biometrik Android tidak tersedia di perangkat ini, jadi '
          'Buka Cepat belum bisa dipakai.';
    case DeviceVaultUnavailableCode.noHardware:
      return 'Perangkat ini tidak punya sensor biometrik, jadi Buka Cepat '
          'belum bisa dipakai.';
    case DeviceVaultUnavailableCode.hwUnavailable:
      return 'Sensor biometrik sedang tidak bisa dipakai. Coba lagi nanti.';
    case DeviceVaultUnavailableCode.keystoreInvalidated:
      return 'Kunci Buka Cepat sudah tidak berlaku (misalnya setelah sidik '
          'jari baru didaftarkan). Masuk dengan kata sandi admin, lalu '
          'matikan dan aktifkan ulang Buka Cepat.';
    default:
      return 'Buka Cepat (biometrik) belum tersedia di perangkat ini.';
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.session,
    required this.paths,
    this.controller,
    this.service,
    this.diagnostics,
    this.clock,
    this.appVersion = kAppVersion,
    this.loadDeviceVaultStatus,
    this.onSetDeviceVaultEnabled,
    this.staffDirectoryService,
  });

  final AppSession session;
  final AppDataPaths paths;
  final SettingsController? controller;
  final StoreSettingsService? service;
  final DiagnosticLogService? diagnostics;
  final Clock? clock;
  final String appVersion;

  /// Direktori staf untuk layar Kelola Staf; bawaan memakai sesi ini.
  final StaffDirectoryService? staffDirectoryService;

  /// Membaca status Buka Cepat; null menyembunyikan kartu Buka Cepat.
  final Future<DeviceVaultStatus> Function()? loadDeviceVaultStatus;

  /// Menyalakan/mematikan Buka Cepat setelah kata sandi admin diverifikasi.
  ///
  /// Domain menyimpan/menghapus DEK pada operasi yang sama; UI hanya
  /// meneruskan kata sandi dan tidak pernah menerima DEK.
  final Future<void> Function(bool enabled, String password)?
  onSetDeviceVaultEnabled;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  /// Jeda centang hijau setelah PIN tersimpan.
  static const Duration _pinSuccessDelay = Duration(milliseconds: 700);

  late final SettingsController _controller;
  late final bool _ownsController;
  final _storeName = TextEditingController();
  final _phone = TextEditingController();
  final _footer = TextEditingController();
  final _pin = TextEditingController();
  final _cwSession = TextEditingController();
  String _timezone = kDefaultStoreTimezone;
  bool _initialized = false;
  PinDotFieldStatus _pinStatus = PinDotFieldStatus.idle;
  Timer? _pinSuccessTimer;
  DeviceVaultStatus? _vaultStatus;
  bool _vaultBusy = false;

  @override
  void initState() {
    super.initState();
    final provided = widget.controller;
    if (provided == null) {
      _controller = SettingsController(
        session: widget.session,
        paths: widget.paths,
        service: widget.service,
        diagnostics: widget.diagnostics,
        clock: widget.clock,
        appVersion: widget.appVersion,
      );
      _ownsController = true;
    } else {
      _controller = provided;
      _ownsController = false;
    }
    _controller.addListener(_onChanged);
    _controller.load();
    if (widget.loadDeviceVaultStatus != null) {
      _loadVaultStatus();
    }
  }

  @override
  void dispose() {
    _pinSuccessTimer?.cancel();
    _controller.removeListener(_onChanged);
    if (_ownsController) {
      _controller.dispose();
    }
    _storeName.dispose();
    _phone.dispose();
    _footer.dispose();
    _pin.dispose();
    _cwSession.dispose();
    super.dispose();
  }

  /// Hanya mengisi isian sekali saat profil pertama kali terbaca.
  ///
  /// Rebuild kartu diurus `ListenableBuilder` di [build], jadi tidak ada
  /// `setState(() {})` global pada setiap notifikasi.
  void _onChanged() {
    final profile = _controller.profile;
    if (profile != null && !_initialized) {
      _initialized = true;
      _storeName.text = profile.storeName;
      _phone.text = profile.storePhone;
      _footer.text = profile.receiptFooter;
      _timezone = profile.storeTimezone;
      _cwSession.text = '${_controller.cwSessionMinutes}';
    }
  }

  Future<void> _saveCwSession() async {
    FocusScope.of(context).unfocus();
    final minutes = int.tryParse(_cwSession.text.trim());
    if (minutes == null || minutes < 1 || minutes > 720) {
      _showSnack('Batas sesi kasir/Gudang harus 1-720 menit.', error: true);
      return;
    }
    final saved = await _controller.saveCwSessionTimeout(minutes);
    if (!saved) {
      final message = _controller.error;
      _showSnack(
        message ?? 'Batas sesi kasir/Gudang gagal disimpan.',
        error: true,
      );
      return;
    }
    _showSnack('Batas sesi kasir/Gudang sudah disimpan.');
  }

  Future<void> _saveStore() async {
    FocusScope.of(context).unfocus();
    final saved = await _controller.saveStoreProfile(
      storeName: _storeName.text,
      storeTimezone: _timezone,
    );
    if (!mounted || !saved) {
      return;
    }
    _showSnack('Profil toko sudah disimpan.');
  }

  Future<void> _saveReceipt() async {
    FocusScope.of(context).unfocus();
    final saved = await _controller.saveReceiptProfile(
      storePhone: _phone.text,
      receiptFooter: _footer.text,
    );
    if (!mounted) {
      return;
    }
    if (!saved) {
      return;
    }
    final profile = _controller.profile;
    if (profile != null) {
      _phone.text = profile.storePhone;
      _footer.text = profile.receiptFooter;
    }
    _showSnack('Identitas struk sudah disimpan.');
  }

  Future<void> _savePin() async {
    FocusScope.of(context).unfocus();
    final value = _pin.text.trim();
    if (!const PinService().isValidPinFormat(value)) {
      setState(() => _pinStatus = PinDotFieldStatus.error);
      _controller.clearMessages();
      _showSnack('PIN admin harus 4-6 angka.', error: true);
      return;
    }
    if (_controller.pinStatus?.hasPin == true) {
      await _changePinWithPassword(value);
      return;
    }
    final saved = await _controller.saveAdminPin(value);
    if (!mounted) {
      return;
    }
    if (!saved) {
      setState(() => _pinStatus = PinDotFieldStatus.error);
      return;
    }
    _pin.clear();
    setState(() => _pinStatus = PinDotFieldStatus.success);
    // Timer (bukan `Future.delayed`) agar bisa dibatalkan saat layar ditutup.
    _pinSuccessTimer?.cancel();
    _pinSuccessTimer = Timer(_pinSuccessDelay, () {
      if (!mounted) {
        return;
      }
      setState(() => _pinStatus = PinDotFieldStatus.idle);
      _showSnack('PIN admin sudah disimpan.');
    });
  }

  /// Mengganti PIN yang sudah ada: kata sandi admin diverifikasi lebih dulu,
  /// baru derivasi PBKDF2 PIN baru dijalankan (sekuensial, bukan paralel).
  Future<void> _changePinWithPassword(String value) async {
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _PinPasswordDialog(
        onChange: (password, onStage) => _controller.changeAdminPin(
          pin: value,
          adminPassword: password,
          onStage: onStage,
        ),
      ),
    );
    if (!mounted || changed != true) {
      return;
    }
    _pin.clear();
    setState(() => _pinStatus = PinDotFieldStatus.idle);
    _showSnack('PIN admin sudah diganti.');
  }

  Future<void> _unlockPin() async {
    final unlocked = await _controller.unlockAdminPin();
    if (!mounted || !unlocked) {
      return;
    }
    _showSnack('Kunci PIN admin sudah dibuka.');
  }

  Future<void> _exportDiagnostics() async {
    final exported = await _controller.exportDiagnostics();
    if (!mounted || !exported) {
      return;
    }
    _showSnack('Ekspor diagnostik sudah dibuat.');
  }

  Future<void> _copyExportPath() async {
    final path = _controller.exportPath;
    if (path == null) {
      return;
    }
    await Clipboard.setData(ClipboardData(text: path));
    if (!mounted) {
      return;
    }
    _showSnack('Path disalin ke papan klip.');
  }

  Future<void> _changePassword() async {
    FocusScope.of(context).unfocus();
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) =>
          _AdminPasswordDialog(onChange: _controller.changeAdminPassword),
    );
    if (!mounted || changed != true) {
      return;
    }
    _showSnack('Kata sandi admin sudah diganti.');
  }

  Future<void> _openManageStaff() async {
    final role = widget.session.activeStaffRole;
    if (role == null || !role.can(Capability.manageStaff)) {
      _showSnack('Kelola Staf hanya untuk peran Pemilik.', error: true);
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => StaffDirectoryScreen(
          session: widget.session,
          service: widget.staffDirectoryService,
          clock: widget.clock,
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    await _controller.refreshPinStatus();
  }

  Future<void> _loadVaultStatus() async {
    final load = widget.loadDeviceVaultStatus;
    if (load == null) {
      return;
    }
    try {
      final status = await load();
      if (mounted) {
        setState(() => _vaultStatus = status);
      }
    } on Object {
      if (mounted) {
        setState(() {
          _vaultStatus = const DeviceVaultStatus.unavailable(
            unavailableCode: DeviceVaultUnavailableCode.unknown,
          );
        });
      }
    }
  }

  Future<void> _setFastUnlock(bool enabled) async {
    final apply = widget.onSetDeviceVaultEnabled;
    if (apply == null || _vaultBusy) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _vaultBusy = true);
    // Konfirmasi kata sandi admin wajib untuk menyalakan maupun mematikan.
    // Dialog menangani salah kata sandi (boleh ulang), pembatalan prompt OS,
    // dan penutupan dialog tanpa mengubah state apa pun.
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _FastUnlockPasswordDialog(
        enabled: enabled,
        onConfirm: (password) => apply(enabled, password),
      ),
    );
    if (!mounted) {
      return;
    }
    setState(() => _vaultBusy = false);
    if (confirmed == null) {
      return;
    }
    await _loadVaultStatus();
    if (!mounted) {
      return;
    }
    if (confirmed) {
      _showSnack(
        enabled
            ? 'Buka Cepat diaktifkan. Kunci harian disimpan di perangkat ini.'
            : 'Buka Cepat dimatikan dan kunci harian di perangkat sudah '
                  'dihapus.',
      );
    } else {
      // Prompt biometrik/kunci layar dibatalkan: state lama tidak diubah.
      _showSnack('Aktivasi Buka Cepat dibatalkan. Pengaturan tidak berubah.');
    }
  }

  void _showSnack(String message, {bool error = false}) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error
            ? Theme.of(context).colorScheme.errorContainer
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DismissKeyboard(
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Pengaturan'),
          actions: [
            IconButton(
              tooltip: 'Muat ulang',
              onPressed: _controller.busy ? null : _controller.load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: ListenableBuilder(
            listenable: _controller,
            builder: (context, _) => _buildBody(context),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final role = widget.session.activeStaffRole;
    final canManageProfile = role?.can(Capability.manageStoreProfile) ?? false;
    final canChangePassword =
        role?.can(Capability.changeStorePassword) ?? false;
    final canManageStaff = role?.can(Capability.manageStaff) ?? false;
    final canChangeOwnPin = role?.can(Capability.changeOwnPin) ?? false;
    final canViewDiagnostics = role?.can(Capability.viewDiagnostics) ?? false;
    final canQuickUnlock = role?.can(Capability.quickUnlock) ?? false;

    final leftColumn = <Widget>[
      if (canManageProfile) ...[
        _profileCard(context),
        const SizedBox(height: 12),
        _receiptCard(context),
        const SizedBox(height: 12),
        _cwDeviceCard(context),
      ],
    ];
    final rightColumn = <Widget>[
      if (canChangePassword || canChangeOwnPin) _securityCard(context),
      if (widget.loadDeviceVaultStatus != null && canQuickUnlock) ...[
        if (canChangePassword || canChangeOwnPin) const SizedBox(height: 12),
        _fastUnlockCard(context),
      ],
      if (canManageStaff) ...[
        if (canChangePassword ||
            canChangeOwnPin ||
            (widget.loadDeviceVaultStatus != null && canQuickUnlock))
          const SizedBox(height: 12),
        _staffCard(context),
      ],
      if (canViewDiagnostics) ...[
        if (canChangePassword ||
            canChangeOwnPin ||
            canManageStaff ||
            (widget.loadDeviceVaultStatus != null && canQuickUnlock))
          const SizedBox(height: 12),
        _diagnosticsCard(context),
      ],
    ];
    final noSections = leftColumn.isEmpty && rightColumn.isEmpty;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_controller.busy) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 4),
              Text(
                kSaveSettingsText,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
            ],
            if (_controller.error != null) ...[
              RepaintBoundary(
                child: Card(
                  elevation: 0,
                  color: theme.colorScheme.errorContainer,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(_controller.error!),
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (noSections)
              Card(
                key: const Key('settings-denied'),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    role == null
                        ? 'Pilih staf yang bertugas untuk membuka pengaturan.'
                        : 'Pengaturan ini tidak tersedia untuk peran '
                              '${role.label}.',
                  ),
                ),
              )
            else if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: Column(children: leftColumn)),
                  if (leftColumn.isNotEmpty && rightColumn.isNotEmpty)
                    const SizedBox(width: 16),
                  Expanded(child: Column(children: rightColumn)),
                ],
              )
            else ...[
              ...leftColumn,
              if (leftColumn.isNotEmpty && rightColumn.isNotEmpty)
                const SizedBox(height: 12),
              ...rightColumn,
            ],
            if (canViewDiagnostics) ...[
              const SizedBox(height: 12),
              _systemInfoCard(context),
            ],
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  Widget _profileCard(BuildContext context) {
    final theme = Theme.of(context);
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Profil Toko', style: theme.textTheme.titleMedium),
          const SizedBox(height: 10),
          TextField(
            key: const Key('settings-store-name'),
            controller: _storeName,
            maxLength: 80,
            decoration: const InputDecoration(
              labelText: 'Nama toko',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 4),
          DropdownButtonFormField<String>(
            key: const Key('settings-store-timezone'),
            isExpanded: true,
            initialValue: kTimezoneChoices.containsKey(_timezone)
                ? _timezone
                : kDefaultStoreTimezone,
            decoration: const InputDecoration(
              labelText: 'Zona waktu toko',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final entry in kTimezoneChoices.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: _controller.busy
                ? null
                : (value) {
                    if (value != null) {
                      setState(() => _timezone = value);
                    }
                  },
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('settings-save-store'),
            onPressed: _controller.busy ? null : _saveStore,
            icon: const Icon(Icons.save),
            label: const Text('Simpan Profil Toko'),
          ),
        ],
      ),
    );
  }

  Widget _receiptCard(BuildContext context) {
    final theme = Theme.of(context);
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Identitas Struk (opsional)',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(
            'Dipakai di struk bila nanti dicetak. Nomor HP boleh '
            'ditulis 08..., 628..., atau +628...',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('settings-store-phone'),
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
              labelText: 'Nomor HP toko (opsional)',
              hintText: '0812xxxxxxx',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('settings-receipt-footer'),
            controller: _footer,
            maxLength: kReceiptFooterMaxLength,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Catatan kaki struk (opsional)',
              hintText: 'Contoh: Terima kasih sudah berbelanja.',
              border: OutlineInputBorder(),
            ),
          ),
          FilledButton.icon(
            key: const Key('settings-save-receipt'),
            onPressed: _controller.busy ? null : _saveReceipt,
            icon: const Icon(Icons.save),
            label: const Text('Simpan Identitas Struk'),
          ),
        ],
      ),
    );
  }

  /// Batas sesi perangkat `C&W`; nilai ini ikut ke undangan pairing baru.
  Widget _cwDeviceCard(BuildContext context) {
    final theme = Theme.of(context);
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Perangkat Kasir/Gudang', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            'Batas sesi dipakai aplikasi Kasir/Gudang setelah petugas masuk. '
            'Nilai ini dibawa undangan pairing berikutnya; perangkat yang sudah '
            'terpasang memakai nilai saat dipasangkan.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('settings-cw-session'),
            controller: _cwSession,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Batas sesi (menit)',
              hintText: '1-720',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('settings-save-cw-session'),
            onPressed: _controller.busy ? null : _saveCwSession,
            icon: const Icon(Icons.timer),
            label: const Text('Simpan Batas Sesi'),
          ),
        ],
      ),
    );
  }

  Widget _securityCard(BuildContext context) {
    final theme = Theme.of(context);
    final pinStatus = _controller.pinStatus;
    final role = widget.session.activeStaffRole;
    final canChangePassword =
        role?.can(Capability.changeStorePassword) ?? false;
    final canChangeOwnPin = role?.can(Capability.changeOwnPin) ?? false;
    final pinTitle = canChangePassword ? 'PIN Admin' : 'PIN Saya';
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            canChangePassword ? 'Keamanan Admin' : 'Keamanan',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          if (canChangePassword) ...[
            OutlinedButton.icon(
              key: const Key('settings-change-password'),
              onPressed: _controller.busy ? null : _changePassword,
              icon: const Icon(Icons.password),
              label: const Text('Ganti Kata Sandi Admin'),
            ),
            const Divider(height: 24),
          ],
          if (canChangeOwnPin) ...[
            Text(pinTitle, style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              pinStatus == null
                  ? 'Status PIN belum dibaca.'
                  : _pinStatusText(pinStatus),
              key: const Key('settings-pin-status'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: _controller.isPinLocked ? theme.colorScheme.error : null,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              pinStatus?.hasPin == false
                  ? 'Atur PIN 4-6 angka'
                  : 'PIN baru 4-6 angka',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            PinDotField(
              key: const Key('settings-pin'),
              controller: _pin,
              fieldKey: const Key('settings-pin-field'),
              status: _pinStatus,
              enabled: !_controller.busy,
              onSubmitted: (_) => _savePin(),
            ),
            const SizedBox(height: 4),
            FilledButton.icon(
              key: const Key('settings-save-pin'),
              onPressed: _controller.busy ? null : _savePin,
              icon: const Icon(Icons.pin),
              label: Text(
                pinStatus?.hasPin == false
                    ? (canChangePassword ? 'Atur PIN Admin' : 'Atur PIN Saya')
                    : 'Simpan PIN Baru',
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('settings-unlock-pin'),
              onPressed:
                  _controller.busy ||
                      pinStatus == null ||
                      (pinStatus.failedAttempts == 0 &&
                          !_controller.isPinLocked)
                  ? null
                  : _unlockPin,
              icon: const Icon(Icons.lock_open),
              label: const Text('Buka Kunci PIN'),
            ),
            const SizedBox(height: 6),
            Text(
              'Buka Kunci PIN hanya mereset jumlah percobaan gagal '
              'dan waktu kunci. PIN tetap sama. Hanya lakukan setelah '
              'Anda yakin perangkat aman.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }

  Widget _staffCard(BuildContext context) {
    final theme = Theme.of(context);
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Kelola Staf', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            'Tambah staf, ubah nama/peran, atur ulang PIN, buka kunci PIN, '
            'dan aktif/nonaktifkan staf.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const Key('settings-manage-staff'),
            onPressed: _openManageStaff,
            icon: const Icon(Icons.manage_accounts_outlined),
            label: const Text('Buka Kelola Staf'),
          ),
        ],
      ),
    );
  }

  Widget _fastUnlockCard(BuildContext context) {
    final theme = Theme.of(context);
    final status = _vaultStatus;
    final supported = status?.supported ?? false;
    final optedIn = supported && (status?.optedIn ?? false);
    final unavailableCode = status == null || status.supported
        ? null
        : _shownUnavailableCode(status.unavailableCode);
    final statusText = status == null
        ? 'Status Buka Cepat belum dibaca.'
        : !status.supported
        ? unavailableCode == null
              ? 'Hanya tersedia di Android. Perangkat ini tetap memakai kata '
                    'sandi admin.'
              : _fastUnlockUnavailableHint(unavailableCode)
        : !status.optedIn
        ? 'Mati. Aktifkan untuk masuk dengan biometrik atau kunci layar.'
        : !status.hasEntry || status.entryInvalid
        ? 'Aktif. Kunci harian akan disimpan setelah masuk dengan kata sandi '
              'admin.'
        : 'Aktif. Kunci harian tersimpan di perangkat ini saja.';
    final canToggle =
        status != null &&
        supported &&
        !_vaultBusy &&
        widget.onSetDeviceVaultEnabled != null;
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Buka Cepat', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            statusText,
            key: const Key('settings-fast-unlock-status'),
            style: theme.textTheme.bodyMedium,
          ),
          if (unavailableCode != null) ...[
            const SizedBox(height: 4),
            Text(
              'Kode: $unavailableCode',
              key: const Key('settings-fast-unlock-code'),
              style: theme.textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 8),
          SwitchListTile(
            key: const Key('settings-fast-unlock-toggle'),
            contentPadding: EdgeInsets.zero,
            value: optedIn,
            onChanged: canToggle ? _setFastUnlock : null,
            title: const Text('Buka Cepat (biometrik)'),
            subtitle: const Text(
              'Masuk tanpa mengetik kata sandi admin. Mematikan pilihan ini '
              'langsung menghapus kunci harian dari perangkat.',
            ),
            secondary: const Icon(Icons.fingerprint),
          ),
          const SizedBox(height: 8),
          Text(
            kFastUnlockLimitationText,
            key: const Key('settings-fast-unlock-limitation'),
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _diagnosticsCard(BuildContext context) {
    final theme = Theme.of(context);
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Diagnostik', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            'Berkas ini hanya berisi kode peristiwa, versi skema, '
            'sistem operasi, dan durasi. Tanpa nama toko, produk, '
            'transaksi, kata sandi, PIN, atau kunci.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 6),
          Text(
            'Setelah ekspor, path lengkap berkas ditampilkan di '
            'bawah. Salin path itu bila perlu dikirim ke dukungan.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const Key('settings-export-diagnostics'),
            onPressed: _controller.busy ? null : _exportDiagnostics,
            icon: const Icon(Icons.bug_report),
            label: const Text('Ekspor Diagnostik'),
          ),
          if (_controller.exportPath != null) ...[
            const SizedBox(height: 10),
            Text(
              'Path lengkap berkas ekspor:',
              style: theme.textTheme.bodySmall,
            ),
            SelectableText(
              _controller.exportPath!,
              key: const Key('settings-export-path'),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('settings-copy-export-path'),
              onPressed: _copyExportPath,
              icon: const Icon(Icons.copy),
              label: const Text('Salin path'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _systemInfoCard(BuildContext context) {
    final theme = Theme.of(context);
    final profile = _controller.profile;
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Info Sistem', style: theme.textTheme.titleMedium),
          const SizedBox(height: 10),
          _InfoRow(label: 'Folder data', value: _controller.dataDirectoryPath),
          _InfoRow(
            label: 'Folder cadangan',
            value: _controller.backupDirectoryPath,
          ),
          _InfoRow(
            label: 'Versi skema data',
            value: '${_controller.schemaVersion}',
          ),
          _InfoRow(
            key: const Key('settings-app-version'),
            label: 'Versi aplikasi',
            value: widget.appVersion,
          ),
          const SizedBox(height: 8),
          Text('ID perangkat', style: theme.textTheme.bodySmall),
          Text(
            profile?.deviceId ?? 'Belum terbaca',
            key: const Key('settings-device-id'),
          ),
          const SizedBox(height: 6),
          Text(
            'ID ini tetap sama untuk perangkat ini dan dipakai untuk '
            'diagnostik. Bukan kunci rahasia.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  /// Kartu ringan tanpa bayangan: garis tepi tipis + `RepaintBoundary`.
  Widget _card(BuildContext context, Widget child) {
    final theme = Theme.of(context);
    return RepaintBoundary(
      child: Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: theme.colorScheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      ),
    );
  }

  String _pinStatusText(StaffPinStatus status) {
    final parts = <String>[
      status.hasPin ? 'PIN sudah diatur.' : 'PIN belum diatur.',
      'Percobaan gagal: ${status.failedAttempts}.',
    ];
    final lockedUntil = status.lockedUntil;
    if (_controller.isPinLocked && lockedUntil != null) {
      parts.add(
        'Terkunci sampai ${lockedUntil.toLocal().toString().substring(0, 16)}.',
      );
    } else {
      parts.add('Tidak terkunci.');
    }
    return parts.join(' ');
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.bodySmall),
          Text(value),
        ],
      ),
    );
  }
}

class _AdminPasswordDialog extends StatefulWidget {
  const _AdminPasswordDialog({required this.onChange});

  final Future<void> Function(String oldPassword, String newPassword) onChange;

  @override
  State<_AdminPasswordDialog> createState() => _AdminPasswordDialogState();
}

class _AdminPasswordDialogState extends State<_AdminPasswordDialog> {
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
    FocusScope.of(context).unfocus();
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
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = _safeMessage(error);
      });
    }
  }

  String _safeMessage(Object error) {
    if (error is SettingsException) {
      return error.message;
    }
    if (error is BootstrapException) {
      return error.message;
    }
    return 'Kata sandi gagal diganti. Coba lagi.';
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
                fieldKey: const Key('settings-old-password'),
                labelText: 'Kata sandi lama',
                enabled: !_busy,
              ),
              const SizedBox(height: 12),
              PasswordField(
                controller: _newPassword,
                fieldKey: const Key('settings-new-password'),
                labelText: 'Kata sandi baru',
                enabled: !_busy,
              ),
              const SizedBox(height: 12),
              PasswordField(
                controller: _confirmPassword,
                fieldKey: const Key('settings-confirm-password'),
                labelText: 'Ulangi kata sandi baru',
                enabled: !_busy,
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
          key: const Key('settings-password-submit'),
          onPressed: _busy ? null : _submit,
          child: const Text('Simpan'),
        ),
      ],
    );
  }
}

/// Dialog konfirmasi kata sandi admin untuk menyalakan/mematikan Buka Cepat.
///
/// Hasil `showDialog`:
/// * `true`  - kata sandi benar dan operasi domain selesai;
/// * `false` - prompt biometrik/kunci layar dibatalkan pengguna (state lama
///   tidak diubah);
/// * `null`  - dialog ditutup tanpa memproses apa pun.
class _FastUnlockPasswordDialog extends StatefulWidget {
  const _FastUnlockPasswordDialog({
    required this.enabled,
    required this.onConfirm,
  });

  final bool enabled;
  final Future<void> Function(String password) onConfirm;

  @override
  State<_FastUnlockPasswordDialog> createState() =>
      _FastUnlockPasswordDialogState();
}

class _FastUnlockPasswordDialogState extends State<_FastUnlockPasswordDialog> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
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
    });
    try {
      await widget.onConfirm(_password.text);
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(true);
    } on FastUnlockCancelledException {
      if (!mounted) {
        return;
      }
      // Prompt OS dibatalkan: tutup dengan tenang, state lama tetap utuh.
      Navigator.of(context).pop(false);
    } on BootstrapException catch (error) {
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
        _error = 'Kata sandi gagal diverifikasi. Coba lagi.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('settings-fast-unlock-password-dialog'),
      title: Text(
        widget.enabled ? 'Aktifkan Buka Cepat' : 'Matikan Buka Cepat',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.enabled
                ? 'Masukkan kata sandi admin untuk mengaktifkan Buka Cepat. '
                      'Kunci harian akan disimpan di perangkat ini.'
                : 'Masukkan kata sandi admin untuk mematikan Buka Cepat. Kunci '
                      'harian di perangkat ini akan dihapus.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          PasswordField(
            controller: _password,
            fieldKey: const Key('settings-fast-unlock-password'),
            labelText: 'Kata sandi admin',
            enabled: !_busy,
            onSubmitted: (_) => _submit(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              key: const Key('settings-fast-unlock-password-error'),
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
              kVerifyPasswordText,
              key: const Key('settings-fast-unlock-password-loading'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          key: const Key('settings-fast-unlock-password-cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('settings-fast-unlock-password-submit'),
          onPressed: _busy ? null : _submit,
          child: Text(widget.enabled ? 'Aktifkan' : 'Matikan'),
        ),
      ],
    );
  }
}

/// Dialog konfirmasi kata sandi admin saat mengganti PIN.
///
/// Hasil `showDialog`:
/// * `true`  - kata sandi benar dan PIN baru sudah disimpan;
/// * `null`  - dialog ditutup tanpa memproses apa pun (PIN lama tetap).
class _PinPasswordDialog extends StatefulWidget {
  const _PinPasswordDialog({required this.onChange});

  /// Dipanggil dengan kata sandi dan pelapor tahap untuk teks loading.
  final Future<void> Function(
    String password,
    void Function(AdminPinSaveStage stage) onStage,
  )
  onChange;

  @override
  State<_PinPasswordDialog> createState() => _PinPasswordDialogState();
}

class _PinPasswordDialogState extends State<_PinPasswordDialog> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;
  AdminPinSaveStage _stage = AdminPinSaveStage.verifyingPassword;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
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
      _stage = AdminPinSaveStage.verifyingPassword;
    });
    try {
      await widget.onChange(_password.text, (stage) {
        if (mounted && stage != _stage) {
          setState(() => _stage = stage);
        }
      });
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(true);
    } on SettingsException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _stage = AdminPinSaveStage.verifyingPassword;
        _error = error.message;
      });
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _stage = AdminPinSaveStage.verifyingPassword;
        _error = 'Kata sandi gagal diverifikasi. Coba lagi.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('settings-pin-password-dialog'),
      title: const Text('Simpan PIN Baru'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Masukkan kata sandi admin untuk mengganti PIN. Kata sandi '
            'diverifikasi lebih dulu, baru PIN baru disimpan.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          PasswordField(
            controller: _password,
            fieldKey: const Key('settings-pin-password'),
            labelText: 'Kata sandi admin',
            enabled: !_busy,
            onSubmitted: (_) => _submit(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              key: const Key('settings-pin-password-error'),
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
              _stage == AdminPinSaveStage.verifyingPassword
                  ? kVerifyPasswordText
                  : kSavePinText,
              key: const Key('settings-pin-password-loading'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          key: const Key('settings-pin-password-cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('settings-pin-password-submit'),
          onPressed: _busy ? null : _submit,
          child: const Text('Simpan'),
        ),
      ],
    );
  }
}
