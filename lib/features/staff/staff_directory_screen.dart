/// Layar Kelola Staf: daftar staf, tambah, ubah nama/peran, reset PIN,
/// buka kunci PIN, serta aktif/nonaktif (khusus Pemilik).
///
/// Layar ini tidak pernah menampilkan hash, salt, atau PIN mentah. Semua
/// operasi tulis tetap dijaga kapabilitas di `StaffDirectoryService`, sehingga
/// peran lain ditolak walaupun layar dibuka lewat jalur lain.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/crypto/pin_service.dart';
import '../../core/utils/clock.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/domain_errors.dart';
import '../../domain/services/staff_directory_service.dart';
import '../../domain/services/staff_roles.dart';
import '../common/pin_dot_field.dart';

class StaffDirectoryScreen extends StatefulWidget {
  const StaffDirectoryScreen({
    super.key,
    required this.session,
    this.service,
    this.clock,
  });

  final AppSession session;

  /// Direktori staf; bawaan memakai sesi ini.
  final StaffDirectoryService? service;

  /// Jam untuk menghitung status kunci PIN di UI.
  final Clock? clock;

  @override
  State<StaffDirectoryScreen> createState() => _StaffDirectoryScreenState();
}

class _StaffDirectoryScreenState extends State<StaffDirectoryScreen> {
  late final StaffDirectoryService _service;
  late final Clock _clock;
  List<StaffSummary> _staff = const <StaffSummary>[];
  bool _loading = true;
  String? _error;

  StaffRole? get _role => widget.session.activeStaffRole;

  bool get _canManage => _role?.can(Capability.manageStaff) ?? false;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? StaffDirectoryService(session: widget.session);
    _clock = widget.clock ?? Clock();
    _reload();
  }

  void _reload() {
    if (!_canManage) {
      setState(() {
        _loading = false;
        _staff = const <StaffSummary>[];
      });
      return;
    }
    try {
      final list = _service.listStaff();
      setState(() {
        _staff = list;
        _error = null;
        _loading = false;
      });
    } on Object catch (error) {
      setState(() {
        _loading = false;
        _error = error is DomainException
            ? error.message
            : 'Daftar staf tidak dapat dibaca. Coba lagi.';
      });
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

  Future<void> _addStaff() async {
    if (!_canManage || _loading) return;
    final created = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _StaffFormDialog(service: _service),
    );
    if (!mounted || created != true) return;
    _reload();
    _showSnack('Staf baru sudah ditambahkan.');
  }

  Future<void> _editStaff(StaffSummary staff) async {
    final updated = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _StaffFormDialog(service: _service, staff: staff),
    );
    if (!mounted || updated != true) return;
    _reload();
    _showSnack('Data staf ${staff.name} sudah diperbarui.');
  }

  Future<void> _resetPin(StaffSummary staff) async {
    final reset = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) =>
          _StaffPinResetDialog(service: _service, staff: staff),
    );
    if (!mounted || reset != true) return;
    _reload();
    _showSnack('PIN ${staff.name} sudah direset.');
  }

  Future<void> _unlockPin(StaffSummary staff) async {
    try {
      await _service.unlockPin(staff.id);
      if (!mounted) return;
      _reload();
      _showSnack('Kunci PIN ${staff.name} sudah dibuka.');
    } on Object catch (error) {
      if (!mounted) return;
      _showSnack(_messageFor(error), error: true);
    }
  }

  Future<void> _toggleActive(StaffSummary staff) async {
    final activate = !staff.isActive;
    try {
      _service.setActive(staff.id, activate);
      if (!mounted) return;
      _reload();
      _showSnack(
        activate
            ? 'Staf ${staff.name} sudah diaktifkan.'
            : 'Staf ${staff.name} sudah dinonaktifkan.',
      );
    } on Object catch (error) {
      if (!mounted) return;
      _showSnack(_messageFor(error), error: true);
    }
  }

  Future<void> _deleteStaff(StaffSummary staff) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('staff-delete-dialog'),
        title: Text('Hapus ${staff.name}?'),
        content: const Text(
          'Staf ini hilang dari daftar dan tidak bisa dipakai untuk masuk. '
          'Transaksi, struk, dan audit lama tetap utuh dengan nama yang sama.',
        ),
        actions: [
          TextButton(
            key: const Key('staff-delete-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            key: const Key('staff-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      await _service.deleteStaff(staff.id);
      if (!mounted) return;
      _reload();
      _showSnack('Staf ${staff.name} sudah dihapus.');
    } on Object catch (error) {
      if (!mounted) return;
      _showSnack(_messageFor(error), error: true);
    }
  }

  String _messageFor(Object error) {
    if (error is DomainException) {
      return error.message;
    }
    return 'Data staf gagal diubah. Coba lagi.';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Kelola Staf'),
        actions: [
          IconButton(
            key: const Key('staff-refresh'),
            tooltip: 'Muat ulang',
            onPressed: _canManage && !_loading ? _reload : null,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(child: _buildBody(context)),
    );
  }

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);
    if (!_canManage) {
      return Center(
        key: const Key('staff-denied'),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Kelola Staf hanya untuk peran Pemilik.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge,
          ),
        ),
      );
    }
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Atur nama, peran, dan PIN staf. PIN hanya untuk otorisasi dan '
              'jejak audit, bukan kunci data toko.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('staff-add'),
              onPressed: _addStaff,
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('Tambah Staf'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                key: const Key('staff-list-error'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (_staff.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Belum ada staf. Tambahkan staf lebih dulu.'),
                ),
              )
            else
              for (final staff in _staff) ...[
                _StaffCard(
                  key: Key('staff-row-${staff.id}'),
                  staff: staff,
                  now: _clock.nowUtc(),
                  onEdit: () => _editStaff(staff),
                  onResetPin: () => _resetPin(staff),
                  onUnlockPin: () => _unlockPin(staff),
                  onToggleActive: () => _toggleActive(staff),
                  onDelete: widget.session.activeStaffId == staff.id
                      ? null
                      : () => _deleteStaff(staff),
                ),
                const SizedBox(height: 8),
              ],
          ],
        ),
      ),
    );
  }
}

