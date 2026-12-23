/// Dialog "Pasangkan perangkat baru" di Menu Audit `O&A` (ADR `0006` §2).
///
/// Hanya mengumpulkan isian; berkas `PSRPAIR1` dibuat `AuditService` dan
/// disimpan layar lewat [PairingFileIo]. Tidak ada kunci privat di aplikasi ini.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/crypto/pairing_envelope.dart';
import '../../domain/queries/audit_queries.dart';

/// Isian undangan pairing perangkat.
final class DeviceInvitationDraft {
  const DeviceInvitationDraft({
    required this.deviceCode,
    required this.allowedRole,
    required this.warehouseId,
    required this.staffId,
    required this.pairingPin,
    required this.deviceLabel,
  });

  final String deviceCode;
  final String allowedRole;
  final String warehouseId;

  /// Staf resmi Kelola Staf yang menjadi identitas perangkat.
  final String staffId;

  /// PIN sekali pakai untuk impor di perangkat `C&W`.
  final String pairingPin;
  final String? deviceLabel;
}

/// Dialog pembuatan undangan perangkat.
class DeviceInvitationDialog extends StatefulWidget {
  const DeviceInvitationDialog({
    super.key,
    required this.warehouses,
    required this.roleStaff,
    required this.sessionTimeoutMinutes,
  });

  final List<AuditWarehouseRow> warehouses;

  /// Staf Kelola Staf per peran perangkat (id + nama).
  final Map<String, List<PairingStaffMember>> roleStaff;

  /// Batas sesi `C&W` yang akan dibawa undangan (menit).
  final int sessionTimeoutMinutes;

  @override
  State<DeviceInvitationDialog> createState() => _DeviceInvitationDialogState();
}

class _DeviceInvitationDialogState extends State<DeviceInvitationDialog> {
  static final RegExp _pinPattern = RegExp(r'^[0-9]{4,6}$');

