/// Layar Menu Audit `O&A`: impor paket perangkat, keputusan admin, Tutup Buku.
///
/// Layar ini hanya membaca DB Utama lewat `lib/domain/queries/` + `AuditService`;
/// tidak ada SQL di `lib/features/` dan tidak ada angka modal/persediaan yang
/// ditampilkan (ADR `0006` §4-§6).
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/crypto/pairing_envelope.dart';
import '../../core/crypto/sync_envelope.dart';
import '../../domain/queries/audit_queries.dart';
import '../../domain/queries/product_queries.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/audit_service.dart';
import '../../domain/services/device_credential_guard.dart';
import '../../domain/services/domain_errors.dart';
import '../backup/backup_file_picker.dart';
import '../pairing/device_invitation_dialog.dart';
import '../pairing/delete_device_dialog.dart';
import '../pairing/pairing_file_io.dart';
import '../pairing/revoke_device_dialog.dart';
import '../products/money_format.dart';
import 'audit_controller.dart';

/// Pesan penolakan ukuran paket sync (ADR `0006` §3: maksimum 64 MiB).
const String kSyncPacketTooLargeMessage =
    'Ukuran paket melebihi batas 64 MiB. Pilih berkas lain.';

/// Pilihan kirim katalog: satu hari kerja `applied` atau katalog terkini.
///
/// Katalog terkini dipakai perangkat baru yang belum punya transaksi, jadi
/// belum ada hari kerja `applied` yang bisa dipilih.
final class _CatalogTarget {
  const _CatalogTarget.day(this.day);

  const _CatalogTarget.bootstrap() : day = null;

  final CatalogReturnDaySummary? day;

  bool get bootstrap => day == null;
}

class AuditScreen extends StatefulWidget {
  const AuditScreen({
    super.key,
    required this.session,
    this.paths,
    this.service,
    this.controller,
    this.packetPicker,
    this.pairingIo,
    this.credentialGuard,
  });

  final AppSession session;

  /// Lokasi berkas kunci untuk verifikasi kata sandi admin (Windows).
  final AppDataPaths? paths;

  final AuditService? service;
  final AuditController? controller;
  final BackupFilePicker? packetPicker;
  final PairingFileIo? pairingIo;

  /// Konfirmasi kunci layar/biometrik Android; tes boleh memakai tiruan.
  final DeviceCredentialGuard? credentialGuard;

  @override
  State<AuditScreen> createState() => _AuditScreenState();
}

class _AuditScreenState extends State<AuditScreen> {
  late final AuditService _service;
  late final AuditController _controller;
  late final DeviceCredentialGuard _guard;
  bool _ownsController = false;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? AuditService(session: widget.session);
    _guard = widget.credentialGuard ?? SecureStorageDeviceCredentialGuard();
    if (widget.controller != null) {
      _controller = widget.controller!;
    } else {
      _controller = AuditController(service: _service);
      _ownsController = true;
    }
    _controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  BackupFilePicker get _picker =>
      widget.packetPicker ??
      PlatformBackupFilePicker(
        maxBytes: kSyncMaxEnvelopeBytes,
        tooLargeMessage: kSyncPacketTooLargeMessage,
      );

  PairingFileIo get _pairingIo => widget.pairingIo ?? PlatformPairingFileIo();

  /// Membuat undangan perangkat lalu menyimpan berkas `PSRPAIR1`.
  Future<void> _pairNewDevice() async {
    final warehouses = _controller.warehouses();
    if (warehouses.isEmpty) {
      _showMessage('Belum ada gudang aktif untuk perangkat.');
      return;
    }
    final Map<String, List<PairingStaffMember>> roleStaff;
    final int sessionTimeout;
    try {
      roleStaff = {
        for (final role in const ['cashier', 'warehouse'])
          role: _pairingStaffOrEmpty(role),
      };
      sessionTimeout = _controller.cwSessionTimeoutMinutes();
    } on DomainException catch (error) {
      _showMessage(error.message);
      return;
    }
    if (!mounted) {
      return;
    }
    final draft = await showDialog<DeviceInvitationDraft>(
      context: context,
      builder: (context) => DeviceInvitationDialog(
        warehouses: warehouses,
        roleStaff: roleStaff,
        sessionTimeoutMinutes: sessionTimeout,
      ),
    );
    if (draft == null) {
      return;
    }
    final invitation = await _controller.createInvitation(
      deviceCode: draft.deviceCode,
      allowedRole: draft.allowedRole,
      warehouseId: draft.warehouseId,
      pairingPin: draft.pairingPin,
      staffId: draft.staffId,
      deviceLabel: draft.deviceLabel,
    );
    if (invitation == null || !mounted) {
      return;
    }
    await _savePairingBytes(
      invitation.fileBytes,
      suggestedName: AuditService.invitationFileName(invitation.deviceCode),
      successPrefix: 'Undangan ${invitation.deviceCode} tersimpan',
    );
  }

  /// Staf resmi peran [role]; daftar kosong bila belum ada staf aktif.
  List<PairingStaffMember> _pairingStaffOrEmpty(String role) {
    try {
      return _controller.pairingStaff(role);
    } on DomainException {
      return const [];
    }
  }

