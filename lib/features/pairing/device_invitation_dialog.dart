/// Dialog "Pasangkan perangkat baru" di Menu Audit `O&A` (ADR `0006` §2).
///
/// Hanya mengumpulkan isian; berkas `PSRPAIR1` dibuat `AuditService` dan
/// disimpan layar lewat [PairingFileIo]. Tidak ada kunci privat di aplikasi ini.
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/queries/audit_queries.dart';

/// Isian undangan pairing perangkat.
final class DeviceInvitationDraft {
  const DeviceInvitationDraft({
    required this.deviceCode,
    required this.allowedRole,
    required this.warehouseId,
    required this.deviceLabel,
  });

  final String deviceCode;
  final String allowedRole;
  final String warehouseId;
  final String? deviceLabel;
}

/// Dialog pembuatan undangan perangkat.
class DeviceInvitationDialog extends StatefulWidget {
  const DeviceInvitationDialog({super.key, required this.warehouses});

  final List<AuditWarehouseRow> warehouses;

  @override
  State<DeviceInvitationDialog> createState() => _DeviceInvitationDialogState();
}

class _DeviceInvitationDialogState extends State<DeviceInvitationDialog> {
  late final TextEditingController _codeController;
  late final TextEditingController _labelController;
  String _role = 'cashier';
  String? _warehouseId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _codeController = TextEditingController();
    _labelController = TextEditingController();
    if (widget.warehouses.isNotEmpty) {
      _warehouseId = widget.warehouses.first.id;
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    _labelController.dispose();
    super.dispose();
  }

  void _submit() {
    final code = _codeController.text.trim().toUpperCase();
    if (!RegExp(r'^[0-9A-Z]{4}$').hasMatch(code)) {
      setState(() => _error = 'Kode perangkat harus 4 huruf/angka.');
      return;
    }
    final warehouse = _warehouseId;
    if (warehouse == null) {
      setState(() => _error = 'Pilih gudang perangkat.');
      return;
    }
    final label = _labelController.text.trim();
    Navigator.of(context).pop(
      DeviceInvitationDraft(
        deviceCode: code,
        allowedRole: _role,
        warehouseId: warehouse,
        deviceLabel: label.isEmpty ? null : label,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Pasangkan Perangkat'),
      content: SizedBox(
        width: 420,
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
                  setState(() => _role = value);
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
