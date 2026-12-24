/// Menu "Sinkronisasi Data" `O&A`: antar paket perangkat dan perbarui
/// undangan/batas sesi tanpa membuka Menu Audit lebih dulu.
///
/// Layar ini hanya memakai facade `lib/domain/services/`; semua SQL dan amplop
/// tetap di lapisan domain. Impor berkas pairing ditolak dengan pesan jelas
/// supaya tidak tertukar dengan paket transaksi `PSREV01`.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/crypto/pairing_envelope.dart';
import '../../core/crypto/sync_envelope.dart';
import '../../domain/queries/audit_queries.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/audit_service.dart';
import '../../domain/services/device_credential_guard.dart';
import '../../domain/services/domain_errors.dart';
import '../../domain/services/store_settings_service.dart';
import '../audit/audit_screen.dart';
import '../backup/backup_file_picker.dart';
import '../pairing/device_invitation_dialog.dart';
import '../pairing/pairing_file_io.dart';
import '../pairing/revoke_device_dialog.dart';

/// Pesan penolakan ukuran paket sync (ADR `0006` §3: maksimum 64 MiB).
const String kSyncScreenPacketTooLargeMessage =
    'Ukuran paket melebihi batas 64 MiB. Pilih berkas lain.';

class SyncScreen extends StatefulWidget {
  const SyncScreen({
    super.key,
    required this.session,
    required this.paths,
    this.service,
    this.packetPicker,
    this.pairingIo,
    this.credentialGuard,
    this.settingsService = const StoreSettingsService(),
  });

  final AppSession session;
  final AppDataPaths paths;
  final AuditService? service;
  final BackupFilePicker? packetPicker;
  final PairingFileIo? pairingIo;

