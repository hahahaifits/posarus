/// Popup umpan balik cadangan: awan beranimasi + panah naik, lalu centang
/// hijau saat berhasil atau awan merah + silang saat gagal.
///
/// Popup tidak menutup aplikasi dan tidak hilang sendiri; pengguna menutupnya
/// lewat tombol **Tutup** setelah membaca ringkasan.
library;

import 'package:material_ui/material_ui.dart';

/// Tahap popup umpan balik cadangan.
enum BackupFeedbackStage {
  /// Sedang bekerja: awan netral + panah naik berulang.
  running,

  /// Berhasil: awan hijau + centang.
  success,

  /// Gagal: awan merah + silang.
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

  /// Pesan utama yang tampil di bawah animasi.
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
            title: Text(
              switch (stage) {
                BackupFeedbackStage.running => 'Membuat Cadangan',
                BackupFeedbackStage.success => 'Cadangan Berhasil',
                BackupFeedbackStage.failure => 'Cadangan Gagal',
              },
              key: const Key('backup-feedback-title'),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: BackupCloudIndicator(
                      key: const Key('backup-feedback-cloud'),
                      stage: stage,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    controller.message,
                    key: const Key('backup-feedback-message'),
                    style: theme.textTheme.bodyMedium,
                  ),
                  for (final detail in controller.details) ...[
                    const SizedBox(height: 6),
                    SelectableText(
                      detail,
                      style: theme.textTheme.bodySmall,
                    ),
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

/// Awan beranimasi: panah naik berulang, centang hijau, atau silang merah.
class BackupCloudIndicator extends StatefulWidget {
  const BackupCloudIndicator({super.key, required this.stage});

  final BackupFeedbackStage stage;

  @override
  State<BackupCloudIndicator> createState() => _BackupCloudIndicatorState();
}

class _BackupCloudIndicatorState extends State<BackupCloudIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void initState() {
    super.initState();
    if (widget.stage == BackupFeedbackStage.running) {
      _loop.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant BackupCloudIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.stage == BackupFeedbackStage.running) {
      if (!_loop.isAnimating) {
        _loop.repeat();
      }
    } else if (_loop.isAnimating) {
      _loop.stop();
      _loop.value = 0;
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    super.dispose();
  }

  Color _cloudColor(ColorScheme scheme) => switch (widget.stage) {
    BackupFeedbackStage.running => scheme.primary,
    BackupFeedbackStage.success => const Color(0xFF2E7D32),
    BackupFeedbackStage.failure => scheme.error,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = _cloudColor(scheme);
    return SizedBox(
      width: 168,
      height: 132,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: 96,
            child: CustomPaint(painter: _CloudPainter(color)),
          ),
          if (widget.stage == BackupFeedbackStage.running)
            Positioned(
              top: 6,
              child: AnimatedBuilder(
                animation: _loop,
                builder: (context, child) {
                  final t = Curves.easeInOut.transform(_loop.value);
                  return Transform.translate(
                    offset: Offset(0, -14 * t),
                    child: Opacity(opacity: 0.35 + 0.65 * (1 - t), child: child),
                  );
                },
                child: Icon(
                  Icons.arrow_upward_rounded,
                  size: 34,
                  color: color,
                ),
              ),
          ),
          Positioned(
            bottom: 26,
            child: Icon(
              switch (widget.stage) {
                BackupFeedbackStage.running => Icons.cloud_upload_outlined,
                BackupFeedbackStage.success => Icons.check_rounded,
                BackupFeedbackStage.failure => Icons.close_rounded,
              },
              key: Key(
                switch (widget.stage) {
                  BackupFeedbackStage.running => 'backup-cloud-arrow',
                  BackupFeedbackStage.success => 'backup-cloud-check',
                  BackupFeedbackStage.failure => 'backup-cloud-cross',
                },
              ),
              size: 40,
              color: widget.stage == BackupFeedbackStage.running
                  ? color
                  : Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

class _CloudPainter extends CustomPainter {
  const _CloudPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color.withValues(alpha: 0.20);
    final edge = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    final w = size.width;
    final h = size.height;
    final base = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.06, h * 0.46, w * 0.88, h * 0.44),
      Radius.circular(h * 0.22),
    );
    final path = Path()
      ..addRRect(base)
      ..addOval(Rect.fromCircle(center: Offset(w * 0.30, h * 0.52), radius: h * 0.22))
      ..addOval(Rect.fromCircle(center: Offset(w * 0.52, h * 0.34), radius: h * 0.26))
      ..addOval(Rect.fromCircle(center: Offset(w * 0.74, h * 0.52), radius: h * 0.19));
    canvas.drawPath(path, paint);
    canvas.drawPath(path, edge);
  }

  @override
  bool shouldRepaint(covariant _CloudPainter oldDelegate) =>
      oldDelegate.color != color;
}