class _StaffCard extends StatelessWidget {
  const _StaffCard({
    super.key,
    required this.staff,
    required this.now,
    required this.onEdit,
    required this.onResetPin,
    required this.onUnlockPin,
    required this.onToggleActive,
    required this.onDelete,
  });

  final StaffSummary staff;
  final DateTime now;
  final VoidCallback onEdit;
  final VoidCallback onResetPin;
  final VoidCallback onUnlockPin;
  final VoidCallback onToggleActive;

  /// `null` untuk staf yang sedang bertugas (tidak boleh menghapus dirinya).
  final VoidCallback? onDelete;

  String get _pinStatus {
    if (!staff.hasPin) {
      return 'PIN belum diatur';
    }
    if (staff.isLockedAt(now)) {
      final until = staff.lockedUntil?.toLocal();
      if (until == null) {
        return 'PIN terkunci';
      }
      final hour = until.hour.toString().padLeft(2, '0');
      final minute = until.minute.toString().padLeft(2, '0');
      return 'PIN terkunci sampai $hour:$minute';
    }
    if (staff.failedAttempts > 0) {
      return 'PIN sudah diatur • ${staff.failedAttempts} percobaan gagal';
    }
    return 'PIN sudah diatur';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final locked = staff.isLockedAt(now);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  child: Text(
                    staff.name.isEmpty ? '?' : staff.name.substring(0, 1),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(staff.name, style: theme.textTheme.titleMedium),
                      Text(staff.role.label, style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
                Chip(
                  label: Text(staff.isActive ? 'Aktif' : 'Nonaktif'),
                  backgroundColor: staff.isActive
                      ? theme.colorScheme.primaryContainer
                      : theme.colorScheme.surfaceContainerHighest,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _pinStatus,
              key: Key('staff-pin-status-${staff.id}'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: locked ? theme.colorScheme.error : null,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: Key('staff-edit-${staff.id}'),
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Ubah'),
                ),
                OutlinedButton.icon(
                  key: Key('staff-reset-pin-${staff.id}'),
                  onPressed: onResetPin,
                  icon: const Icon(Icons.pin_outlined),
                  label: const Text('Reset PIN'),
                ),
                OutlinedButton.icon(
                  key: Key('staff-unlock-${staff.id}'),
                  onPressed:
                      staff.hasPin && (locked || staff.failedAttempts > 0)
                      ? onUnlockPin
                      : null,
                  icon: const Icon(Icons.lock_open),
                  label: const Text('Buka Kunci'),
                ),
                OutlinedButton.icon(
                  key: Key('staff-toggle-active-${staff.id}'),
                  onPressed: onToggleActive,
                  icon: Icon(
                    staff.isActive
                        ? Icons.person_off_outlined
                        : Icons.person_outline,
                  ),
                  label: Text(staff.isActive ? 'Nonaktifkan' : 'Aktifkan'),
                ),
                OutlinedButton.icon(
                  key: Key('staff-delete-${staff.id}'),
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Hapus'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Dialog tambah/ubah staf. PIN hanya diminta saat menambah staf baru.
class _StaffFormDialog extends StatefulWidget {
  const _StaffFormDialog({required this.service, this.staff});

  final StaffDirectoryService service;
  final StaffSummary? staff;

  @override
  State<_StaffFormDialog> createState() => _StaffFormDialogState();
}

class _StaffFormDialogState extends State<_StaffFormDialog> {
  late final TextEditingController _name;
  late final TextEditingController _pin;
  late StaffRole _role;
  bool _busy = false;
  String? _error;
  PinDotFieldStatus _pinStatus = PinDotFieldStatus.idle;

  bool get _isEditing => widget.staff != null;

  @override
  void initState() {
    super.initState();
    final staff = widget.staff;
    _name = TextEditingController(text: staff?.name ?? '');
    _pin = TextEditingController();
    _role = staff?.role ?? StaffRole.cashier;
  }

  @override
  void dispose() {
    _name.dispose();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Nama staf wajib diisi.');
      return;
    }
    final pin = _pin.text.trim();
    if (!_isEditing && !const PinService().isValidPinFormat(pin)) {
      setState(() {
        _pinStatus = PinDotFieldStatus.error;
        _error = 'PIN staf harus 4-6 angka.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final staff = widget.staff;
      if (staff == null) {
        await widget.service.createStaff(name: name, role: _role, pin: pin);
      } else {
        if (name != staff.name) {
          widget.service.renameStaff(staff.id, name);
        }
        if (_role != staff.role) {
          widget.service.changeRole(staff.id, _role);
        }
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _pinStatus = _isEditing ? _pinStatus : PinDotFieldStatus.error;
        _error = error is DomainException
            ? error.message
            : 'Data staf gagal disimpan. Periksa isian lalu coba lagi.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('staff-form-dialog'),
      title: Text(_isEditing ? 'Ubah Staf' : 'Tambah Staf'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('staff-name'),
                controller: _name,
                enabled: !_busy,
                maxLength: 80,
                decoration: const InputDecoration(
                  labelText: 'Nama staf',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<StaffRole>(
                key: const Key('staff-role'),
                isExpanded: true,
                initialValue: _role,
                decoration: const InputDecoration(
                  labelText: 'Peran',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final role in StaffRole.values)
                    DropdownMenuItem(value: role, child: Text(role.label)),
                ],
                onChanged: _busy
                    ? null
                    : (value) {
                        if (value != null) {
                          setState(() => _role = value);
                        }
                      },
              ),
              if (!_isEditing) ...[
                const SizedBox(height: 12),
                Text('PIN awal 4-6 angka', style: theme.textTheme.bodySmall),
                PinDotField(
                  key: const Key('staff-pin'),
                  fieldKey: const Key('staff-pin-field'),
                  controller: _pin,
                  status: _pinStatus,
                  enabled: !_busy,
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  key: const Key('staff-form-error'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
              if (_busy) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('staff-cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('staff-save'),
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? 'Menyimpan...' : 'Simpan'),
        ),
      ],
    );
  }
}

class _StaffPinResetDialog extends StatefulWidget {
  const _StaffPinResetDialog({required this.service, required this.staff});

  final StaffDirectoryService service;
  final StaffSummary staff;

  @override
  State<_StaffPinResetDialog> createState() => _StaffPinResetDialogState();
}

class _StaffPinResetDialogState extends State<_StaffPinResetDialog> {
  final _pin = TextEditingController();
  bool _busy = false;
  String? _error;
  PinDotFieldStatus _pinStatus = PinDotFieldStatus.idle;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final pin = _pin.text.trim();
    if (!const PinService().isValidPinFormat(pin)) {
      setState(() {
        _pinStatus = PinDotFieldStatus.error;
        _error = 'PIN staf harus 4-6 angka.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.resetPin(widget.staff.id, pin);
      if (!mounted) return;
      setState(() => _pinStatus = PinDotFieldStatus.success);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _pinStatus = PinDotFieldStatus.error;
        _error = error is DomainException
            ? error.message
            : 'PIN staf gagal disimpan. Coba lagi.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('staff-pin-dialog'),
      title: Text('Reset PIN ${widget.staff.name}'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'PIN baru 4-6 angka. PIN lama langsung diganti dan kunci '
                'percobaan gagal dibuka.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              PinDotField(
                key: const Key('staff-reset-pin'),
                fieldKey: const Key('staff-reset-pin-field'),
                controller: _pin,
                status: _pinStatus,
                enabled: !_busy,
                autofocus: true,
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  key: const Key('staff-pin-error'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
              if (_busy) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('staff-pin-cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('staff-pin-save'),
          onPressed: _busy ? null : _submit,
          child: const Text('Simpan PIN'),
        ),
      ],
    );
  }
}
