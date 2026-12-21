/// Layar pulihkan cadangan `.enc` tanpa sesi terbuka.
///
/// Dipakai dari layar awal (`auth_meta.json` belum ada) dan dari tautan kecil
/// di layar masuk. Bila database toko lama masih ada, layar meminta kata sandi
/// admin lama agar cadangan pengaman data sekarang bisa dibuat sebelum data
/// diganti.
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/crypto/recovery_key.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/store_backup_service.dart';
import '../common/keyboard_dismiss.dart';
import '../common/loading_texts.dart';
import '../common/password_field.dart';
import 'backup_controller.dart';
import 'backup_file_picker.dart';

class RestoreFromBackupScreen extends StatefulWidget {
  const RestoreFromBackupScreen({
    super.key,
    required this.paths,
    required this.onRestored,
    this.service,
    this.filePicker,
  });

  final AppDataPaths paths;

  /// Dipanggil setelah data berhasil dipulihkan; gate membaca ulang
  /// `auth_meta.json`.
  final VoidCallback onRestored;

  final StoreBackupService? service;

  /// Pemilih berkas `.enc`; di widget test diganti palsu agar tidak memanggil
  /// channel platform asli.
  final BackupFilePicker? filePicker;

  @override
  State<RestoreFromBackupScreen> createState() =>
      _RestoreFromBackupScreenState();
}

