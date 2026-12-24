/// Layar Cadangan / Backup: buat `.enc`, status terakhir, dan pulihkan aman.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/clock.dart';
import '../../domain/backup/backup_manifest.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/staff_pin_service.dart';
import '../../domain/services/staff_roles.dart';
import '../../domain/services/store_backup_service.dart';
import '../../domain/services/store_settings_service.dart';
import '../auth/staff_pin_dialog.dart';
import '../common/loading_texts.dart';
import '../common/password_field.dart';
import 'backup_controller.dart';
import 'backup_export_saver.dart';
import 'backup_feedback_dialog.dart';
import 'backup_file_picker.dart';

class BackupScreen extends StatefulWidget {
  const BackupScreen({
    super.key,
    required this.session,
    required this.paths,
    required this.onRestoreComplete,
    this.controller,
    this.service,
    this.clock,
    this.filePicker,
    this.exportSaver,
  });

  final AppSession session;
  final AppDataPaths paths;
  final VoidCallback onRestoreComplete;
  final BackupController? controller;
  final StoreBackupService? service;
  final Clock? clock;

  /// Pemilih berkas `.enc`; di widget test diganti palsu agar tidak memanggil
  /// channel platform asli.
  final BackupFilePicker? filePicker;

  /// Penyimpan `.enc` ke folder pilihan pengguna; di widget test diganti palsu
  /// agar tidak memanggil channel platform asli.
  final BackupExportSaver? exportSaver;

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

/// Pemberitahu revisi agar sub-halaman ikut menyegar setelah aksi di sini.
class _Revision extends ChangeNotifier {
  void bump() => notifyListeners();
}

class _BackupScreenState extends State<BackupScreen> {
  final _rev = _Revision();
  late final BackupController _controller;
  late final bool _ownsController;
  late final BackupFilePicker _filePicker;
  late final BackupExportSaver _exportSaver;
  final _manualPath = TextEditingController();
  final _autoCustomDays = TextEditingController(text: '7');
  final _retentionValue = TextEditingController(text: '5');
  AutoBackupMode _autoMode = AutoBackupMode.off;
  BackupRetentionMode _retentionMode = BackupRetentionMode.off;
  bool _automationLoaded = false;
  bool _busy = false;
  String? _busyMessage;
  String? _error;

  /// Restore/preview hanya untuk Pemilik; Admin tetap boleh membuat,
  /// mengekspor, dan menjadwalkan cadangan.
  bool get _canRestore =>
      widget.session.activeStaffRole?.can(Capability.restoreBackup) ?? false;

  /// Retensi/hapus berkas lama hanya untuk Pemilik.
  bool get _canDeleteBackup =>
      widget.session.activeStaffRole?.can(Capability.deleteBackup) ?? false;

  @override
  void initState() {
    super.initState();
    final provided = widget.controller;
    if (provided == null) {
      _controller = BackupController(
        session: widget.session,
        paths: widget.paths,
        service: widget.service,
        clock: widget.clock,
      );
      _ownsController = true;
    } else {
      _controller = provided;
      _ownsController = false;
    }
    _filePicker = widget.filePicker ?? PlatformBackupFilePicker();
    _exportSaver = widget.exportSaver ?? PlatformBackupExportSaver();
    _controller.addListener(_onChanged);
    _loadAutomation();
  }

  Future<void> _loadAutomation() async {
    await _controller.refresh();
    if (!mounted) {
      return;
    }
    final automation = _controller.automation;
    setState(() {
      if (automation != null) {
        _autoMode = automation.autoBackup.mode;
        _autoCustomDays.text = '${automation.autoBackup.customDays}';
        _retentionMode = automation.retention.mode;
        _retentionValue.text = '${automation.retention.value}';
      }
      _automationLoaded = true;
    });
  }

  /// Setiap `setState` juga menyegarkan sub-halaman yang sedang terbuka.
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _rev.bump();
  }

