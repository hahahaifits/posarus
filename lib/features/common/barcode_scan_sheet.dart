/// Pemindai barcode kamera untuk Android.
///
/// Pemanggil bertanggung jawab menampilkan tombol hanya di Android. Pemindai
/// USB/Enter di Windows tetap memakai kolom teks yang sudah ada.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Pembuka pemindai barcode. Dapat diganti implementasi palsu pada tes widget.
typedef BarcodeScanLauncher = Future<String?> Function(BuildContext context);

/// Format barcode yang dipakai pemindai kamera (lembar satuan dan layar scan).
const List<BarcodeFormat> kBarcodeScanFormats = <BarcodeFormat>[
  BarcodeFormat.ean13,
  BarcodeFormat.ean8,
  BarcodeFormat.upcA,
  BarcodeFormat.upcE,
  BarcodeFormat.code128,
  BarcodeFormat.qrCode,
];

/// Membuka lembar pemindai dan mengembalikan barcode pertama yang terbaca.
///
/// Mengembalikan `null` bila pengguna menutup lembar tanpa memindai.
Future<String?> showBarcodeScanSheet(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (_) => const BarcodeScanSheet(),
  );
}

/// Lembar kamera dengan pratinjau, bingkai bidik, dan tombol senter.
class BarcodeScanSheet extends StatefulWidget {
  const BarcodeScanSheet({super.key});

  @override
  State<BarcodeScanSheet> createState() => _BarcodeScanSheetState();
}

class _BarcodeScanSheetState extends State<BarcodeScanSheet> {
  late final MobileScannerController _controller;
  bool _handled = false;

  @override
  void initState() {
    super.initState();
    _controller = MobileScannerController(
      formats: kBarcodeScanFormats,
      detectionSpeed: DetectionSpeed.noDuplicates,
      returnImage: false,
    );
  }

  @override
  void dispose() {
    unawaited(_controller.dispose());
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue?.trim();
      if (value == null || value.isEmpty) continue;
      _handled = true;
      unawaited(_finish(value));
      return;
    }
  }

  Future<void> _finish(String value) async {
    await _stopCamera();
    if (!mounted) return;
    Navigator.of(context).pop(value);
  }

  Future<void> _close() async {
    _handled = true;
    await _stopCamera();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _stopCamera() async {
    try {
      await _controller.stop();
    } catch (_) {
      // Kamera mungkin sudah berhenti; hasil scan tetap dipakai.
    }
  }

  Future<void> _toggleTorch() async {
    try {
      await _controller.toggleTorch();
    } catch (_) {
      // Senter tidak tersedia pada sebagian perangkat; abaikan.
    }
  }

  Widget _buildError(BuildContext context, MobileScannerException error) {
    final message = switch (error.errorCode) {
      MobileScannerErrorCode.permissionDenied =>
        'Izin kamera ditolak. Aktifkan izin kamera untuk Posarus di '
            'pengaturan Android, lalu coba lagi.',
      MobileScannerErrorCode.unsupported =>
        'Perangkat ini tidak memiliki kamera yang bisa dipakai.',
      _ => 'Kamera gagal dibuka. Tutup lalu coba lagi.',
    };
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.camera_alt_outlined,
                color: Colors.white70,
                size: 40,
              ),
              const SizedBox(height: 12),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white),
              ),
              const SizedBox(height: 16),
              FilledButton.tonal(onPressed: _close, child: const Text('Tutup')),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.68,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 4, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Scan Barcode',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                ValueListenableBuilder<MobileScannerState>(
                  valueListenable: _controller,
                  builder: (context, state, _) {
                    final torch = state.torchState;
                    return IconButton(
                      key: const Key('barcode-scan-torch'),
                      tooltip: 'Senter',
                      onPressed: torch == TorchState.unavailable
                          ? null
                          : _toggleTorch,
                      icon: Icon(
                        torch == TorchState.on
                            ? Icons.flash_on
                            : Icons.flash_off,
                      ),
                    );
                  },
                ),
                IconButton(
                  key: const Key('barcode-scan-close'),
                  tooltip: 'Tutup',
                  onPressed: _close,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    MobileScanner(
                      controller: _controller,
                      onDetect: _onDetect,
                      errorBuilder: _buildError,
                      placeholderBuilder: (_) => const ColoredBox(
                        color: Colors.black,
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    ),
                    IgnorePointer(
                      child: Center(
                        child: Container(
                          width: 260,
                          height: 150,
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.white70, width: 2),
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: Text(
              'Arahkan kamera ke barcode. Hasil akan langsung dipakai.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