  /// Konfirmasi kunci layar/biometrik Android; tes boleh memakai tiruan.
  final DeviceCredentialGuard? credentialGuard;
  final StoreSettingsService settingsService;

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  late final AuditService _service;
  late final DeviceCredentialGuard _guard;
  List<AuditDeviceRow> _devices = const [];
  int _sessionMinutes = 15;
  bool _busy = false;
  String? _error;
  String? _notice;
  SyncImportSummary? _lastImport;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? AuditService(session: widget.session);
    _guard = widget.credentialGuard ?? SecureStorageDeviceCredentialGuard();
    _load();
  }

  BackupFilePicker get _picker =>
      widget.packetPicker ??
      PlatformBackupFilePicker(
        maxBytes: kSyncMaxEnvelopeBytes,
        tooLargeMessage: kSyncScreenPacketTooLargeMessage,
      );

  PairingFileIo get _pairingIo => widget.pairingIo ?? PlatformPairingFileIo();

  void _load() {
    try {
      _devices = _service.devices();
      _sessionMinutes = _service.cwSessionTimeoutMinutes();
      _error = null;
    } on DomainException catch (error) {
      _error = error.message;
    } catch (_) {
      _error = 'Data sinkronisasi tidak dapat dibaca. Coba lagi.';
    }
  }

  void _reload() {
    setState(_load);
  }

  Future<void> _importPacket() async {
    if (_busy) {
      return;
    }
    StagedBackupFile? staged;
    try {
      staged = await _picker.pickBackupFile();
    } on BackupFilePickerException catch (error) {
      _showMessage(error.message);
      return;
    }
    if (staged == null) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
      _lastImport = null;
    });
    try {
      final bytes = await File(staged.path).readAsBytes();
      final result = await _service.importPacket(
        Uint8List.fromList(bytes),
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _lastImport = result;
        _notice =
            'Paket ${result.deviceCode} dibaca: ${result.staged} baru, '
            '${result.quarantined} karantina, ${result.duplicated} sudah ada.';
      });
    } on PairingFileImportException catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
        await _showPairingFileBlocked(error.message);
      }
    } on AuditServiceException catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
      }
    } on FileSystemException {
      if (mounted) {
        setState(() => _error = 'Berkas paket tidak dapat dibaca.');
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
      await staged.delete();
    }
  }

  Future<void> _importConfirmation() async {
    PickedPairingFile? picked;
    try {
      picked = await _pairingIo.pickPairingFile();
    } on PairingFileIoException catch (error) {
      _showMessage(error.message);
      return;
    }
    if (picked == null) {
      return;
    }
    try {
      final confirmation = await _service.importDeviceConfirmation(picked.bytes);
      if (!mounted) {
        return;
      }
      setState(() {
        _error = null;
        _notice = confirmation.alreadyPaired
            ? 'Perangkat ${confirmation.deviceCode} sudah punya kunci ini.'
            : 'Perangkat ${confirmation.deviceCode} berhasil dipasangkan.';
      });
      _reload();
    } on AuditServiceException catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
      }
    }
  }

  Future<void> _updateInvitation(AuditDeviceRow device) async {
    final List<PairingStaffMember> staff;
    final int sessionMinutes;
    try {
      staff = _service.pairingStaff(allowedRole: device.allowedRole);
      sessionMinutes = _service.cwSessionTimeoutMinutes();
    } on DomainException catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
      }
      return;
    }
    if (!mounted) {
      return;
    }
    final draft = await showDialog<DeviceExportDraft>(
      context: context,
      builder: (context) => DeviceExportDialog(
        deviceCode: device.deviceCode,
        allowedRole: device.allowedRole,
        staff: staff,
        sessionTimeoutMinutes: sessionMinutes,
      ),
    );
    if (draft == null) {
      return;
    }
    try {
      final invitation = await _service.exportDeviceInvitation(
        deviceId: device.id,
        pairingPin: draft.pairingPin,
        staffId: draft.staffId,
      );
      if (!mounted) {
        return;
      }
      final path = await _pairingIo.savePairingFile(
        suggestedName: 'posarus-undangan-${invitation.deviceCode}.pair',
        bytes: invitation.fileBytes,
      );
      if (path == null || !mounted) {
        return;
      }
      setState(() {
        _error = null;
        _notice =
            'Undangan ${invitation.deviceCode} diperbarui. Antar berkas itu ke '
            'aplikasi C&W lewat tombol Terima paket undangan.';
      });
      _reload();
    } on DomainException catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
      }
    } on PairingFileIoException catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
      }
    }
  }

  /// Memutuskan perangkat setelah kredensial perangkat terverifikasi.
  Future<void> _revokeDevice(AuditDeviceRow device) async {
    final useCredential = await _guard.isSupported();
    if (!mounted) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => RevokeDeviceDialog(
        deviceCode: device.deviceCode,
        roleLabel: device.allowedRole == 'warehouse' ? 'Gudang' : 'Kasir',
        paired: device.paired,
        useDeviceCredential: useCredential,
        credentialGuard: _guard,
        verifyPassword: (password) => AppBootstrap().verifyAdminPassword(
          paths: widget.paths,
          password: password,
        ),
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final revoked = _service.revokeDevice(device.id);
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _notice =
            'Perangkat ${revoked.deviceCode} diputuskan. Paket berikutnya masuk '
            'karantina "device_revoked"; riwayat tetap disimpan.';
      });
      _reload();
    } on DomainException catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error.message;
        });
      }
    }
  }

  Future<void> _editSessionLimit() async {
    final controller = TextEditingController(text: '$_sessionMinutes');
    final value = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Batas Sesi C&W'),
        content: TextField(
          key: const Key('sync-session-minutes'),
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Menit (1-720)',
            helperText: 'Dibawa undangan berikutnya ke perangkat.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            key: const Key('sync-session-save'),
            onPressed: () {
              final minutes = int.tryParse(controller.text.trim());
              if (minutes == null || minutes < 1 || minutes > 720) {
                return;
              }
              Navigator.of(context).pop(minutes);
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null) {
      return;
    }
    try {
      await widget.settingsService.updateCwSessionTimeout(
        session: widget.session,
        paths: widget.paths,
        minutes: value,
      );
      _reload();
      if (mounted) {
        setState(() {
          _error = null;
          _notice =
              'Batas sesi C&W disimpan: $value menit. Perbarui undangan '
              'perangkat agar nilai ini sampai ke C&W.';
        });
      }
    } on DomainException catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
      }
    }
  }

  Future<void> _openAudit() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AuditScreen(session: widget.session, paths: widget.paths),
      ),
    );
    if (mounted) {
      _reload();
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _showPairingFileBlocked(String message) async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('sync-pairing-file-dialog'),
        title: const Text('Berkas pairing tidak bisa dipakai untuk sync'),
        content: Text(message),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Mengerti'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sinkronisasi Data'),
        actions: [
          IconButton(
            tooltip: 'Muat ulang',
            onPressed: _busy ? null : _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Pertukaran data manual',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Undangan dan paket transaksi diantar lewat berkas. '
                          'Perubahan roster staf dan batas sesi sampai ke '
                          'perangkat lewat undangan terbaru.',
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              key: const Key('sync-import-packet'),
                              onPressed: _busy ? null : _importPacket,
                              icon: const Icon(Icons.upload_file, size: 18),
                              label: const Text('Impor paket transaksi'),
                            ),
                            OutlinedButton.icon(
                              key: const Key('sync-import-confirmation'),
                              onPressed: _busy ? null : _importConfirmation,
                              icon: const Icon(Icons.key, size: 18),
                              label: const Text('Impor balasan perangkat'),
                            ),
                            OutlinedButton.icon(
                              key: const Key('sync-open-audit'),
                              onPressed: _openAudit,
                              icon: const Icon(Icons.fact_check, size: 18),
                              label: const Text('Audit & Tutup Buku'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    key: const Key('sync-session-card'),
                    leading: const Icon(Icons.timer_outlined),
                    title: const Text('Batas sesi perangkat C&W'),
                    subtitle: Text(
                      '$_sessionMinutes menit. Perbarui undangan setelah '
                      'mengubah nilai ini.',
                    ),
                    trailing: TextButton(
                      key: const Key('sync-session-edit'),
                      onPressed: _busy ? null : _editSessionLimit,
                      child: const Text('Ubah'),
                    ),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Card(
                    color: theme.colorScheme.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        _error!,
                        key: const Key('sync-error'),
                        style: TextStyle(
                          color: theme.colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ),
                ],
                if (_notice != null) ...[
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        _notice!,
                        key: const Key('sync-notice'),
                      ),
                    ),
                  ),
                ],
                if (_lastImport != null) ...[
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        'Paket ${_lastImport!.deviceCode} '
                        '(${_lastImport!.allowedRole}) — '
                        '${_lastImport!.eventCount} peristiwa: '
                        '${_lastImport!.staged} baru, '
                        '${_lastImport!.quarantined} karantina, '
                        '${_lastImport!.duplicated} sudah pernah masuk.',
                        key: const Key('sync-last-import'),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Perangkat terdaftar',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Perbarui undangan untuk mengirim roster staf dan '
                          'batas sesi terbaru. Identitas perangkat tidak '
                          'berubah, jadi perangkat tetap terpasang.',
                        ),
                        const SizedBox(height: 8),
                        if (_devices.isEmpty)
                          const Text('Belum ada perangkat terdaftar.')
                        else
                          for (final device in _devices)
                            if (device.revokedAt == null)
                              ListTile(
                                key: Key('sync-device-${device.deviceCode}'),
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(
                                  device.paired
                                      ? Icons.verified_user
                                      : Icons.hourglass_empty,
                                ),
                                title: Text(_deviceTitle(device)),
                                subtitle: Text(
                                  device.paired
                                      ? 'Sudah pairing'
                                      : 'Menunggu balasan perangkat',
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    TextButton(
                                      key: Key(
                                        'sync-device-update-${device.deviceCode}',
                                      ),
                                      onPressed: _busy
                                          ? null
                                          : () => _updateInvitation(device),
                                      child: const Text('Perbarui'),
                                    ),
                                    TextButton(
                                      key: Key(
                                        'sync-device-revoke-${device.deviceCode}',
                                      ),
                                      onPressed: _busy
                                          ? null
                                          : () => _revokeDevice(device),
                                      child: Text(
                                        device.paired ? 'Putuskan' : 'Batalkan',
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            else
                              ListTile(
                                key: Key(
                                  'sync-device-revoked-${device.deviceCode}',
                                ),
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(
                                  Icons.link_off,
                                  color: theme.colorScheme.outline,
                                ),
                                title: Text(
                                  _deviceTitle(device),
                                  style: TextStyle(
                                    color: theme.colorScheme.outline,
                                  ),
                                ),
                                subtitle: Text(
                                  'Dicabut sejak ${device.revokedAt ?? '-'}. '
                                  'Riwayat tetap disimpan.',
                                ),
                              ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _deviceTitle(AuditDeviceRow device) {
  final role = device.allowedRole == 'warehouse' ? 'Gudang' : 'Kasir';
  final label = device.label == null ? '' : ' — ${device.label}';
  return '${device.deviceCode} • $role$label';
}