  /// Mengekspor ulang undangan perangkat dengan roster/batas sesi terbaru.
  Future<void> _exportInvitation(AuditDeviceRow device) async {
    final staff = _pairingStaffOrEmpty(device.allowedRole);
    final int sessionTimeout;
    try {
      sessionTimeout = _controller.cwSessionTimeoutMinutes();
    } on DomainException catch (error) {
      _showMessage(error.message);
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
        sessionTimeoutMinutes: sessionTimeout,
      ),
    );
    if (draft == null) {
      return;
    }
    final invitation = await _controller.exportInvitation(
      deviceId: device.id,
      pairingPin: draft.pairingPin,
      staffId: draft.staffId,
    );
    if (invitation == null || !mounted) {
      return;
    }
    await _savePairingBytes(
      invitation.fileBytes,
      suggestedName: AuditService.invitationFileName(invitation.deviceCode),
      successPrefix: 'Undangan ${invitation.deviceCode} diekspor ulang',
    );
  }

  /// Mengimpor berkas balasan `PSRPAIR2` dari perangkat `C&W`.
  Future<void> _importDeviceConfirmation() async {
    PickedPairingFile? picked;
    try {
      picked = await _pairingIo.pickPairingFile();
    } on PairingFileIoException catch (error) {
      if (mounted) {
        _showMessage(error.message);
      }
      return;
    }
    if (picked == null) {
      return;
    }
    final confirmation = await _controller.importConfirmation(picked.bytes);
    if (!mounted || confirmation == null) {
      return;
    }
    _showMessage(
      confirmation.alreadyPaired
          ? 'Perangkat ${confirmation.deviceCode} sudah punya kunci ini.'
          : 'Perangkat ${confirmation.deviceCode} berhasil dipasangkan.',
    );
  }

  /// Mengirim katalog resmi ke perangkat `C&W`.
  ///
  /// Daftar hari kerja `applied` hanya berisi hari yang punya transaksi dari
  /// perangkat itu. Perangkat baru belum punya transaksi, jadi saat daftar itu
  /// kosong dialog menawarkan **katalog terkini** (tanpa Tutup Buku) supaya
  /// katalog `C&W` tidak kosong saat pertama dipakai. Katalog terkini tidak
  /// memangkas antrean perangkat; paket hari kerja tetap dikirim setelah Tutup
  /// Buku.
  Future<void> _sendCatalog(AuditDeviceRow device) async {
    final List<CatalogReturnDaySummary> days;
    try {
      days = _controller.catalogReturnDays(device.id);
    } on DomainException catch (error) {
      _showMessage(error.message);
      return;
    }
    if (!mounted) {
      return;
    }
    final target = await showDialog<_CatalogTarget>(
      context: context,
      builder: (context) => SimpleDialog(
        key: const Key('audit-catalog-dialog'),
        title: Text('Kirim katalog ke ${device.deviceCode}'),
        children: [
          for (final option in days)
            SimpleDialogOption(
              key: Key('audit-catalog-day-${option.businessDate}'),
              onPressed: () =>
                  Navigator.of(context).pop(_CatalogTarget.day(option)),
              child: Text(
                '${_dayLabel(option.businessDate)} • '
                '${option.eventCount} transaksi perangkat ini',
              ),
            ),
          if (days.isEmpty)
            SimpleDialogOption(
              key: const Key('audit-catalog-bootstrap'),
              onPressed: () =>
                  Navigator.of(context).pop(const _CatalogTarget.bootstrap()),
              child: const Text('Katalog terkini • belum ada Tutup Buku'),
            ),
        ],
      ),
    );
    if (target == null || !mounted) {
      return;
    }
    final CatalogPacketSummary? packet;
    if (target.bootstrap) {
      packet = await _controller.exportBootstrapCatalogPacket(
        deviceId: device.id,
      );
    } else {
      packet = await _controller.exportCatalogPacket(
        closingId: target.day!.closingId,
        deviceId: device.id,
      );
    }
    if (!mounted) {
      return;
    }
    if (packet == null) {
      final message = _controller.error;
      if (message != null) {
        _showMessage(message);
      }
      return;
    }
    final String? path;
    try {
      path = await _pairingIo.savePairingFile(
        suggestedName: packet.fileName,
        bytes: packet.fileBytes,
        extension: '.enc',
      );
    } on PairingFileIoException catch (error) {
      _showMessage(error.message);
      return;
    }
    if (path != null && mounted) {
      final label = target.bootstrap
          ? 'Katalog terkini ${packet.deviceCode}'
          : 'Paket katalog ${packet.deviceCode} ${packet.businessDate} '
                '(${packet.eventCount} transaksi)';
      _showMessage('$label tersimpan: $path');
    }
  }

  /// Memutuskan perangkat/undangan setelah bukti kredensial perangkat.
  Future<void> _revokeDevice(AuditDeviceRow device) async {
    final paths = widget.paths;
    final useCredential = await _guard.isSupported();
    if (!useCredential && paths == null) {
      _showMessage(
        'Kata sandi admin tidak tersedia di layar ini. Buka Menu Audit dari '
        'beranda utama untuk memutuskan perangkat.',
      );
      return;
    }
    if (!mounted) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => RevokeDeviceDialog(
        deviceCode: device.deviceCode,
        roleLabel: _deviceRoleLabel(device.allowedRole),
        paired: device.paired,
        useDeviceCredential: useCredential,
        credentialGuard: _guard,
        verifyPassword: (password) => AppBootstrap().verifyAdminPassword(
          paths: paths!,
          password: password,
        ),
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    final revoked = await _controller.revokeDevice(device.id);
    if (!mounted) {
      return;
    }
    if (revoked != null) {
      _showMessage(
        'Perangkat ${revoked.deviceCode} diputuskan. Paket berikutnya masuk '
        'karantina "device_revoked"; riwayat tetap disimpan.',
      );
    } else if (_controller.error != null) {
      _showMessage(_controller.error!);
    }
  }

  /// Menghapus perangkat dari daftar hidup setelah bukti kredensial.
  Future<void> _deleteDevice(AuditDeviceRow device) async {
    final paths = widget.paths;
    final useCredential = await _guard.isSupported();
    if (!useCredential && paths == null) {
      _showMessage(
        'Kata sandi admin tidak tersedia di layar ini. Buka Menu Audit dari '
        'beranda utama untuk menghapus perangkat.',
      );
      return;
    }
    if (!mounted) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => DeleteDeviceDialog(
        deviceCode: device.deviceCode,
        roleLabel: _deviceRoleLabel(device.allowedRole),
        useDeviceCredential: useCredential,
        credentialGuard: _guard,
        verifyPassword: (password) => AppBootstrap().verifyAdminPassword(
          paths: paths!,
          password: password,
        ),
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    final deleted = await _controller.deleteDevice(device.id);
    if (!mounted) {
      return;
    }
    if (deleted != null) {
      _showMessage(
        'Perangkat ${deleted.deviceCode} sudah dihapus dari daftar. '
        'Riwayat tetap tersimpan.',
      );
    } else if (_controller.error != null) {
      _showMessage(_controller.error!);
    }
  }

  Future<void> _savePairingBytes(
    Uint8List bytes, {
    required String suggestedName,
    required String successPrefix,
  }) async {    String? path;
    try {
      path = await _pairingIo.savePairingFile(
        suggestedName: suggestedName,
        bytes: bytes,
      );
    } on PairingFileIoException catch (error) {
      if (mounted) {
        _showMessage(error.message);
      }
      return;
    }
    if (path != null && mounted) {
      _showMessage('$successPrefix: $path');
    }
  }

  Future<void> _importPacket() async {
    StagedBackupFile? staged;
    try {
      staged = await _picker.pickBackupFile();
    } on BackupFilePickerException catch (error) {
      if (mounted) {
        _showMessage(error.message);
      }
      return;
    }
    if (staged == null) {
      return;
    }
    try {
      await _controller.importPacketFile(staged.path);
    } finally {
      await staged.delete();
    }
    if (!mounted) {
      return;
    }
    if (_controller.pairingFileImportBlocked) {
      await _showPairingFileBlocked();
      return;
    }
    if (_controller.lastImport != null) {
      final result = _controller.lastImport!;
      _showMessage(
        'Paket ${result.deviceCode} dibaca: ${result.staged} baru, '
        '${result.quarantined} karantina, ${result.duplicated} sudah ada.',
      );
    }
  }

  Future<void> _closeBatch() async {
    final day = _controller.selectedDayRow;
    if (day == null) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Tutup Buku'),
        content: Text(
          'Batch tanggal ${_dayLabel(day.businessDate)} akan diproses '
          'sekaligus. Satu cek gagal membatalkan seluruh batch.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            key: const Key('audit-confirm-close'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Proses'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    await _controller.closeBatch();
    final result = _controller.lastClosing;
    if (!mounted) {
      return;
    }
    if (result != null) {
      _showMessage(
        'Tutup Buku selesai: ${result.appliedEvents} diterapkan, '
        '${result.rejectedEvents} ditolak, katalog v${result.catalogVersion}.',
      );
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  /// Dialog penjelasan saat berkas pairing dipilih di alur impor paket.
  ///
  /// Pesan galat tetap tampil sebagai kartu merah di layar; dialog ini
  /// memastikan pengguna membaca alasan penolakan.
  Future<void> _showPairingFileBlocked() async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('audit-pairing-file-dialog'),
        title: const Text('Berkas pairing tidak bisa dipakai untuk sync'),
        content: Text(
          _controller.error ??
              'Berkas undangan/balasan pairing bukan paket data transaksi.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Mengerti'),
          ),
        ],
      ),
    );
  }

  Future<void> _decideProposal(
    AuditProductProposalRow proposal,
    AuditProductDecisionKind kind,
  ) async {
    switch (kind) {
      case AuditProductDecisionKind.confirm:
        final edited = await _askConfirm(proposal);
        if (edited == null) {
          return;
        }
        _controller.confirmProposal(
          proposal.id,
          name: edited.name,
          category: edited.category,
        );
      case AuditProductDecisionKind.merge:
        final official = await _askMerge(proposal);
        if (official == null) {
          return;
        }
        _controller.mergeProposal(
          proposal.id,
          officialProductId: official.officialProductId,
          unitAliases: official.unitAliases,
        );
      case AuditProductDecisionKind.reject:
        final reason = await _askReason('Tolak usulan barang ${proposal.name}');
        if (reason == null) {
          return;
        }
        _controller.rejectProposal(proposal.id, reason: reason);
    }
  }

  Future<({String name, String? category})?> _askConfirm(
    AuditProductProposalRow proposal,
  ) {
    final nameController = TextEditingController(text: proposal.name);
    final categoryController = TextEditingController(
      text: proposal.category ?? '',
    );
    return showDialog<({String name, String? category})>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Konfirmasi barang baru'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              decoration: const InputDecoration(labelText: 'Nama barang'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: categoryController,
              decoration: const InputDecoration(labelText: 'Kategori (boleh kosong)'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              final name = nameController.text.trim();
              if (name.isEmpty) {
                return;
              }
              final category = categoryController.text.trim();
              Navigator.of(
                context,
              ).pop((name: name, category: category.isEmpty ? null : category));
            },
            child: const Text('Konfirmasi'),
          ),
        ],
      ),
    );
  }

  Future<({String officialProductId, Map<String, String> unitAliases})?>
  _askMerge(AuditProductProposalRow proposal) async {
    final List<ProductCatalogRow> products;
    try {
      products = _controller.officialProducts();
    } on DomainException catch (error) {
      _showMessage(error.message);
      return null;
    }
    if (products.isEmpty) {
      _showMessage('Belum ada produk resmi untuk digabungkan.');
      return null;
    }
    return showDialog<({String officialProductId, Map<String, String> unitAliases})>(
      context: context,
      builder: (context) => _MergeDialog(proposal: proposal, products: products),
    );
  }

  Future<String?> _askReason(String title) {
    final reasonController = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: reasonController,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Alasan (wajib, disimpan di audit)',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              final reason = reasonController.text.trim();
              if (reason.isEmpty) {
                return;
              }
              Navigator.of(context).pop(reason);
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final day = _controller.selectedDayRow;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Audit & Tutup Buku'),
        actions: [
          IconButton(
            tooltip: 'Muat ulang',
            onPressed: () => _controller.load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _buildHeaderCard(context),
                const SizedBox(height: 12),
                _buildDevicesCard(context),
                if (_controller.error != null) ...[
                  const SizedBox(height: 12),
                  Card(
                    color: theme.colorScheme.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        _controller.error!,
                        key: const Key('audit-error'),
                      ),
                    ),
                  ),
                ],
                if (_controller.lastImport != null) ...[
                  const SizedBox(height: 12),
                  _buildImportCard(context, _controller.lastImport!),
                ],
                if (day != null) ...[
                  const SizedBox(height: 12),
                  _buildSummaryCard(context, day),
                  _buildAuditGroups(context),
                ],
                if (day != null) ...[
                  const SizedBox(height: 12),
                  _buildCloseCard(context, day),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeaderCard(BuildContext context) {
    final days = _controller.days;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: days.isEmpty
                      ? const Text('Belum ada paket perangkat yang diimpor.')
                      : DropdownButton<String>(
                          key: const Key('audit-days'),
                          isExpanded: true,
                          value: _controller.selectedDay,
                          hint: const Text('Pilih hari kerja'),
                          items: [
                            for (final day in days)
                              DropdownMenuItem<String>(
                                value: day.businessDate,
                                child: Text(
                                  '${_dayLabel(day.businessDate)} • '
                                  '${day.staged} baru, '
                                  '${day.quarantined} karantina'
                                  '${day.closingStatus == null ? '' : ' • ${day.closingStatus}'}',
                                ),
                              ),
                          ],
                          onChanged: (value) {
                            if (value != null) {
                              _controller.selectDay(value);
                            }
                          },
                        ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  key: const Key('audit-import'),
                  onPressed: _controller.busy ? null : _importPacket,
                  icon: const Icon(Icons.upload_file, size: 18),
                  label: const Text('Impor paket'),
                ),
              ],
            ),
            if (_controller.devices.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Perangkat: ${_controller.devices.length} terpasang '
                '(${_controller.devices.where((device) => device.paired).length} '
                'sudah pairing).',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDevicesCard(BuildContext context) {
    final devices = _controller.devices;
    final paired = devices.where((device) => device.paired).length;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Perangkat',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              devices.isEmpty
                  ? 'Belum ada perangkat terpasang.'
                  : '${devices.length} perangkat terdaftar, $paired sudah '
                        'punya kunci publik.',
              key: const Key('audit-devices-summary'),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    key: const Key('audit-pair-device'),
                    onPressed: _controller.busy ? null : _pairNewDevice,
                    icon: const Icon(Icons.devices_other, size: 18),
                    label: const Text('Pasangkan perangkat'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('audit-pair-import'),
                    onPressed: _controller.busy
                        ? null
                        : _importDeviceConfirmation,
                    icon: const Icon(Icons.key, size: 18),
                    label: const Text('Impor balasan'),
                  ),
                ),
              ],
            ),
            if (_controller.lastConfirmation != null) ...[
              const SizedBox(height: 8),
              Text(
                'Perangkat ${_controller.lastConfirmation!.deviceCode} '
                '(${_controller.lastConfirmation!.allowedRole}) aktif sejak '
                '${_controller.lastConfirmation!.pairedAt}.',
                key: const Key('audit-pair-confirmed'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (_controller.lastInvitation != null) ...[
              const SizedBox(height: 8),
              Text(
                'Undangan ${_controller.lastInvitation!.deviceCode} memuat '
                '${_controller.lastInvitation!.staffNames.length} staf '
                '(${_controller.lastInvitation!.staffNames.join(', ')}) dan '
                'batas sesi ${_controller.lastInvitation!.sessionTimeoutMinutes} '
                'menit.',
                key: const Key('audit-pair-invitation'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            ..._buildDeviceActions(context),
          ],
        ),
      ),
    );
  }

  /// Perangkat aktif bisa diekspor ulang/diputuskan; yang dicabut hanya
  /// ditampilkan sebagai riwayat.
  ///
  /// Perangkat yang sudah memasang kunci publik memakai ekspor ulang untuk
  /// memperbarui roster/batas sesi tanpa mengganti identitas perangkat.
  List<Widget> _buildDeviceActions(BuildContext context) {
    final active = [
      for (final device in _controller.devices)
        if (device.revokedAt == null) device,
    ];
    final revoked = [
      for (final device in _controller.devices)
        if (device.revokedAt != null) device,
    ];
    if (active.isEmpty && revoked.isEmpty) {
      return const [];
    }
    return [
      const SizedBox(height: 8),
      for (final device in active)
        Row(
          children: [
            Expanded(
              child: Text(
                '${device.paired ? 'Terpasang' : 'Menunggu balasan'}: '
                '${device.deviceCode} (${device.allowedRole})'
                '${device.label == null ? '' : ' — ${device.label}'}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            if (device.paired)
              TextButton(
                key: Key('audit-catalog-${device.deviceCode}'),
                onPressed: _controller.busy
                    ? null
                    : () => _sendCatalog(device),
                child: const Text('Katalog'),
              ),
            TextButton(
              key: Key('audit-pair-reexport-${device.deviceCode}'),
              onPressed: _controller.busy
                  ? null
                  : () => _exportInvitation(device),
              child: Text(device.paired ? 'Perbarui' : 'Ekspor ulang'),
            ),
            TextButton(
              key: Key('audit-pair-revoke-${device.deviceCode}'),
              onPressed: _controller.busy
                  ? null
                  : () => _revokeDevice(device),
              child: Text(device.paired ? 'Putuskan' : 'Batalkan'),
            ),
          ],
        ),
      for (final device in revoked)
        Row(
          children: [
            Expanded(
              child: Text(
                'Dicabut: ${device.deviceCode} (${device.allowedRole})'
                '${device.revokedAt == null ? '' : ' sejak ${device.revokedAt}'}',
                key: Key('audit-pair-revoked-${device.deviceCode}'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
            ),
            TextButton(
              key: Key('audit-pair-delete-${device.deviceCode}'),
              onPressed: _controller.busy
                  ? null
                  : () => _deleteDevice(device),
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              child: const Text('Hapus'),
            ),
          ],
        ),
    ];
  }

  Widget _buildImportCard(BuildContext context, SyncImportSummary result) {
    final theme = Theme.of(context);
    return Card(
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          'Paket ${result.deviceCode} (${result.allowedRole}) — '
          '${result.eventCount} peristiwa: ${result.staged} baru, '
          '${result.quarantined} karantina, ${result.duplicated} sudah pernah masuk.',
        ),
      ),
    );
  }

  Widget _buildSummaryCard(BuildContext context, AuditDayRow day) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Hari kerja ${_dayLabel(day.businessDate)}',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                Text('Perangkat: ${day.deviceCount}'),
                Text('Baru: ${day.staged}'),
                Text('Karantina: ${day.quarantined}'),
                Text('Sudah closing: ${day.applied}'),
                Text('Ditolak: ${day.rejected}'),
                Text('Usulan barang: ${day.productProposals}'),
              ],
            ),
            if (day.closingStatus != null) ...[
              const SizedBox(height: 8),
              Text(
                day.closingStatus == 'applied'
                    ? 'Batch tanggal ini sudah ditutup.'
                    : 'Batch tanggal ini masih terbuka.',
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Kelompok lipat Gudang/Kasir berisi peristiwa hari terpilih.
  ///
  /// Gudang dibagi menjadi **Barang Baru** (usulan barang) dan **Barang Masuk
  /// per Supplier**; Kasir dibagi menjadi **Tanggal** lalu **Jam/Shift**.
  /// Semua kelompok tertutup sejak awal; ketuk untuk membuka dan pakai
  /// **Muat lagi** (5 baris per halaman) supaya daftar panjang tetap ringkas.
  Widget _buildAuditGroups(BuildContext context) {
    final theme = Theme.of(context);
    final events = _controller.events;
    final proposals = _controller.proposals;
    final purchases = [
      for (final event in events)
        if (event.eventType == 'purchase') event,
    ];
    final sales = [
      for (final event in events)
        if (event.eventType == 'sale' || event.eventType == 'void_sale') event,
    ];
    final others = [
      for (final event in events)
        if (event.eventType == 'adjustment' || event.eventType == 'transfer')
          event,
    ];

    final suppliers = <String, List<AuditEventRow>>{};
    for (final event in purchases) {
      final name = (event.supplierName ?? '').trim();
      suppliers
          .putIfAbsent(name.isEmpty ? 'Tanpa pemasok' : name, () => [])
          .add(event);
    }
    final supplierNames = suppliers.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    final hours = <String, List<AuditEventRow>>{};
    for (final event in sales) {
      hours.putIfAbsent(_hourLabel(event.createdAt), () => []).add(event);
    }
    final hourLabels = hours.keys.toList()..sort();

    final gudangTotal = proposals.length + purchases.length + others.length;
    if (gudangTotal == 0 && sales.isEmpty) {
      return const SizedBox.shrink();
    }

    final day = _controller.selectedDay;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Gudang', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                if (gudangTotal == 0)
                  Text(
                    'Tidak ada peristiwa gudang pada hari ini.',
                    key: const Key('audit-group-gudang-empty'),
                    style: theme.textTheme.bodySmall,
                  )
                else ...[
                  _AuditGroup(
                    id: 'barang-baru',
                    title: 'Barang Baru',
                    total: proposals.length,
                    emptyLabel: 'Tidak ada usulan barang baru.',
                    builder: (limit) => _buildProposalList(proposals, limit),
                  ),
                  for (var index = 0; index < supplierNames.length; index++)
                    _AuditGroup(
                      id:
                          'pemasok-${_groupSlug(supplierNames[index])}-$index',
                      title: 'Barang Masuk • ${supplierNames[index]}',
                      total: suppliers[supplierNames[index]]!.length,
                      emptyLabel: 'Tidak ada barang masuk.',
                      builder: (limit) => _buildEventList(
                        suppliers[supplierNames[index]]!,
                        limit,
                      ),
                    ),
                  if (others.isNotEmpty)
                    _AuditGroup(
                      id: 'penyesuaian',
                      title: 'Penyesuaian & Transfer',
                      total: others.length,
                      emptyLabel: 'Tidak ada penyesuaian.',
                      builder: (limit) => _buildEventList(others, limit),
                    ),
                ],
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
                Text('Kasir', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                if (sales.isEmpty)
                  Text(
                    'Tidak ada penjualan pada hari ini.',
                    key: const Key('audit-group-kasir-empty'),
                    style: theme.textTheme.bodySmall,
                  )
                else
                  _AuditGroup(
                    id: 'tanggal-${day ?? 'hari'}',
                    title: day == null
                        ? 'Tanggal'
                        : 'Tanggal ${_dayLabel(day)}',
                    total: sales.length,
                    emptyLabel: 'Tidak ada penjualan.',
                    paged: false,
                    initiallyExpanded: true,
                    builder: (limit) => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final label in hourLabels)
                          _AuditGroup(
                            id: 'jam-${_groupSlug(label)}',
                            title: 'Jam $label',
                            total: hours[label]!.length,
                            emptyLabel: 'Tidak ada penjualan pada jam ini.',
                            builder: (slots) => Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final event in _take(
                                  hours[label]!,
                                  slots,
                                ))
                                  _eventTile(event),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  List<T> _take<T>(List<T> rows, int limit) =>
      rows.length <= limit ? rows : rows.sublist(0, limit);

  Widget _buildProposalList(
    List<AuditProductProposalRow> proposals,
    int limit,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final proposal in _take(proposals, limit))
          _proposalTile(proposal),
      ],
    );
  }

  Widget _buildEventList(List<AuditEventRow> events, int limit) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final event in _take(events, limit)) _eventTile(event),
      ],
    );
  }

  Widget _proposalTile(AuditProductProposalRow proposal) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        key: Key('audit-proposal-${proposal.id}'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${proposal.name}'
            '${proposal.category == null ? '' : ' • ${proposal.category}'}',
            style: theme.textTheme.titleSmall,
          ),
          Text(
            'Dari ${proposal.deviceCode} • '
            '${proposal.units.map((unit) => '${unit.name} ×${unit.conversionFactor}').join(', ')}',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Konfirmasi'),
                selected:
                    _decisionKind(proposal) ==
                    AuditProductDecisionKind.confirm,
                onSelected: (_) => _decideProposal(
                  proposal,
                  AuditProductDecisionKind.confirm,
                ),
              ),
              ChoiceChip(
                label: const Text('Gabungkan'),
                selected:
                    _decisionKind(proposal) == AuditProductDecisionKind.merge,
                onSelected: (_) => _decideProposal(
                  proposal,
                  AuditProductDecisionKind.merge,
                ),
              ),
              ChoiceChip(
                label: const Text('Tolak'),
                selected:
                    _decisionKind(proposal) == AuditProductDecisionKind.reject,
                onSelected: (_) => _decideProposal(
                  proposal,
                  AuditProductDecisionKind.reject,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _eventTile(AuditEventRow event) {
    return _EventTile(
      event: event,
      rejectedReason: _controller.rejectionReasonFor(event.eventId),
      releaseQuarantine: _controller.isQuarantineReleased(event.eventId),
      onReject: () async {
        final reason = await _askReason(
          'Tolak peristiwa ${_eventTitle(event)}',
        );
        if (reason != null) {
          _controller.rejectEvent(event.eventId, reason: reason);
        }
      },
      onClearReject: () => _controller.clearEventRejection(event.eventId),
      onRelease: () => _controller.releaseQuarantine(event.eventId),
      onUnrelease: () => _controller.unreleaseQuarantine(event.eventId),
    );
  }

  AuditProductDecisionKind? _decisionKind(AuditProductProposalRow proposal) =>
      _controller.decisionFor(proposal.id)?.kind;

  Widget _buildCloseCard(BuildContext context, AuditDayRow day) {
    final theme = Theme.of(context);
    final closed = day.closingStatus == 'applied';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Tutup Buku (Batch Closing)', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              closed
                  ? 'Batch tanggal ini sudah ditutup. Pilih hari kerja lain.'
                  : 'Tiga keputusan admin atas usulan barang wajib lengkap '
                        'sebelum Tutup Buku. Satu cek gagal membatalkan '
                        'seluruh batch.',
              style: theme.textTheme.bodySmall,
            ),
            if (!closed && !_controller.allProposalsDecided) ...[
              const SizedBox(height: 6),
              Text(
                'Masih ada usulan barang yang belum diputuskan.',
                style: theme.textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 10),
            FilledButton.icon(
              key: const Key('audit-close'),
              onPressed: _controller.canClose && !closed ? _closeBatch : null,
              icon: const Icon(Icons.task_alt, size: 18),
              label: const Text('Tutup Buku sekarang'),
            ),
          ],
        ),
      ),
    );
  }
}

