/// Layar Pengaturan: profil toko, identitas struk, keamanan, diagnostik.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/utils/clock.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/diagnostic_log_service.dart';
import '../../domain/services/staff_pin_service.dart';
import '../../domain/services/store_settings_service.dart';
import '../setup/setup_screen.dart';
import 'settings_controller.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.session,
    required this.paths,
    this.controller,
    this.service,
    this.diagnostics,
    this.clock,
    this.appVersion = '1.0.0',
  });

  final AppSession session;
  final AppDataPaths paths;
  final SettingsController? controller;
  final StoreSettingsService? service;
  final DiagnosticLogService? diagnostics;
  final Clock? clock;
  final String appVersion;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final SettingsController _controller;
  late final bool _ownsController;
  final _storeName = TextEditingController();
  final _phone = TextEditingController();
  final _footer = TextEditingController();
  final _pin = TextEditingController();
  String _timezone = kDefaultStoreTimezone;
  bool _initialized = false;
  bool _showPin = false;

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
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    if (_ownsController) {
      _controller.dispose();
    }
    _storeName.dispose();
    _phone.dispose();
    _footer.dispose();
    _pin.dispose();
    super.dispose();
  }

  void _onChanged() {
    final profile = _controller.profile;
    if (profile != null && !_initialized) {
      _initialized = true;
      _storeName.text = profile.storeName;
      _phone.text = profile.storePhone;
      _footer.text = profile.receiptFooter;
      _timezone = profile.storeTimezone;
    }
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _saveStore() async {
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
    final value = _pin.text.trim();
    if (!RegExp(r'^[0-9]{4,6}$').hasMatch(value)) {
      _controller.clearMessages();
      _showSnack('PIN admin harus 4-6 angka.', error: true);
      return;
    }
    final saved = await _controller.saveAdminPin(value);
    if (!mounted) {
      return;
    }
    if (saved) {
      _pin.clear();
      _showSnack('PIN admin sudah disimpan.');
    }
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

  Future<void> _changePassword() async {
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
    final theme = Theme.of(context);
    final profile = _controller.profile;
    final pinStatus = _controller.pinStatus;
    return Scaffold(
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
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_controller.busy) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 4),
              Text(
                'Sedang menyimpan... jangan tutup aplikasi.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
            ],
            if (_controller.error != null) ...[
              Card(
                color: theme.colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(_controller.error!),
                ),
              ),
              const SizedBox(height: 12),
            ],
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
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
                      initialValue: kTimezoneChoices.containsKey(_timezone)
                          ? _timezone
                          : kDefaultStoreTimezone,
                      decoration: const InputDecoration(
                        labelText: 'Zona waktu toko',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        for (final entry in kTimezoneChoices.entries)
                          DropdownMenuItem(
                            value: entry.key,
                            child: Text(entry.value),
                          ),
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
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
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
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Keamanan Admin', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const Key('settings-change-password'),
                      onPressed: _controller.busy ? null : _changePassword,
                      icon: const Icon(Icons.password),
                      label: const Text('Ganti Kata Sandi Admin'),
                    ),
                    const Divider(height: 24),
                    Text('PIN Admin', style: theme.textTheme.titleSmall),
                    const SizedBox(height: 4),
                    Text(
                      pinStatus == null
                          ? 'Status PIN belum dibaca.'
                          : _pinStatusText(pinStatus),
                      key: const Key('settings-pin-status'),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: _controller.isPinLocked
                            ? theme.colorScheme.error
                            : null,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('settings-pin'),
                      controller: _pin,
                      obscureText: !_showPin,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: InputDecoration(
                        labelText: pinStatus?.hasPin == false
                            ? 'Atur PIN (4-6 angka)'
                            : 'PIN baru (4-6 angka)',
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          tooltip: _showPin
                              ? 'Sembunyikan PIN'
                              : 'Tampilkan PIN',
                          onPressed: () => setState(() => _showPin = !_showPin),
                          icon: Icon(
                            _showPin ? Icons.visibility_off : Icons.visibility,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    FilledButton.icon(
                      key: const Key('settings-save-pin'),
                      onPressed: _controller.busy ? null : _savePin,
                      icon: const Icon(Icons.pin),
                      label: Text(
                        pinStatus?.hasPin == false
                            ? 'Atur PIN Admin'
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
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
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
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      key: const Key('settings-export-diagnostics'),
                      onPressed: _controller.busy ? null : _exportDiagnostics,
                      icon: const Icon(Icons.bug_report),
                      label: const Text('Ekspor Diagnostik'),
                    ),
                    if (_controller.exportPath != null) ...[
                      const SizedBox(height: 8),
                      SelectableText(
                        'Tersimpan: ${_controller.exportPath}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Info Sistem', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 10),
                    _InfoRow(
                      label: 'Folder data',
                      value: _controller.dataDirectoryPath,
                    ),
                    _InfoRow(
                      label: 'Folder cadangan',
                      value: _controller.backupDirectoryPath,
                    ),
                    _InfoRow(
                      label: 'Versi skema data',
                      value: '${_controller.schemaVersion}',
                    ),
                    _InfoRow(label: 'Versi aplikasi', value: widget.appVersion),
                    const SizedBox(height: 8),
                    Text('ID perangkat', style: theme.textTheme.bodySmall),
                    SelectableText(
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
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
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
  const _InfoRow({required this.label, required this.value});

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
          SelectableText(value),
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
              TextField(
                key: const Key('settings-old-password'),
                controller: _oldPassword,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Kata sandi lama',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('settings-new-password'),
                controller: _newPassword,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Kata sandi baru',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('settings-confirm-password'),
                controller: _confirmPassword,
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
              if (_busy) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
                const SizedBox(height: 6),
                Text(
                  'Sedang mengganti kata sandi... bisa 15 detik. Jangan tutup.',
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