class _RestoreFromBackupScreenState extends State<RestoreFromBackupScreen> {
  late final StoreBackupService _service;
  late final BackupFilePicker _filePicker;
  StagedBackupFile? _stagedFile;
  final _packagePath = TextEditingController();
  final _secret = TextEditingController();
  final _activePassword = TextEditingController();
  List<BackupFileInfo> _files = const <BackupFileInfo>[];
  bool _useRecovery = false;
  bool _storeExists = false;
  bool _showSecret = false;
  bool _busy = false;
  String? _busyMessage;
  String? _error;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? StoreBackupService();
    _filePicker = widget.filePicker ?? PlatformBackupFilePicker();
    _detectStore();
    _loadFiles();
  }

  @override
  void dispose() {
    final staged = _stagedFile;
    _stagedFile = null;
    if (staged != null) {
      unawaited(staged.delete());
    }
    _packagePath.dispose();
    _secret.dispose();
    _activePassword.dispose();
    super.dispose();
  }

  Future<void> _detectStore() async {
    try {
      final db = File(widget.paths.databasePath);
      final exists = await db.exists() && await db.length() > 0;
      if (!mounted) {
        return;
      }
      setState(() => _storeExists = exists);
    } on FileSystemException {
      // Anggap belum ada data lama; pemulihan tetap bisa dicoba.
    }
  }

  Future<void> _loadFiles() async {
    try {
      final files = await _service.listBackupFiles(widget.paths);
      if (!mounted) {
        return;
      }
      setState(() {
        _files = files;
        if (_packagePath.text.trim().isEmpty && files.isNotEmpty) {
          _packagePath.text = files.first.path;
        }
      });
    } on StoreBackupException catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
      }
    }
  }

  /// Membuka pemilih berkas `.enc` lalu mengisi path dengan berkas sementara.
  ///
  /// Membatalkan dialog tidak menampilkan error dan tidak mengubah state.
  Future<void> _pickBackupFile() async {
    if (_busy) {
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
    if (!mounted) {
      await staged.delete();
      return;
    }
    final previous = _stagedFile;
    final picked = staged;
    _stagedFile = picked;
    setState(() {
      _packagePath.text = picked.path;
      _error = null;
    });
    if (previous != null) {
      await previous.delete();
    }
  }

  /// Menghapus berkas sementara pilihan pengguna setelah alur selesai.
  Future<void> _releaseStagedFile() async {
    final staged = _stagedFile;
    if (staged == null) {
      return;
    }
    _stagedFile = null;
    if (mounted && _packagePath.text.trim() == staged.path) {
      _packagePath.text = '';
    }
    await staged.delete();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    if (_busy) {
      return;
    }
    final path = _packagePath.text.trim();
    if (path.isEmpty) {
      setState(() => _error = 'Pilih berkas `.enc` atau tempel path-nya.');
      return;
    }
    final secretText = _secret.text;
    if (secretText.trim().isEmpty) {
      setState(() {
        _error = _useRecovery
            ? 'Isi kunci pemulihan cadangan dulu.'
            : 'Isi kata sandi admin cadangan dulu.';
      });
      return;
    }
    final recoveryKey = _useRecovery ? normalizeRecoveryKey(secretText) : null;
    if (_useRecovery && !isRecoveryKeyValid(recoveryKey!)) {
      setState(() {
        _error =
            'Kunci pemulihan harus 25 karakter, boleh dengan tanda hubung.';
      });
      return;
    }
    if (_storeExists && _activePassword.text.trim().isEmpty) {
      setState(() {
        _error =
            'Isi kata sandi admin data saat ini supaya data lama bisa '
            'dicadangkan dulu.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _busyMessage = kPrepareRestoreText;
    });
    RestorePreparation? preparation;
    try {
      preparation = await _service.prepareRestore(
        packagePath: path,
        adminPassword: _useRecovery ? null : secretText,
        recoveryKey: recoveryKey,
        paths: widget.paths,
      );
    } on StoreBackupException catch (error) {
      await _releaseStagedFile();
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
      await _releaseStagedFile();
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
      await _releaseStagedFile();
      return;
    }
    setState(() {
      _busy = false;
      _busyMessage = null;
    });

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _RestorePreviewDialog(
        preparation: preparation!,
        replacesExistingStore: _storeExists,
        storeTimezone: kDefaultStoreTimezone,
      ),
    );
    if (!mounted || confirmed != true) {
      preparation.dispose();
      await _releaseStagedFile();
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _busyMessage = _storeExists ? kApplyRestoreText : kApplyRestoreDataText;
    });
    try {
      final outcome = await _service.executeRestoreWithoutSession(
        paths: widget.paths,
        preparation: preparation,
        activeAdminPassword: _storeExists ? _activePassword.text : null,
      );
      preparation = null;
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
                const Text('Cadangan pengaman data lama:'),
                SelectableText(outcome.safetyBackupPath!),
              ],
              const SizedBox(height: 12),
              const Text('Masuk dengan kata sandi admin dari cadangan ini.'),
            ],
          ),
          actions: [
            FilledButton(
              key: const Key('pre-restore-done'),
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Masuk'),
            ),
          ],
        ),
      );
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop();
      widget.onRestored();
    } on StoreBackupException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _busyMessage = null;
        _error = error.message;
      });
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _busyMessage = null;
        _error = 'Pemulihan gagal. Coba lagi atau pilih berkas lain.';
      });
    } finally {
      preparation?.dispose();
      await _releaseStagedFile();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DismissKeyboard(
      child: Scaffold(
        appBar: AppBar(title: const Text('Pulihkan dari Cadangan')),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 780),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    'Pilih berkas cadangan `.enc` milik toko ini, dari perangkat '
                    'atau folder cadangan. Cadangan tetap terkunci walau disalin '
                    'ke perangkat lain.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  if (_busy) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                    Text(
                      _busyMessage ?? kWorkingText,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Card(
                      color: theme.colorScheme.errorContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          _error!,
                          key: const Key('pre-restore-error'),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Text(
                    'Berkas di folder cadangan',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  Card(
                    child: Column(
                      children: [
                        if (_files.isEmpty)
                          const ListTile(
                            title: Text(
                              'Folder cadangan belum berisi berkas `.enc`. '
                              'Tempel path berkas di bawah.',
                            ),
                          )
                        else
                          for (final file in _files)
                            ListTile(
                              key: Key('pre-restore-file-${file.name}'),
                              leading: const Icon(Icons.lock),
                              title: Text(file.name),
                              subtitle: Text(
                                '${formatFileSize(file.sizeBytes)} • '
                                '${formatStoreDateTime(file.modifiedAt.toUtc(), kDefaultStoreTimezone)}',
                              ),
                              selected: _packagePath.text.trim() == file.path,
                              onTap: _busy
                                  ? null
                                  : () => setState(() {
                                      _packagePath.text = file.path;
                                      _error = null;
                                    }),
                            ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('pre-restore-path'),
                    controller: _packagePath,
                    enabled: !_busy,
                    decoration: const InputDecoration(
                      labelText: 'Path berkas cadangan',
                      hintText: r'Contoh: D:\Cadangan\posarus_....enc',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      key: const Key('pre-restore-pick-file'),
                      onPressed: _busy ? null : _pickBackupFile,
                      icon: const Icon(Icons.folder_open),
                      label: const Text('Pilih berkas `.enc`'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        key: const Key('pre-restore-use-password'),
                        label: const Text('Kata sandi admin cadangan'),
                        selected: !_useRecovery,
                        onSelected: _busy
                            ? null
                            : (_) => setState(() {
                                _useRecovery = false;
                                _error = null;
                              }),
                      ),
                      ChoiceChip(
                        key: const Key('pre-restore-use-recovery'),
                        label: const Text('Kunci pemulihan'),
                        selected: _useRecovery,
                        onSelected: _busy
                            ? null
                            : (_) => setState(() {
                                _useRecovery = true;
                                _error = null;
                              }),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('pre-restore-secret'),
                    controller: _secret,
                    enabled: !_busy,
                    obscureText: !_useRecovery && !_showSecret,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: _useRecovery
                          ? 'Kunci pemulihan (25 karakter)'
                          : 'Kata sandi admin cadangan',
                      border: const OutlineInputBorder(),
                      suffixIcon: _useRecovery
                          ? null
                          : IconButton(
                              key: const Key('pre-restore-secret-visibility'),
                              tooltip: _showSecret
                                  ? 'Sembunyikan kata sandi'
                                  : 'Tampilkan kata sandi',
                              onPressed: () =>
                                  setState(() => _showSecret = !_showSecret),
                              icon: Icon(
                                _showSecret
                                    ? Icons.visibility_off
                                    : Icons.visibility,
                              ),
                            ),
                    ),
                  ),
                  if (_storeExists) ...[
                    const SizedBox(height: 12),
                    PasswordField(
                      controller: _activePassword,
                      fieldKey: const Key('pre-restore-active-password'),
                      enabled: !_busy,
                      labelText: 'Kata sandi admin data saat ini',
                      helperText:
                          'Dipakai untuk membuat cadangan pengaman sebelum data '
                          'diganti.',
                    ),
                  ],
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    key: const Key('pre-restore-submit'),
                    onPressed: _busy ? null : _submit,
                    icon: const Icon(Icons.restore),
                    label: Text(_busy ? 'Memulihkan...' : 'Periksa & Pulihkan'),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _storeExists
                        ? 'Data toko yang sekarang diganti dengan isi cadangan. '
                              'Cadangan pengaman dibuat lebih dulu bila memungkinkan.'
                        : 'Belum ada data toko di perangkat ini, jadi cadangan '
                              'langsung dipasang.',
                    style: theme.textTheme.bodySmall,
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

class _RestorePreviewDialog extends StatefulWidget {
  const _RestorePreviewDialog({
    required this.preparation,
    required this.replacesExistingStore,
    required this.storeTimezone,
  });

  final RestorePreparation preparation;
  final bool replacesExistingStore;
  final String storeTimezone;

  @override
  State<_RestorePreviewDialog> createState() => _RestorePreviewDialogState();
}

class _RestorePreviewDialogState extends State<_RestorePreviewDialog> {
  bool _acknowledged = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final manifest = widget.preparation.manifest;
    return AlertDialog(
      title: const Text('Pulihkan Data dari Cadangan?'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText('Berkas: ${widget.preparation.fileName}'),
              const SizedBox(height: 4),
              Text(
                'Dibuat: ${formatStoreDateTime(DateTime.tryParse(manifest.createdAt), widget.storeTimezone)}',
              ),
              Text('Versi data: ${manifest.userVersion}'),
              Text('Jumlah transaksi: ${manifest.transactionCount}'),
              Text('Ukuran data: ${formatFileSize(manifest.snapshotBytes)}'),
              const SizedBox(height: 10),
              Text(
                widget.replacesExistingStore
                    ? 'Data toko yang sekarang akan diganti. Cadangan pengaman '
                          'dibuat lebih dulu bila memungkinkan.'
                    : 'Cadangan ini akan menjadi data toko di perangkat ini.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                key: const Key('pre-restore-acknowledge'),
                value: _acknowledged,
                onChanged: (value) =>
                    setState(() => _acknowledged = value ?? false),
                title: const Text('Saya yakin ingin memulihkan cadangan ini'),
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
          key: const Key('pre-restore-confirm'),
          onPressed: _acknowledged
              ? () => Navigator.of(context).pop(true)
              : null,
          child: const Text('Pulihkan Sekarang'),
        ),
      ],
    );
  }
}