String _dayLabel(String isoDay) {
  final parts = isoDay.split('-');
  if (parts.length != 3) return isoDay;
  return '${parts[2]}/${parts[1]}/${parts[0]}';
}

String _deviceRoleLabel(String role) =>
    role == 'warehouse' ? 'Gudang' : 'Kasir';

/// Label jenis peristiwa yang dibaca pengguna (bukan nama teknis).
String _eventTypeLabel(String eventType) {
  switch (eventType) {
    case 'sale':
      return 'Penjualan';
    case 'purchase':
      return 'Restok';
    case 'void_sale':
      return 'Void Penjualan';
    case 'adjustment':
      return 'Penyesuaian';
    case 'transfer':
      return 'Transfer';
    default:
      return eventType;
  }
}

/// Label status baris karantina.
String _statusLabel(String status) {
  switch (status) {
    case 'staged':
      return 'Menunggu Tinjauan';
    case 'quarantined':
      return 'Karantina';
    case 'applied':
      return 'Sudah Closing';
    case 'rejected':
      return 'Ditolak';
    case 'approved':
      return 'Disetujui';
    default:
      return status;
  }
}

/// Jam peristiwa sebagai label kelompok `08:00 - 08:59`.
String _hourLabel(String iso) {
  if (iso.length < 13) return iso;
  final hour = iso.substring(11, 13);
  final next = (int.tryParse(hour) ?? 0) + 1;
  final end = next.toString().padLeft(2, '0');
  return '$hour:00 - $end:59';
}

