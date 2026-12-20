/// Layar Cadangan / Backup: buat `.enc`, status terakhir, dan pulihkan aman.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/utils/clock.dart';
import '../../domain/backup/backup_manifest.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/store_backup_service.dart';
import 'backup_controller.dart';

class BackupScreen extends StatefulWidget {
  const BackupScreen({
    super.key,
    required this.session,
    required this.paths,
    required this.onRestoreComplete,
    this.controller,
    this.service,
    this.clock,
  });

  final AppSession session;
  final AppDataPaths paths;
  final VoidCallback onRestoreComplete;
  final BackupController? controller;
  final StoreBackupService? service;
  final Clock? clock;

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  late final BackupController _controller;
  late final bool _ownsController;
  final _manualPath = TextEditingController();
  bool _busy = false;
  String? _busyMessage;
  String? _error;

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
    _controller.addListener(_onChanged);
    _controller.refresh();
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    if (_ownsController) {
      _controller.dispose();
    }
    _manualPath.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _createBackup() async {
    final outcome = await _controller.createBackup();
    if (!mounted || outcome == null) {
      return;
    }
    final summary = outcome.result.manifest;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cadangan Berhasil'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Simpan berkas ini di tempat aman. Berkas cadangan tetap '
                'terkunci walau disalin ke komputer lain.',
              ),
              const SizedBox(height: 12),
              SelectableText('Nama: ${outcome.file.name}'),
              const SizedBox(height: 4),
              SelectableText('Folder: ${widget.paths.backupDirectoryPath}'),
              const SizedBox(height: 8),
              Text('Ukuran: ${formatFileSize(outcome.file.sizeBytes)}'),
              Text(
                'Dibuat: ${formatStoreDateTime(DateTime.tryParse(summary.createdAt), _controller.profile?.storeTimezone ?? widget.session.storeTimezone)}',
              ),
              Text('Versi data: ${summary.userVersion}'),
              Text('Jumlah transaksi: ${summary.transactionCount}'),
            ],
          ),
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

  Future<void> _restoreFromPath(String path) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) {
      setState(() => _error = 'Ketik atau tempel path berkas `.enc` dulu.');
      return;
    }
    await _restoreFlow(trimmed);
  }

  Future<void> _restoreFlow(String path) async {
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
      _busyMessage =
          'Memeriksa cadangan dan membuka kuncinya... Di HP bisa sekitar '
          '15-20 detik. Jangan tutup aplikasi.';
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
        _busyMessage =
            'Membuat cadangan pengaman lalu memulihkan data... Di HP bisa '
            'sekitar 15-20 detik. Jangan tutup aplikasi.';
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final profile = _controller.profile;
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
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_busy) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Text(
                _busyMessage ?? 'Sedang bekerja... jangan tutup aplikasi.',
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
                  child: Text(_error!),
                ),
              ),
              const SizedBox(height: 12),
            ],
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Cadangan Terakhir',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      profile?.lastBackupAt == null
                          ? 'Belum pernah membuat cadangan.'
                          : 'Waktu: ${formatStoreDateTime(profile!.lastBackupAt, profile.storeTimezone)}',
                    ),
                    if (profile?.lastBackupFile != null) ...[
                      const SizedBox(height: 4),
                      Text('Berkas: ${profile!.lastBackupFile}'),
                    ],
                    if (_controller.needsBackupWarning) ...[
                      const SizedBox(height: 10),
                      Text(
                        profile?.lastBackupAt == null
                            ? 'Buat cadangan pertama supaya data warung aman '
                                  'kalau perangkat rusak atau hilang.'
                            : 'Cadangan terakhir sudah lebih dari 7 hari. '
                                  'Sebaiknya buat cadangan baru sekarang.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ],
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
            Text('Pulihkan Cadangan', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              'Pilih berkas `.enc` di folder cadangan, atau tempel path berkas '
              'yang Anda salin dari tempat lain.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Card(
              child: Column(
                children: [
                  if (_controller.files.isEmpty)
                    const ListTile(
                      title: Text('Belum ada berkas cadangan di folder ini.'),
                    )
                  else
                    for (final file in _controller.files)
                      ListTile(
                        leading: Icon(
                          file.isPreRestore ? Icons.shield : Icons.lock,
                        ),
                        title: Text(file.name),
                        subtitle: Text(
                          '${formatFileSize(file.sizeBytes)} • '
                          '${formatStoreDateTime(file.modifiedAt.toUtc(), profile?.storeTimezone ?? widget.session.storeTimezone)}${file.isPreRestore ? ' • cadangan pengaman' : ''}',
                        ),
                        trailing: OutlinedButton(
                          key: Key('backup-restore-${file.name}'),
                          onPressed: _busy
                              ? null
                              : () => _restoreFlow(file.path),
                          child: const Text('Pulihkan'),
                        ),
                      ),
                ],
              ),
            ),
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
                    OutlinedButton.icon(
                      key: const Key('backup-manual-restore'),
                      onPressed: _busy
                          ? null
                          : () => _restoreFromPath(_manualPath.text),
                      icon: const Icon(Icons.folder_open),
                      label: const Text('Pulihkan dari Path Ini'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Pemulihan selalu menutup aplikasi lebih dulu, membuat cadangan '
              'pengaman, lalu mengganti data toko. Setelah selesai Anda masuk '
              'kembali dengan kata sandi admin dari cadangan tersebut.',
              style: theme.textTheme.bodySmall,
            ),
          ],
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
              TextField(
                controller: _secret,
                obscureText: !_useRecovery,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: _useRecovery
                      ? 'Kunci pemulihan (25 karakter)'
                      : 'Kata sandi admin',
                  border: const OutlineInputBorder(),
                ),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 8),
              Text(
                'Pemeriksaan kunci bisa sekitar 15-20 detik di HP. '
                'Jangan tutup aplikasi.',
                style: theme.textTheme.bodySmall,
              ),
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