  late final TextEditingController _codeController;
  late final TextEditingController _labelController;
  late final TextEditingController _pinController;
  late final TextEditingController _pinConfirmController;
  String _role = 'cashier';
  String? _warehouseId;
  String? _staffId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _codeController = TextEditingController();
    _labelController = TextEditingController();
    _pinController = TextEditingController();
    _pinConfirmController = TextEditingController();
    if (widget.warehouses.isNotEmpty) {
      _warehouseId = widget.warehouses.first.id;
    }
    _staffId = _firstStaffId(_role);
  }

  String? _firstStaffId(String role) {
    final staff = widget.roleStaff[role] ?? const <PairingStaffMember>[];
    return staff.isEmpty ? null : staff.first.id;
  }

  @override
  void dispose() {
    _codeController.dispose();
    _labelController.dispose();
    _pinController.dispose();
    _pinConfirmController.dispose();
    super.dispose();
  }

  void _submit() {
    final code = _codeController.text.trim().toUpperCase();
    if (!RegExp(r'^[0-9A-Z]{4}$').hasMatch(code)) {
      setState(() => _error = 'Kode perangkat harus 4 huruf/angka.');
      return;
    }
    final staff = widget.roleStaff[_role] ?? const <PairingStaffMember>[];
    if (staff.isEmpty) {
      setState(
        () => _error =
            'Belum ada staf aktif untuk peran ini. Tambahkan dulu di '
            'Pengaturan > Kelola Staf.',
      );
      return;
    }
    final staffId = _staffId;
    if (staffId == null || !staff.any((member) => member.id == staffId)) {
      setState(() => _error = 'Pilih staf resmi untuk perangkat ini.');
      return;
    }
    final warehouse = _warehouseId;
    if (warehouse == null) {
      setState(() => _error = 'Pilih gudang perangkat.');
      return;
    }
    final pin = _pinController.text.trim();
    if (!_pinPattern.hasMatch(pin)) {
      setState(() => _error = 'PIN pairing harus 4-6 digit angka.');
      return;
    }
    if (pin != _pinConfirmController.text.trim()) {
      setState(() => _error = 'Ulangi PIN pairing dengan tepat.');
      return;
    }
    final label = _labelController.text.trim();
    Navigator.of(context).pop(
      DeviceInvitationDraft(
        deviceCode: code,
        allowedRole: _role,
        warehouseId: warehouse,
        staffId: staffId,
        pairingPin: pin,
        deviceLabel: label.isEmpty ? null : label,
      ),
    );
  }

  Widget _buildStaffPicker(BuildContext context) {
    final staff = widget.roleStaff[_role] ?? const <PairingStaffMember>[];
    if (staff.isEmpty) {
      return Text(
        'Belum ada staf aktif untuk peran ini. Tambahkan dulu di '
        'Pengaturan > Kelola Staf.',
        key: const Key('pairing-staff-empty'),
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          key: const Key('pairing-staff-list'),
          initialValue: _staffId,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Staf resmi perangkat',
          ),
          items: [
            for (final member in staff)
              DropdownMenuItem<String>(
                value: member.id,
                child: Text(member.name),
              ),
          ],
          onChanged: (value) {
            if (value != null) {
              setState(() => _staffId = value);
            }
          },
        ),
        const SizedBox(height: 4),
        Text(
          staff.length == 1
              ? 'Perangkat dipasangkan atas nama staf ini.'
              : 'Perangkat dipasangkan atas nama staf yang dipilih; '
                    '${staff.length - 1} staf lain tetap bisa ditambahkan '
                    'lewat ekspor ulang undangan.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Pasangkan Perangkat'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Undangan ini hanya berlaku untuk satu perangkat. Antar berkasnya '
              'ke aplikasi Kasir/Gudang, lalu impor berkas balasannya di sini.',
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('pairing-device-code'),
              controller: _codeController,
              maxLength: 4,
              decoration: const InputDecoration(
                labelText: 'Kode perangkat (4 huruf/angka)',
                hintText: 'mis. KSR2',
              ),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              key: const Key('pairing-device-role'),
              initialValue: _role,
              decoration: const InputDecoration(labelText: 'Peran perangkat'),
              items: const [
                DropdownMenuItem(value: 'cashier', child: Text('Kasir')),
                DropdownMenuItem(value: 'warehouse', child: Text('Gudang')),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() {
                    _role = value;
                    _staffId = _firstStaffId(value);
                  });
                }
              },
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              key: const Key('pairing-device-warehouse'),
              initialValue: _warehouseId,
              decoration: const InputDecoration(labelText: 'Gudang perangkat'),
              items: [
                for (final warehouse in widget.warehouses)
                  DropdownMenuItem(
                    value: warehouse.id,
                    child: Text(
                      warehouse.isDefault
                          ? '${warehouse.name} (baku)'
                          : warehouse.name,
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() => _warehouseId = value);
                }
              },
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('pairing-device-label'),
              controller: _labelController,
              decoration: const InputDecoration(
                labelText: 'Nama perangkat (opsional)',
                hintText: 'mis. HP Kasir Depan',
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Staf resmi Kelola Staf (${_role == 'warehouse' ? 'Gudang' : 'Kasir'})',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            _buildStaffPicker(context),
            const SizedBox(height: 12),
            const Text(
              'Buat PIN pairing sekali pakai. PIN ini dipakai perangkat untuk '
              'mengimpor undangan dan mengekspor balasan, dan harus BERBEDA '
              'dari PIN pribadi staf.',
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('pairing-device-pin'),
              controller: _pinController,
              keyboardType: TextInputType.number,
              maxLength: 6,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'PIN pairing (4-6 angka)',
              ),
            ),
            TextField(
              key: const Key('pairing-device-pin-confirm'),
              controller: _pinConfirmController,
              keyboardType: TextInputType.number,
              maxLength: 6,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Ulangi PIN pairing',
              ),
            ),
            Text(
              'Batas sesi perangkat: ${widget.sessionTimeoutMinutes} menit '
              '(ubah di Pengaturan).',
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                key: const Key('pairing-device-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('pairing-device-create'),
          onPressed: _submit,
          child: const Text('Buat undangan'),
        ),
      ],
    );
  }
}