/// Id kelompok stabil dari teks bebas (huruf kecil, hanya huruf/angka).
String _groupSlug(String text) {
  final lower = text.toLowerCase();
  final buffer = StringBuffer();
  for (final rune in lower.runes) {
    if ((rune >= 97 && rune <= 122) || (rune >= 48 && rune <= 57)) {
      buffer.write(String.fromCharCode(rune));
    }
  }
  return buffer.isEmpty ? 'lain' : buffer.toString();
}

String _eventTitle(AuditEventRow event) {
  final type = _eventTypeLabel(event.eventType);
  if (event.invoiceNumber != null) {
    return '$type ${event.invoiceNumber}';
  }
  final supplier = (event.supplierName ?? '').trim();
  if (event.eventType == 'purchase' && supplier.isNotEmpty) {
    return '$type • $supplier';
  }
  return type;
}

/// Baris item yang dibaca pengguna: nama, qty satuan, harga, dan total.
String _lineLabel(AuditLineRow line) {
  final name = line.productName ?? 'Barang tidak dikenal';
  final unit = (line.unitName ?? '').trim();
  final qty = unit.isEmpty ? '${line.qty}' : '${line.qty} $unit';
  return '$name $qty × ${formatRupiah(line.unitPrice)} = '
      '${formatRupiah(line.lineTotal)}';
}

