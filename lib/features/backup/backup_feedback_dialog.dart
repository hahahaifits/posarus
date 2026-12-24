/// Popup umpan balik cadangan dengan indikator Material sederhana.
///
/// Tahap berjalan memakai `CircularProgressIndicator`, berhasil memakai ikon
/// `Icons.cloud_done_rounded` di dalam lencana bulat, dan gagal memakai
/// `Icons.cloud_off_rounded` merah. Tidak ada gambar awan hasil `CustomPaint`
/// maupun animasi melayang.
library;

import 'package:material_ui/material_ui.dart';

/// Tahap popup umpan balik cadangan.
enum BackupFeedbackStage {
  /// Sedang bekerja.
  running,

  /// Berhasil.
  success,

  /// Gagal.
  failure,
}

/// Pengendali isi popup dari luar dialog.
class BackupFeedbackController extends ChangeNotifier {
  BackupFeedbackController({required this.runningMessage});

  /// Pesan saat proses berjalan.
  final String runningMessage;

  BackupFeedbackStage _stage = BackupFeedbackStage.running;
  String? _message;
  List<String> _details = const <String>[];

  BackupFeedbackStage get stage => _stage;

  /// Pesan utama yang tampil di bawah indikator.
  String get message => _message ?? runningMessage;

  /// Rincian tambahan (mis. nama berkas cadangan).
  List<String> get details => _details;

  /// Memindahkan popup ke status berhasil.
  void succeed({String? message, List<String> details = const <String>[]}) {
    _stage = BackupFeedbackStage.success;
    _message = message;
    _details = details;
    notifyListeners();
  }

  /// Memindahkan popup ke status gagal dengan pesan ramah.
  void fail(String message) {
    _stage = BackupFeedbackStage.failure;
    _message = message;
    _details = const <String>[];
    notifyListeners();
  }
}

/// Menampilkan popup umpan balik cadangan yang dikendalikan [controller].
Future<void> showBackupFeedback(
  BuildContext context,
  BackupFeedbackController controller,
) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => BackupFeedbackDialog(controller: controller),
  );
}

/// Dialog umpan balik cadangan tanpa jalan keluar otomatis.
class BackupFeedbackDialog extends StatelessWidget {
  const BackupFeedbackDialog({super.key, required this.controller});

  final BackupFeedbackController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final stage = controller.stage;
        final running = stage == BackupFeedbackStage.running;
        return PopScope(
          canPop: !running,
          child: AlertDialog(
            key: const Key('backup-feedback-dialog'),
            title: Text(switch (stage) {
              BackupFeedbackStage.running => 'Membuat Cadangan',
              BackupFeedbackStage.success => 'Cadangan Berhasil',
              BackupFeedbackStage.failure => 'Cadangan Gagal',
            }, key: const Key('backup-feedback-title')),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(child: BackupStatusBadge(stage: stage)),
                  const SizedBox(height: 12),
                  Text(
                    controller.message,
                    key: const Key('backup-feedback-message'),
                    style: theme.textTheme.bodyMedium,
                  ),
                  for (final detail in controller.details) ...[
                    const SizedBox(height: 6),
                    SelectableText(detail, style: theme.textTheme.bodySmall),
                  ],
                ],
              ),
            ),
            actions: [
              if (running)
                TextButton(
                  key: const Key('backup-feedback-busy'),
                  onPressed: null,
                  child: const Text('Tunggu…'),
                )
              else
                FilledButton(
                  key: const Key('backup-feedback-close'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Tutup'),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Lencana bulat: spinner saat bekerja, centang hijau, atau awan merah.
class BackupStatusBadge extends StatelessWidget {
  const BackupStatusBadge({super.key, required this.stage});

  final BackupFeedbackStage stage;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (background, foreground) = switch (stage) {
      BackupFeedbackStage.running => (
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
      ),
      BackupFeedbackStage.success => (
        const Color(0xFFDDF3E0),
        const Color(0xFF2E7D32),
      ),
      BackupFeedbackStage.failure => (scheme.errorContainer, scheme.error),
    };
    return Container(
      width: 72,
      height: 72,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: background, shape: BoxShape.circle),
      child: switch (stage) {
        BackupFeedbackStage.running => const SizedBox(
          key: Key('backup-cloud-busy'),
          width: 28,
          height: 28,
          child: CircularProgressIndicator(strokeWidth: 3),
        ),
        BackupFeedbackStage.success => Icon(
          Icons.cloud_done_rounded,
          key: const Key('backup-cloud-check'),
          size: 36,
          color: foreground,
        ),
        BackupFeedbackStage.failure => Icon(
          Icons.cloud_off_rounded,
          key: const Key('backup-cloud-cross'),
          size: 36,
          color: foreground,
        ),
      },
    );
  }
}