/// Isian ekspor ulang undangan perangkat.
final class DeviceExportDraft {
  const DeviceExportDraft({required this.staffId, required this.pairingPin});

  final String staffId;
  final String pairingPin;
}

/// Dialog ekspor ulang undangan: pilih staf resmi + PIN pairing baru.
///
/// Dipakai untuk melanjutkan pairing yang balasannya hilang dan untuk
/// memperbarui roster/batas sesi perangkat yang sudah terpasang.
class DeviceExportDialog extends StatefulWidget {
  const DeviceExportDialog({
    super.key,
    required this.deviceCode,
    required this.allowedRole,
    required this.staff,
    required this.sessionTimeoutMinutes,
  });

  final String deviceCode;
  final String allowedRole;
  final List<PairingStaffMember> staff;
  final int sessionTimeoutMinutes;

  @override
  State<DeviceExportDialog> createState() => _DeviceExportDialogState();
}

class _DeviceExportDialogState extends State<DeviceExportDialog> {
  static final RegExp _pattern = RegExp(r'^[0-9]{4,6}$');

  late final TextEditingController _pinController;
  late final TextEditingController _confirmController;
  String? _staffId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _pinController = TextEditingController();
    _confirmController = TextEditingController();
    _staffId = widget.staff.isEmpty ? null : widget.staff.first.id;
  }

  @override
  void dispose() {
    _pinController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  void _submit() {
    if (widget.staff.isEmpty || _staffId == null) {
      setState(() => _error = 'Belum ada staf resmi aktif untuk peran ini.');
      return;
    }
    final pin = _pinController.text.trim();
    if (!_pattern.hasMatch(pin)) {
      setState(() => _error = 'PIN pairing harus 4-6 digit angka.');
      return;
    }
    if (pin != _confirmController.text.trim()) {
      setState(() => _error = 'Ulangi PIN pairing dengan tepat.');
      return;
    }
    Navigator.of(context).pop(
      DeviceExportDraft(staffId: _staffId!, pairingPin: pin),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Perbarui Undangan ${widget.deviceCode}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Ekspor ulang memakai identitas perangkat yang sama. Staf yang '
                'dipilih menjadi identitas undangan; staf lain yang sudah ada '
                'di perangkat tetap bisa menambahkan lewat undangan berikutnya.',
              ),
              const SizedBox(height: 12),
              if (widget.staff.isEmpty)
                Text(
                  'Belum ada staf aktif untuk peran ini.',
                  key: const Key('pairing-export-staff-empty'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                )
              else
                DropdownButtonFormField<String>(
                  key: const Key('pairing-export-staff'),
                  initialValue: _staffId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Staf resmi undangan',
                  ),
                  items: [
                    for (final member in widget.staff)
                      DropdownMenuItem<String>(
                        value: member.id,
                        child: Text(member.name),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => _staffId = value);
                    }
                  },
                ),
              const SizedBox(height: 8),
              Text(
                'Batas sesi yang dibawa: ${widget.sessionTimeoutMinutes} menit '
                '(ubah di Pengaturan atau Sinkronisasi Data).',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('pairing-export-pin'),
                controller: _pinController,
                keyboardType: TextInputType.number,
                maxLength: 6,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'PIN pairing baru (4-6 angka)',
                ),
              ),
              TextField(
                key: const Key('pairing-export-pin-confirm'),
                controller: _confirmController,
                keyboardType: TextInputType.number,
                maxLength: 6,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Ulangi PIN pairing',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  key: const Key('pairing-export-error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('pairing-export-submit'),
          onPressed: _submit,
          child: const Text('Ekspor'),
        ),
      ],
    );
  }
}
