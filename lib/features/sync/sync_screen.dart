/// Menu "Sinkronisasi Data" `O&A`: daftar sub-halaman, bukan satu layar gulir
/// panjang.
///
/// Sub-halaman: **Pertukaran Data Manual** (impor paket/balasan + pintasan
/// Audit), **Perangkat Terdaftar** (daftar + perbarui/putuskan), dan
/// **Pengaturan Sesi Perangkat** (batas sesi `C&W`, satu-satunya tempat).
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

/// Pemberitahu revisi agar sub-halaman ikut menyegar setelah aksi di layar ini.
class _Revision extends ChangeNotifier {
  void bump() => notifyListeners();
}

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
  final _rev = _Revision();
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

  @override
  void dispose() {
    _rev.dispose();
    super.dispose();
  }

  /// Setiap `setState` juga menyegarkan sub-halaman yang sedang terbuka.
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _rev.bump();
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
      final result = await _service.importPacket(Uint8List.fromList(bytes));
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
        // Hentikan indikator sibuk sebelum popup tampil supaya tidak ada
        // animasi latar yang terus berjalan selama dialog terbuka.
        setState(() {
          _error = error.message;
          _busy = false;
        });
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
      final confirmation = await _service.importDeviceConfirmation(
        picked.bytes,
      );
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
        suggestedName: AuditService.invitationFileName(invitation.deviceCode),
        bytes: invitation.fileBytes,
      );
      if (path == null || !mounted) {
        return;
      }
      setState(() {
        _error = null;
        _notice = 'Undangan ${invitation.deviceCode} diperbarui.';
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
        _notice = 'Perangkat ${revoked.deviceCode} diputuskan.';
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
    // Nilai dipegang variabel lokal; TextFormField mengurus pengendalinya
    // sendiri sehingga tidak ada pengendali yang dipakai setelah dibuang.
    var draft = '$_sessionMinutes';
    final value = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Batas Sesi C&W'),
        content: TextFormField(
          key: const Key('sync-session-minutes'),
          initialValue: draft,
          keyboardType: TextInputType.number,
          onChanged: (text) => draft = text,
          decoration: const InputDecoration(
            labelText: 'Menit (1-720)',
            border: OutlineInputBorder(),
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
              final minutes = int.tryParse(draft.trim());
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
          _notice = 'Batas sesi C&W disimpan: $value menit.';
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
        builder: (_) =>
            AuditScreen(session: widget.session, paths: widget.paths),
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

  Future<void> _openSection(_SyncSection section) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _SyncSectionPage(
          section: section,
          bodyBuilder: (context) => _sectionBody(context, section),
        ),
      ),
    );
  }

  /// Kartu navigasi ringkas: ikon, judul, dan status aktual.
  Widget _sectionCard({
    required Key key,
    required IconData icon,
    required String title,
    required String status,
    required VoidCallback onTap,
  }) {
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: ListTile(
        key: key,
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(status),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }

  Widget _notices(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_busy)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: LinearProgressIndicator(),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              color: theme.colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  _error!,
                  key: const Key('sync-error'),
                  style: TextStyle(color: theme.colorScheme.onErrorContainer),
                ),
              ),
            ),
          ),
        if (_notice != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_notice!, key: const Key('sync-notice')),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activeDevices = _devices.where((d) => d.revokedAt == null).length;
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
            child: ListenableBuilder(
              listenable: _rev,
              builder: (context, _) => ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _notices(theme),
                  _sectionCard(
                    key: const Key('sync-section-exchange'),
                    icon: Icons.swap_horiz,
                    title: 'Pertukaran Data Manual',
                    status: 'Impor paket transaksi & balasan perangkat',
                    onTap: () => _openSection(_SyncSection.exchange),
                  ),
                  _sectionCard(
                    key: const Key('sync-section-devices'),
                    icon: Icons.devices_other,
                    title: 'Perangkat Terdaftar',
                    status: activeDevices == 0
                        ? 'Belum ada perangkat'
                        : '$activeDevices perangkat',
                    onTap: () => _openSection(_SyncSection.devices),
                  ),
                  _sectionCard(
                    key: const Key('sync-section-session'),
                    icon: Icons.timer_outlined,
                    title: 'Pengaturan Sesi Perangkat',
                    status: 'Batas sesi C&W: $_sessionMinutes menit',
                    onTap: () => _openSection(_SyncSection.session),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionBody(BuildContext context, _SyncSection section) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _rev,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _notices(theme),
          switch (section) {
            _SyncSection.exchange => _exchangeBody(theme),
            _SyncSection.devices => _devicesBody(theme),
            _SyncSection.session => _sessionBody(theme),
          },
        ],
      ),
    );
  }

  Widget _exchangeBody(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
      ],
    );
  }

  Widget _devicesBody(ThemeData theme) {
    if (_devices.isEmpty) {
      return const Text('Belum ada perangkat terdaftar.');
    }
    return Card(
      child: Column(
        children: [
          for (final device in _devices)
            if (device.revokedAt == null)
              ListTile(
                key: Key('sync-device-${device.deviceCode}'),
                leading: Icon(
                  device.paired ? Icons.verified_user : Icons.hourglass_empty,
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
                      key: Key('sync-device-update-${device.deviceCode}'),
                      onPressed: _busy ? null : () => _updateInvitation(device),
                      child: const Text('Perbarui'),
                    ),
                    TextButton(
                      key: Key('sync-device-revoke-${device.deviceCode}'),
                      onPressed: _busy ? null : () => _revokeDevice(device),
                      child: Text(device.paired ? 'Putuskan' : 'Batalkan'),
                    ),
                  ],
                ),
              )
            else
              ListTile(
                key: Key('sync-device-revoked-${device.deviceCode}'),
                leading: Icon(Icons.link_off, color: theme.colorScheme.outline),
                title: Text(
                  _deviceTitle(device),
                  style: TextStyle(color: theme.colorScheme.outline),
                ),
                subtitle: Text('Dicabut sejak ${device.revokedAt ?? '-'}'),
              ),
        ],
      ),
    );
  }

  Widget _sessionBody(ThemeData theme) {
    return Card(
      child: ListTile(
        key: const Key('sync-session-card'),
        leading: const Icon(Icons.timer_outlined),
        title: const Text('Batas sesi perangkat C&W'),
        subtitle: Text('$_sessionMinutes menit'),
        trailing: TextButton(
          key: const Key('sync-session-edit'),
          onPressed: _busy ? null : _editSessionLimit,
          child: const Text('Ubah'),
        ),
      ),
    );
  }
}

enum _SyncSection { exchange, devices, session }

/// Kerangka sub-halaman: judul + isi dari layar induk.
class _SyncSectionPage extends StatelessWidget {
  const _SyncSectionPage({required this.section, required this.bodyBuilder});

  final _SyncSection section;
  final WidgetBuilder bodyBuilder;

  @override
  Widget build(BuildContext context) {
    final title = switch (section) {
      _SyncSection.exchange => 'Pertukaran Data Manual',
      _SyncSection.devices => 'Perangkat Terdaftar',
      _SyncSection.session => 'Pengaturan Sesi Perangkat',
    };
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Builder(builder: bodyBuilder),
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