class _EventTile extends StatelessWidget {
  const _EventTile({
    required this.event,
    required this.rejectedReason,
    required this.releaseQuarantine,
    required this.onReject,
    required this.onClearReject,
    required this.onRelease,
    required this.onUnrelease,
  });

  final AuditEventRow event;
  final String? rejectedReason;
  final bool releaseQuarantine;
  final VoidCallback onReject;
  final VoidCallback onClearReject;
  final VoidCallback onRelease;
  final VoidCallback onUnrelease;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canDecide = event.needsDecision;
    final details = <String>[
      'Gudang: ${event.warehouseName}',
      if (event.counterpartyWarehouseName != null)
        'tujuan: ${event.counterpartyWarehouseName}',
      if (event.staffName != null) 'Staf: ${event.staffName}',
      'Perangkat: ${event.deviceCode}',
      _shortTime(event.createdAt),
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(_eventTitle(event), style: theme.textTheme.titleSmall),
              ),
              Chip(
                visualDensity: VisualDensity.compact,
                label: Text(
                  releaseQuarantine
                      ? 'Rilis (disetujui)'
                      : _statusLabel(event.status),
                ),
              ),
            ],
          ),
          Text(
            details.join(' • '),
            style: theme.textTheme.bodySmall,
          ),
          if (event.voidInvoiceNumber != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Void dari ${event.voidInvoiceNumber}',
                style: theme.textTheme.bodySmall,
              ),
            ),
          for (final line in event.lines)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                _lineLabel(line),
                style: theme.textTheme.bodySmall,
              ),
            ),
          if (event.supplierName != null &&
              event.eventType == 'purchase')
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Pemasok: ${event.supplierName}',
                style: theme.textTheme.bodySmall,
              ),
            ),
          if (event.totalAmount != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Total ${formatRupiah(event.totalAmount!)}',
                style: theme.textTheme.bodySmall,
              ),
            ),
          if (event.totalBayar != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Nota ${formatRupiah(event.totalBayar!)}',
                style: theme.textTheme.bodySmall,
              ),
            ),
          if (event.reason != null && event.eventType != 'void_sale')
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Catatan: ${event.reason}',
                style: theme.textTheme.bodySmall,
              ),
            ),
          if (event.reason != null && event.eventType == 'void_sale')
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Alasan void: ${event.reason}',
                style: theme.textTheme.bodySmall,
              ),
            ),
          if (event.rejectReason != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Karantina: ${event.rejectReason}',
                style: theme.textTheme.bodySmall,
              ),
            ),
          if (rejectedReason != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Ditolak admin: $rejectedReason',
                style: theme.textTheme.bodySmall,
              ),
            ),
          if (canDecide) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                if (event.status == 'quarantined')
                  releaseQuarantine
                      ? TextButton(
                          onPressed: onUnrelease,
                          child: const Text('Batalkan rilis'),
                        )
                      : TextButton(
                          onPressed: onRelease,
                          child: const Text('Setujui karantina'),
                        ),
                if (rejectedReason != null)
                  TextButton(
                    onPressed: onClearReject,
                    child: const Text('Batalkan penolakan'),
                  )
                else
                  TextButton(onPressed: onReject, child: const Text('Tolak')),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Kelompok lipat dengan tombol **Muat lagi** untuk daftar panjang.