  @override
  void dispose() {
    _rev.dispose();
    _controller.removeListener(_onChanged);
    if (_ownsController) {
      _controller.dispose();
    }
    _manualPath.dispose();
    _autoCustomDays.dispose();
    _retentionValue.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _createBackup() async {
    if (_busy) {
      return;
    }
    final feedback = BackupFeedbackController(
      runningMessage: 'Menyiapkan berkas cadangan terenkripsi…',
    );
    // Popup muncul lebih dulu supaya pengguna melihat prosesnya, bukan teks
    // di dasar layar.
    unawaited(showBackupFeedback(context, feedback));
    setState(() {
      _busy = true;
      _busyMessage = kCreateBackupText;
    });
    final outcome = await _controller.createBackup();
    if (mounted) {
      setState(() {
        _busy = false;
        _busyMessage = null;
      });
    }
    if (outcome == null) {
      feedback.fail(
        _controller.error ?? 'Cadangan gagal dibuat. Data toko tidak diubah.',
      );
      return;
    }
    final summary = outcome.result.manifest;
    feedback.succeed(
      message:
          'Simpan berkas ini di tempat aman. Berkas cadangan tetap '
          'terkunci walau disalin ke komputer lain.',
      details: [
        'Nama: ${outcome.file.name}',
        'Folder: ${widget.paths.backupDirectoryPath}',
        'Ukuran: ${formatFileSize(outcome.file.sizeBytes)}',
        'Dibuat: ${formatStoreDateTime(DateTime.tryParse(summary.createdAt), _controller.profile?.storeTimezone ?? widget.session.storeTimezone)}',
        'Versi data: ${summary.userVersion}',
        'Jumlah transaksi: ${summary.transactionCount}',
      ],
    );
  }

  /// Menyimpan satu berkas `.enc` ke folder pilihan pengguna.
  ///
  /// Tidak menyentuh biometrik/vault: hanya menyalin berkas cadangan yang
  /// sudah terenkripsi. Batal dialog tidak menampilkan apa pun; kegagalan
  /// memakai pesan ramah tanpa path/isi berkas.
  Future<void> _exportBackup(BackupFileInfo file) async {
    if (_busy) {
      return;
    }
    setState(() {
      _busy = true;
      _busyMessage = kBackupExportBusyText;
      _error = null;
    });
    try {
      final result = await _exportSaver.saveEncryptedBackup(
        sourcePath: file.path,
      );
      if (!mounted || result == null) {
        return;
      }
      _showSnack('Berkas cadangan disimpan: ${result.fileName}');
    } on BackupExportException catch (error) {
      if (mounted) {
        _showSnack(error.message);
      }
    } on Object {
      if (mounted) {
        _showSnack(kBackupExportSaveFailedMessage);
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyMessage = null;
        });
      }
    }
  }

  void _showSnack(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _saveAutoBackup() async {
    final customDays = int.tryParse(_autoCustomDays.text.trim());
    if (_autoMode == AutoBackupMode.custom &&
        (customDays == null ||
            customDays < kAutoBackupMinCustomDays ||
            customDays > kAutoBackupMaxCustomDays)) {
      _showSnack('Jumlah hari custom harus 1-365.');
      return;
    }
    final saved = await _controller.saveAutoBackupConfig(
      AutoBackupConfig(
        mode: _autoMode,
        customDays: customDays ?? kAutoBackupMaxCustomDays,
      ),
    );
    if (!mounted) {
      return;
    }
    final error = _controller.error;
    _showSnack(
      saved
          ? 'Jadwal cadangan otomatis disimpan.'
          : error ?? 'Jadwal cadangan otomatis gagal disimpan.',
    );
  }

  /// Memastikan aksi retensi disetujui Pemilik (PIN bila sudah diatur).
  Future<bool> _verifyAdmin() async {
    if (!_canDeleteBackup) {
      _showSnack('Retensi cadangan hanya untuk peran Pemilik.');
      return false;
    }
    StaffPinStatus status;
    try {
      status = await _controller.readAdminPinStatus();
    } on Object {
      _showSnack('Status PIN Pemilik tidak dapat dibaca. Coba lagi.');
      return false;
    }
    if (!mounted) {
      return false;
    }
    if (status.hasPin) {
      return showStaffPinDialog(
        context,
        staffName: 'Pemilik',
        onVerify: _controller.verifyAdminPin,
      );
    }
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        key: const Key('retention-owner-confirm'),
        title: const Text('Konfirmasi Pemilik'),
        content: const Text(
          'PIN Pemilik belum diatur. Sebagai Pemilik, saya menyetujui '
          'perubahan aturan pembersihan berkas cadangan lama.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            key: const Key('retention-admin-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Saya Pemilik, Lanjutkan'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  BackupRetentionConfig? _retentionForm() {
    if (_retentionMode == BackupRetentionMode.off) {
      return const BackupRetentionConfig();
    }
    final value = int.tryParse(_retentionValue.text.trim());
    if (value == null || value < 1) {
      _showSnack('Nilai pembersihan cadangan minimal 1.');
      return null;
    }
    return BackupRetentionConfig(mode: _retentionMode, value: value);
  }

  Future<void> _saveRetention() async {
    if (!_canDeleteBackup) {
      _showSnack('Retensi cadangan hanya untuk peran Pemilik.');
      return;
    }
    final config = _retentionForm();
    if (config == null) {
      return;
    }
    if (!await _verifyAdmin() || !mounted) {
      return;
    }
    final saved = await _controller.saveRetention(config, adminApproved: true);
    if (!mounted) {
      return;
    }
    final error = _controller.error;
    _showSnack(
      saved
          ? 'Aturan pembersihan cadangan disimpan.'
          : error ?? 'Aturan pembersihan cadangan gagal disimpan.',
    );
  }

  Future<void> _runRetention() async {
    if (!_canDeleteBackup) {
      _showSnack('Retensi cadangan hanya untuk peran Pemilik.');
      return;
    }
    if (!await _verifyAdmin() || !mounted) {
      return;
    }
    final result = await _controller.applyRetention(adminApproved: true);
    if (!mounted) {
      return;
    }
    if (result == null) {
      _showSnack(_controller.error ?? 'Pembersihan cadangan gagal.');
      return;
    }
    _showSnack(
      result.deletedCount > 0
          ? '${result.deletedCount} cadangan lama dibersihkan. '
                '${result.keptCount} berkas disisakan.'
          : 'Tidak ada cadangan lama yang perlu dibersihkan.',
    );
  }

  /// Membuka pemilih berkas `.enc`, lalu menjalankan alur pulihkan yang sama.
  ///
  /// Berkas sementara selalu dihapus di `finally`, termasuk saat pratinjau
  /// atau pemulihan gagal. Membatalkan dialog tidak mengubah state layar.
  Future<void> _pickAndRestore() async {
    if (_busy) {
      return;
    }
    if (!_canRestore) {
      _showSnack('Pemulihan cadangan hanya untuk peran Pemilik.');
      return;
    }
    StagedBackupFile? staged;
    try {
      staged = await _filePicker.pickBackupFile();
    } on BackupFilePickerException catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
      }
      return;
    } on Object {
      if (mounted) {
        setState(() => _error = kBackupFileReadFailedMessage);
      }
      return;
    }
    if (staged == null) {
      return;
    }
    try {
      if (mounted) {
        await _restoreFlow(staged.path);
      }
    } finally {
      await staged.delete();
    }
  }

  Future<void> _restoreFromPath(String path) async {
    if (!_canRestore) {
      _showSnack('Pemulihan cadangan hanya untuk peran Pemilik.');
      return;
    }
    final trimmed = path.trim();
    if (trimmed.isEmpty) {
      setState(() => _error = 'Ketik atau tempel path berkas `.enc` dulu.');
      return;
    }
    await _restoreFlow(trimmed);
  }

  Future<void> _restoreFlow(String path) async {
    if (!_canRestore) {
      _showSnack('Pemulihan cadangan hanya untuk peran Pemilik.');
      return;
    }
    final secret = await showDialog<_RestoreSecret>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _RestoreSecretDialog(filePath: path),
    );
    if (!mounted || secret == null) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _busyMessage = kPrepareRestoreText;
    });
    RestorePreparation? preparation;
    try {
      preparation = await _controller.prepareRestore(
        packagePath: path,
        adminPassword: secret.password,
        recoveryKey: secret.recoveryKey,
      );
    } on StoreBackupException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _busyMessage = null;
        _error = error.message;
      });
      return;
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _busyMessage = null;
        _error = 'Cadangan tidak dapat diperiksa. Pilih berkas lain.';
      });
      return;
    }
    if (!mounted) {
      preparation.dispose();
      return;
    }
    setState(() {
      _busy = false;
      _busyMessage = null;
    });

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _RestoreConfirmDialog(
        fileName: preparation!.fileName,
        manifest: preparation.manifest,
        storeTimezone:
            _controller.profile?.storeTimezone ?? widget.session.storeTimezone,
      ),
    );
    if (!mounted || confirmed != true) {
      preparation.dispose();
      return;
    }

    var skipSafetyBackup = false;
    while (true) {
      setState(() {
        _busy = true;
        _error = null;
        _busyMessage = kApplyRestoreText;
      });
      try {
        final outcome = await _controller.executeRestore(
          preparation: preparation,
          skipSafetyBackup: skipSafetyBackup,
        );
        if (!mounted) {
          return;
        }
        setState(() {
          _busy = false;
          _busyMessage = null;
        });
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (context) => AlertDialog(
            title: const Text('Data Berhasil Dipulihkan'),
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Versi data: ${outcome.result.userVersion}, jumlah transaksi: '
                  '${outcome.result.transactionCount}.',
                ),
                if (outcome.safetyBackupPath != null) ...[
                  const SizedBox(height: 8),
                  const Text('Cadangan pengaman sebelum pemulihan:'),
                  SelectableText(outcome.safetyBackupPath!),
                ],
                const SizedBox(height: 12),
                const Text(
                  'Aplikasi akan kembali ke layar masuk. Buka dengan kata '
                  'sandi admin dari cadangan ini.',
                ),
              ],
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Masuk Kembali'),
              ),
            ],
          ),
        );
        _leaveToLogin();
        return;
      } on SafetyBackupFailedException catch (error) {
        if (!mounted) {
          return;
        }
        setState(() {
          _busy = false;
          _busyMessage = null;
        });
        final proceed = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (context) =>
              _SafetyBackupWarningDialog(message: error.message),
        );
        if (!mounted || proceed != true) {
          preparation.dispose();
          return;
        }
        skipSafetyBackup = true;
      } on StoreBackupException catch (error) {
        if (!mounted) {
          return;
        }
        setState(() {
          _busy = false;
          _busyMessage = null;
          _error = error.message;
        });
        if (!widget.session.isOpen) {
          await showDialog<void>(
            context: context,
            barrierDismissible: false,
            builder: (context) => AlertDialog(
              title: const Text('Pemulihan Tidak Selesai'),
              content: Text(
                '${error.message}\n\nMasuk kembali untuk memeriksa data toko.',
              ),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Kembali ke Masuk'),
                ),
              ],
            ),
          );
          _leaveToLogin();
        }
        return;
      } on Object {
        if (!mounted) {
          return;
        }
        setState(() {
          _busy = false;
          _busyMessage = null;
          _error = 'Pemulihan gagal. Coba lagi atau pilih berkas lain.';
        });
        return;
      }
    }
  }

  void _leaveToLogin() {
    if (!mounted) {
      return;
    }
    Navigator.of(context).popUntil((route) => route.isFirst);
    widget.onRestoreComplete();
  }

  /// Isi sub-halaman **Cadangan Otomatis**.
  Widget _scheduleColumn(ThemeData theme) {
    final automation = _controller.automation;
    final customDays = int.tryParse(_autoCustomDays.text.trim());
    final intervalDays =
        (_autoMode == AutoBackupMode.custom
            ? customDays
            : _autoMode.fixedIntervalDays) ??
        0;
    final lastRun = automation?.lastAutoBackupAt ?? automation?.lastBackupAt;
    final timezone =
        _controller.profile?.storeTimezone ?? widget.session.storeTimezone;
    final String scheduleText;
    if (_autoMode == AutoBackupMode.off) {
      scheduleText = 'Cadangan otomatis sedang mati.';
    } else if (lastRun == null) {
      scheduleText =
          'Cadangan pertama akan dibuat saat aplikasi dibuka kembali.';
    } else {
      final next = lastRun.add(Duration(days: intervalDays));
      scheduleText =
          'Jadwal berikutnya: ${formatStoreDateTime(next.toUtc(), timezone)}.';
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<AutoBackupMode>(
          key: const Key('auto-backup-mode'),
          isExpanded: true,
          initialValue: _autoMode,
          decoration: const InputDecoration(
            labelText: 'Jadwal',
            border: OutlineInputBorder(),
          ),
          items: [
            for (final mode in AutoBackupMode.values)
              DropdownMenuItem(value: mode, child: Text(mode.label)),
          ],
          onChanged: (value) =>
              setState(() => _autoMode = value ?? AutoBackupMode.off),
        ),
        if (_autoMode == AutoBackupMode.custom) ...[
          const SizedBox(height: 8),
          TextFormField(
            key: const Key('auto-backup-custom-days'),
            controller: _autoCustomDays,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Setiap berapa hari (1-365)',
              border: OutlineInputBorder(),
            ),
          ),
        ],
        const SizedBox(height: 8),
        Text(scheduleText, key: const Key('auto-backup-status')),
        const SizedBox(height: 8),
        FilledButton.icon(
          key: const Key('auto-backup-save'),
          onPressed: _busy ? null : _saveAutoBackup,
          icon: const Icon(Icons.schedule),
          label: const Text('Simpan Jadwal'),
        ),
      ],
    );
  }

  /// Isi sub-halaman **Pembersihan Cadangan Lama**.
  Widget _retentionColumn(ThemeData theme) {
    final automation = _controller.automation;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<BackupRetentionMode>(
          key: const Key('retention-mode'),
          isExpanded: true,
          initialValue: _retentionMode,
          decoration: const InputDecoration(
            labelText: 'Aturan pembersihan',
            border: OutlineInputBorder(),
          ),
          items: [
            for (final mode in BackupRetentionMode.values)
              DropdownMenuItem(value: mode, child: Text(mode.label)),
          ],
          onChanged: (value) =>
              setState(() => _retentionMode = value ?? BackupRetentionMode.off),
        ),
        if (_retentionMode != BackupRetentionMode.off) ...[
          const SizedBox(height: 8),
          TextFormField(
            key: const Key('retention-value'),
            controller: _retentionValue,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: _retentionMode == BackupRetentionMode.count
                  ? 'Jumlah cadangan yang disimpan'
                  : 'Hapus cadangan lebih tua dari (hari)',
              border: const OutlineInputBorder(),
            ),
          ),
        ],
        if (automation?.retention.isEnabled == true &&
            !automation!.retentionAuthorized) ...[
          const SizedBox(height: 6),
          Text(
            'Aturan belum disetujui Pemilik.',
            key: const Key('retention-unauthorized'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const Key('retention-save'),
              onPressed: _busy ? null : _saveRetention,
              icon: const Icon(Icons.admin_panel_settings_outlined),
              label: const Text('Simpan dengan Izin Pemilik'),
            ),
            TextButton.icon(
              key: const Key('retention-run'),
              onPressed: _busy ? null : _runRetention,
              icon: const Icon(Icons.cleaning_services_outlined),
              label: const Text('Jalankan Sekarang'),
            ),
          ],
        ),
      ],
    );
  }

  /// Isi sub-halaman **Pulihkan & Ekspor Cadangan**.
  Widget _restoreBody(ThemeData theme) {
    final profile = _controller.profile;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_controller.files.isEmpty)
          const Card(
            child: ListTile(
              title: Text('Belum ada berkas cadangan di folder ini.'),
            ),
          )
        else
          for (final file in _controller.files) ...[
            Card(
              child: ListTile(
                leading: Icon(file.isPreRestore ? Icons.shield : Icons.lock),
                title: Text(file.name),
                subtitle: Text(
                  '${formatFileSize(file.sizeBytes)} • '
                  '${formatStoreDateTime(file.modifiedAt.toUtc(), profile?.storeTimezone ?? widget.session.storeTimezone)}'
                  '${file.isPreRestore ? ' • cadangan pengaman' : ''}',
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: Key('backup-export-${file.name}'),
                    onPressed: _busy ? null : () => _exportBackup(file),
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('Ekspor (.enc)'),
                  ),
                  if (_canRestore)
                    OutlinedButton(
                      key: Key('backup-restore-${file.name}'),
                      onPressed: _busy ? null : () => _restoreFlow(file.path),
                      child: const Text('Pulihkan'),
                    ),
                ],
              ),
            ),
          ],
        if (_canRestore) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const Key('backup-manual-path'),
                    controller: _manualPath,
                    decoration: const InputDecoration(
                      labelText: 'Path berkas cadangan manual',
                      hintText: r'Contoh: D:\Cadangan\posarus_....enc',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        key: const Key('backup-pick-file'),
                        onPressed: _busy ? null : _pickAndRestore,
                        icon: const Icon(Icons.folder_open),
                        label: const Text('Pilih berkas `.enc`'),
                      ),
                      OutlinedButton.icon(
                        key: const Key('backup-manual-restore'),
                        onPressed: _busy
                            ? null
                            : () => _restoreFromPath(_manualPath.text),
                        icon: const Icon(Icons.restore),
                        label: const Text('Pulihkan dari Path Ini'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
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
        if (_busy) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Text(
            _busyMessage ?? kWorkingText,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
        ],
        if (_error != null) ...[
          Card(
            color: theme.colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _error!,
                key: const Key('backup-error'),
                style: TextStyle(color: theme.colorScheme.onErrorContainer),
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  Future<void> _openSection(_BackupSection section) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _BackupSectionPage(
          section: section,
          bodyBuilder: (context) => _sectionBody(context, section),
        ),
      ),
    );
  }

  Widget _sectionBody(BuildContext context, _BackupSection section) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _rev,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _notices(theme),
          switch (section) {
            _BackupSection.automation => _scheduleColumn(theme),
            _BackupSection.retention => _retentionColumn(theme),
            _BackupSection.restore => _restoreBody(theme),
          },
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final profile = _controller.profile;
    final lastBackupAt = profile?.lastBackupAt;
    final fileCount = _controller.files.length;
    final automationStatus = !_automationLoaded
        ? 'Memuat…'
        : (_autoMode == AutoBackupMode.off
              ? 'Mati'
              : 'Aktif: ${_autoMode.label}');
    final retentionStatus = _retentionMode == BackupRetentionMode.off
        ? 'Mati'
        : _retentionMode.label;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cadangan / Backup'),
        actions: [
          IconButton(
            tooltip: 'Muat ulang',
            onPressed: _busy ? null : _controller.refresh,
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
                  Card(
                    key: const Key('backup-last-card'),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                _controller.needsBackupWarning
                                    ? Icons.cloud_off_rounded
                                    : Icons.cloud_done_rounded,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Cadangan Terakhir',
                                style: theme.textTheme.titleMedium,
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            lastBackupAt == null
                                ? 'Belum pernah membuat cadangan.'
                                : 'Waktu: ${formatStoreDateTime(lastBackupAt, profile!.storeTimezone)}',
                            key: const Key('backup-last-status'),
                          ),
                          if (profile?.lastBackupFile != null)
                            Text(
                              'Berkas: ${profile!.lastBackupFile}',
                              key: const Key('backup-last-file'),
                            ),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            key: const Key('backup-create'),
                            onPressed: _busy ? null : _createBackup,
                            icon: const Icon(Icons.backup),
                            label: const Text('Buat Cadangan Sekarang'),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Folder cadangan: ${_controller.backupDirectoryPath}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  _sectionCard(
                    key: const Key('backup-section-automation'),
                    icon: Icons.schedule,
                    title: 'Cadangan Otomatis',
                    status: automationStatus,
                    onTap: () => _openSection(_BackupSection.automation),
                  ),
                  if (_canDeleteBackup)
                    _sectionCard(
                      key: const Key('backup-section-retention'),
                      icon: Icons.cleaning_services_outlined,
                      title: 'Pembersihan Cadangan Lama',
                      status: retentionStatus,
                      onTap: () => _openSection(_BackupSection.retention),
                    ),
                  _sectionCard(
                    key: const Key('backup-section-restore'),
                    icon: Icons.restore,
                    title: 'Pulihkan & Ekspor Cadangan',
                    status: fileCount == 0
                        ? 'Belum ada berkas'
                        : '$fileCount berkas .enc',
                    onTap: () => _openSection(_BackupSection.restore),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _BackupSection { automation, retention, restore }

/// Kerangka sub-halaman: judul + isi dari layar induk.
class _BackupSectionPage extends StatelessWidget {
  const _BackupSectionPage({required this.section, required this.bodyBuilder});

  final _BackupSection section;
  final WidgetBuilder bodyBuilder;

  @override
  Widget build(BuildContext context) {
    final title = switch (section) {
      _BackupSection.automation => 'Cadangan Otomatis',
      _BackupSection.retention => 'Pembersihan Cadangan Lama',
      _BackupSection.restore => 'Pulihkan & Ekspor Cadangan',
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

final class _RestoreSecret {
  const _RestoreSecret({this.password, this.recoveryKey});

  final String? password;
  final String? recoveryKey;
}

class _RestoreSecretDialog extends StatefulWidget {
  const _RestoreSecretDialog({required this.filePath});

  final String filePath;

  @override
  State<_RestoreSecretDialog> createState() => _RestoreSecretDialogState();
}

class _RestoreSecretDialogState extends State<_RestoreSecretDialog> {
  final _secret = TextEditingController();
  bool _useRecovery = false;
  String? _error;

  @override
  void dispose() {
    _secret.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _secret.text;
    if (text.trim().isEmpty) {
      setState(
        () => _error = _useRecovery
            ? 'Isi kunci pemulihan cadangan dulu.'
            : 'Isi kata sandi admin cadangan dulu.',
      );
      return;
    }
    Navigator.of(context).pop(
      _useRecovery
          ? _RestoreSecret(recoveryKey: text.trim())
          : _RestoreSecret(password: text),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Buka Kunci Cadangan'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Berkas: ${widget.filePath.split(Platform.pathSeparator).last}',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    key: const Key('restore-secret-password'),
                    label: const Text('Kata sandi admin'),
                    selected: !_useRecovery,
                    onSelected: (_) => setState(() => _useRecovery = false),
                  ),
                  ChoiceChip(
                    key: const Key('restore-secret-recovery'),
                    label: const Text('Kunci pemulihan'),
                    selected: _useRecovery,
                    onSelected: (_) => setState(() => _useRecovery = true),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              PasswordField(
                controller: _secret,
                key: ValueKey('restore-secret-$_useRecovery'),
                obscureByDefault: !_useRecovery,
                labelText: _useRecovery
                    ? 'Kunci pemulihan (25 karakter)'
                    : 'Kata sandi admin',
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 8),
              Text(kPrepareRestoreText, style: theme.textTheme.bodySmall),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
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
          key: const Key('restore-secret-submit'),
          onPressed: _submit,
          child: const Text('Periksa Cadangan'),
        ),
      ],
    );
  }
}

class _RestoreConfirmDialog extends StatefulWidget {
  const _RestoreConfirmDialog({
    required this.fileName,
    required this.manifest,
    required this.storeTimezone,
  });

  final String fileName;
  final BackupManifest manifest;
  final String storeTimezone;

  @override
  State<_RestoreConfirmDialog> createState() => _RestoreConfirmDialogState();
}

class _RestoreConfirmDialogState extends State<_RestoreConfirmDialog> {
  bool _acknowledged = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Ganti Data Toko?'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Data toko yang sekarang akan diganti dengan isi cadangan. '
                'Sebelum mengganti, aplikasi berusaha membuat cadangan '
                'pengaman.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              SelectableText('Berkas: ${widget.fileName}'),
              const SizedBox(height: 4),
              Text(
                'Dibuat: ${formatStoreDateTime(DateTime.tryParse(widget.manifest.createdAt), widget.storeTimezone)}',
              ),
              Text('Versi data: ${widget.manifest.userVersion}'),
              Text('Jumlah transaksi: ${widget.manifest.transactionCount}'),
              Text(
                'Ukuran data: ${formatFileSize(widget.manifest.snapshotBytes)}',
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                key: const Key('restore-confirm-checkbox'),
                value: _acknowledged,
                onChanged: (value) =>
                    setState(() => _acknowledged = value ?? false),
                title: const Text('Saya paham data toko saat ini akan diganti'),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('restore-confirm-submit'),
          onPressed: _acknowledged
              ? () => Navigator.of(context).pop(true)
              : null,
          child: const Text('Pulihkan Sekarang'),
        ),
      ],
    );
  }
}

class _SafetyBackupWarningDialog extends StatefulWidget {
  const _SafetyBackupWarningDialog({required this.message});

  final String message;

  @override
  State<_SafetyBackupWarningDialog> createState() =>
      _SafetyBackupWarningDialogState();
}

class _SafetyBackupWarningDialogState
    extends State<_SafetyBackupWarningDialog> {
  bool _acknowledged = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Cadangan Pengaman Gagal'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.message,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Kalau tetap dilanjutkan, data toko saat ini bisa hilang tanpa '
                'salinan pengaman. Sebaiknya batalkan, perbaiki dulu, lalu '
                'ulangi pemulihan.',
              ),
              const SizedBox(height: 10),
              CheckboxListTile(
                key: const Key('safety-acknowledge'),
                value: _acknowledged,
                onChanged: (value) =>
                    setState(() => _acknowledged = value ?? false),
                title: const Text(
                  'Saya sadar dan tetap ingin melanjutkan tanpa cadangan '
                  'pengaman',
                ),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('safety-cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('safety-proceed'),
          onPressed: _acknowledged
              ? () => Navigator.of(context).pop(true)
              : null,
          child: const Text('Lanjutkan'),
        ),
      ],
    );
  }
}