class _AuditGroup extends StatefulWidget {
  const _AuditGroup({
    required this.id,
    required this.title,
    required this.total,
    required this.emptyLabel,
    required this.builder,
    this.paged = true,
    this.initiallyExpanded = false,
  });

  final String id;
  final String title;
  final int total;
  final String emptyLabel;
  final Widget Function(int limit) builder;

  /// `false` untuk kelompok pembungkus yang isinya sub-kelompok.
  final bool paged;

  /// Kelompok dibuka saat diketuk; hanya pembungkus Tanggal yang terbuka
  /// sejak awal supaya sub-kelompok jam tetap ringkas.
  final bool initiallyExpanded;

  @override
  State<_AuditGroup> createState() => _AuditGroupState();
}

class _AuditGroupState extends State<_AuditGroup> {
  /// Baris per kelompok sebelum tombol **Muat lagi** muncul.
  static const int _pageSize = 5;

  late bool _open = widget.initiallyExpanded;
  int _limit = _pageSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: Key('audit-group-${widget.id}-toggle'),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
              child: Row(
                children: [
                  Icon(
                    _open ? Icons.expand_less : Icons.expand_more,
                    size: 20,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      widget.title,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  Chip(
                    key: Key('audit-group-${widget.id}-count'),
                    visualDensity: VisualDensity.compact,
                    label: Text('${widget.total}'),
                  ),
                ],
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: widget.total == 0
                  ? Text(
                      widget.emptyLabel,
                      key: Key('audit-group-${widget.id}-empty'),
                      style: theme.textTheme.bodySmall,
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        widget.builder(_limit),
                        if (widget.paged && widget.total > _limit)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                              key: Key('audit-group-${widget.id}-more'),
                              onPressed: () => setState(
                                () => _limit += _pageSize,
                              ),
                              child: Text(
                                'Muat lagi (${widget.total - _limit})',
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
        ],
      ),
    );
  }
}

/// `2026-12-23T04:00:00.000Z` -> `23/12 04:00`.
String _shortTime(String iso) {
  if (iso.length < 16) {
    return iso;
  }
  final day = iso.substring(8, 10);
  final month = iso.substring(5, 7);
  final hour = iso.substring(11, 13);
  final minute = iso.substring(14, 16);
  return '$day/$month $hour:$minute';
}

/// Dialog "Gabungkan ke barang resmi" dengan peta satuan per satuan usulan.
class _MergeDialog extends StatefulWidget {
  const _MergeDialog({required this.proposal, required this.products});

  final AuditProductProposalRow proposal;
  final List<ProductCatalogRow> products;

  @override
  State<_MergeDialog> createState() => _MergeDialogState();
}

class _MergeDialogState extends State<_MergeDialog> {
  ProductCatalogRow? _selected;
  final Map<String, String> _unitChoices = {};

  @override
  void initState() {
    super.initState();
    _select(widget.products.first);
  }

  void _select(ProductCatalogRow product) {
    _selected = product;
    for (final unit in widget.proposal.units) {
      _unitChoices[unit.id] = _defaultOfficialUnit(product, unit);
    }
  }

  String _defaultOfficialUnit(
    ProductCatalogRow product,
    AuditProductUnitRow staged,
  ) {
    for (final unit in product.units) {
      if (unit.conversionFactor == staged.conversionFactor) {
        return unit.id;
      }
    }
    for (final unit in product.units) {
      if (unit.isBaseUnit) {
        return unit.id;
      }
    }
    return product.units.first.id;
  }

  bool get _complete =>
      _selected != null &&
      widget.proposal.units.every(
        (unit) => _unitChoices[unit.id] != null,
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = _selected;
    return AlertDialog(
      title: const Text('Gabungkan ke barang resmi'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Usulan: ${widget.proposal.name}',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            DropdownButton<String>(
              isExpanded: true,
              value: selected?.id,
              items: [
                for (final product in widget.products)
                  DropdownMenuItem<String>(
                    value: product.id,
                    child: Text(product.name),
                  ),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() {
                  _select(
                    widget.products.firstWhere(
                      (product) => product.id == value,
                    ),
                  );
                });
              },
            ),
            const SizedBox(height: 12),
            for (final staged in widget.proposal.units)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${staged.name} ×${staged.conversionFactor}',
                      ),
                    ),
                    Expanded(
                      child: selected == null
                          ? const SizedBox.shrink()
                          : DropdownButton<String>(
                              isExpanded: true,
                              value: _unitChoices[staged.id],
                              items: [
                                for (final unit in selected.units)
                                  DropdownMenuItem<String>(
                                    value: unit.id,
                                    child: Text(
                                      '${unit.name} ×${unit.conversionFactor}',
                                    ),
                                  ),
                              ],
                              onChanged: (value) {
                                if (value == null) return;
                                setState(() => _unitChoices[staged.id] = value);
                              },
                            ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: _complete
              ? () => Navigator.of(context).pop((
                  officialProductId: _selected!.id,
                  unitAliases: Map<String, String>.from(_unitChoices),
                ))
              : null,
          child: const Text('Gabungkan'),
        ),
      ],
    );
  }
}

