/// Layar scan barcode: kamera tetap terbuka dan setiap barcode masuk keranjang.
///
/// Kamera hanya ditutup lewat tombol **Selesai**. Cooldown per barcode
/// ([kContinuousScanCooldown]) mencegah barang yang tertahan di depan kamera
/// terhitung berkali-kali, tetapi scan ulang setelah jeda menambah qty +1 pada
/// baris yang sama.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../domain/queries/product_queries.dart';
import '../../domain/services/pos_service.dart';
import '../common/barcode_scan_sheet.dart';
import '../products/money_format.dart';
import 'pos_cart_dialogs.dart';
import 'pos_controller.dart';

/// Jeda minimum sebelum barcode yang sama boleh menambah qty lagi.
const Duration kContinuousScanCooldown = Duration(milliseconds: 1200);

/// Status senter untuk tombol di layar scan barcode.
enum ScanTorchState { unavailable, off, on }

/// Sumber kamera layar scan barcode; dapat diganti fake pada tes.
abstract class ContinuousScanCamera {
  /// Handler untuk setiap barcode mentah yang terbaca.
  set onDetect(ValueChanged<String>? handler);

  /// Pratinjau kamera.
  Widget buildPreview(BuildContext context);

  /// Status senter saat ini.
  ValueListenable<ScanTorchState> get torch;

  /// Menyalakan/mematikan senter.
  Future<void> toggleTorch();

  /// Menghentikan kamera tanpa membuang controller.
  Future<void> stop();

  /// Membuang controller kamera.
  Future<void> dispose();
}

/// Kamera `mobile_scanner` dengan `DetectionSpeed.normal`.
///
/// `normal` dipakai (bukan `noDuplicates`) supaya barcode yang sama masih
/// dilaporkan lagi; pembatasan jumlah scan dilakukan oleh cooldown di layar.
class MobileScannerContinuousCamera implements ContinuousScanCamera {
  MobileScannerContinuousCamera() {
    _controller = MobileScannerController(
      formats: kBarcodeScanFormats,
      detectionSpeed: DetectionSpeed.normal,
      returnImage: false,
    );
    _controller.addListener(_syncTorch);
  }

  late final MobileScannerController _controller;
  final ValueNotifier<ScanTorchState> _torch = ValueNotifier<ScanTorchState>(
    ScanTorchState.off,
  );
  ValueChanged<String>? _onDetect;

  @override
  set onDetect(ValueChanged<String>? handler) => _onDetect = handler;

  @override
  ValueListenable<ScanTorchState> get torch => _torch;

  void _syncTorch() {
    _torch.value = switch (_controller.value.torchState) {
      TorchState.on => ScanTorchState.on,
      TorchState.off || TorchState.auto => ScanTorchState.off,
      TorchState.unavailable => ScanTorchState.unavailable,
    };
  }

  @override
  Widget buildPreview(BuildContext context) {
    return MobileScanner(
      controller: _controller,
      onDetect: (capture) {
        final handler = _onDetect;
        if (handler == null) return;
        for (final barcode in capture.barcodes) {
          final value = barcode.rawValue?.trim();
          if (value == null || value.isEmpty) continue;
          handler(value);
        }
      },
      errorBuilder: (context, error) => _ScanErrorView(error: error),
      placeholderBuilder: (_) => const ColoredBox(
        color: Colors.black,
        child: Center(child: CircularProgressIndicator()),
      ),
    );
  }

  @override
  Future<void> toggleTorch() async {
    try {
      await _controller.toggleTorch();
    } catch (_) {
      // Senter tidak tersedia pada sebagian perangkat; abaikan.
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _controller.stop();
    } catch (_) {
      // Kamera mungkin sudah berhenti; abaikan.
    }
  }

  @override
  Future<void> dispose() async {
    _controller.removeListener(_syncTorch);
    _torch.dispose();
    try {
      await _controller.dispose();
    } catch (_) {
      // Controller yang belum pernah start bisa gagal dibuang; abaikan.
    }
  }
}

/// Layar scan barcode: kamera di atas, keranjang ringkas di bawah.
class ContinuousScanScreen extends StatefulWidget {
  const ContinuousScanScreen({
    super.key,
    required this.controller,
    required this.service,
    this.camera,
    this.now,
  });

  /// Keranjang yang sama dengan layar Kasir; isinya dipertahankan saat ditutup.
  final PosController controller;

  /// Layanan baca katalog (barcode -> produk + satuan).
  final PosService service;

  /// Kamera pengganti untuk tes; `null` = kamera asli.
  final ContinuousScanCamera? camera;

  /// Sumber waktu untuk cooldown; `null` = `DateTime.now`.
  final DateTime Function()? now;

  @override
  State<ContinuousScanScreen> createState() => _ContinuousScanScreenState();
}

enum _FeedbackKind { success, warning, notFound }

final class _ScanFeedback {
  const _ScanFeedback({required this.kind, required this.message});

  final _FeedbackKind kind;
  final String message;
}

class _ContinuousScanScreenState extends State<ContinuousScanScreen> {
  late final ContinuousScanCamera _camera;
  late final DateTime Function() _now;
  final Map<String, DateTime> _lastSeen = <String, DateTime>{};
  _ScanFeedback? _feedback;

  @override
  void initState() {
    super.initState();
    _camera = widget.camera ?? MobileScannerContinuousCamera();
    _now = widget.now ?? DateTime.now;
    _camera.onDetect = _onDetect;
  }

  @override
  void dispose() {
    _camera.onDetect = null;
    unawaited(_camera.dispose());
    super.dispose();
  }

  Future<void> _finish() async {
    await _camera.stop();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  void _onDetect(String rawValue) {
    final code = rawValue.trim();
    if (code.isEmpty) return;
    final now = _now();
    final last = _lastSeen[code];
    if (last != null && now.difference(last) < kContinuousScanCooldown) {
      return;
    }
    _lastSeen[code] = now;

    final product = widget.service.findByBarcode(code);
    if (product == null) {
      unawaited(HapticFeedback.heavyImpact());
      _setFeedback(
        const _ScanFeedback(
          kind: _FeedbackKind.notFound,
          message: 'Barcode tidak ditemukan',
        ),
      );
      return;
    }
    final unit = _unitForBarcode(product, code);
    if (unit == null) {
      unawaited(HapticFeedback.heavyImpact());
      _setFeedback(
        const _ScanFeedback(
          kind: _FeedbackKind.notFound,
          message: 'Produk tidak punya satuan.',
        ),
      );
      return;
    }
    final blocked = widget.controller.addProduct(product, unit);
    if (blocked != null) {
      unawaited(HapticFeedback.heavyImpact());
      _setFeedback(
        _ScanFeedback(kind: _FeedbackKind.notFound, message: blocked),
      );
      return;
    }
    unawaited(HapticFeedback.mediumImpact());
    final line = _lineFor(product.id, unit.id);
    final stock = line == null ? null : widget.controller.stockFor(line);
    _setFeedback(
      _ScanFeedback(
        kind: stock != null && stock.isShort
            ? _FeedbackKind.warning
            : _FeedbackKind.success,
        message:
            '${product.name} × ${line?.qty ?? 1} | '
            '${stock?.label ?? 'stok -'}',
      ),
    );
  }

  void _setFeedback(_ScanFeedback feedback) {
    if (!mounted) return;
    setState(() => _feedback = feedback);
  }

  PosCartLine? _lineFor(String productId, String unitId) {
    for (final line in widget.controller.lines) {
      if (line.productId == productId && line.productUnitId == unitId) {
        return line;
      }
    }
    return null;
  }

  ProductUnitRow? _unitForBarcode(ProductCatalogRow product, String barcode) {
    for (final unit in product.units) {
      if (unit.barcode == barcode) return unit;
    }
    return product.baseUnit;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan barcode'),
        actions: [
          TextButton(
            key: const Key('continuous-scan-done'),
            onPressed: _finish,
            child: const Text('Selesai'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(flex: 3, child: _buildCameraArea(context)),
            Expanded(flex: 2, child: _buildCartPanel(context)),
          ],
        ),
      ),
    );
  }

  Widget _buildCameraArea(BuildContext context) {
    final feedback = _feedback;
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(
          color: Colors.black,
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(16),
            ),
            child: _camera.buildPreview(context),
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
        Positioned(
          top: 8,
          right: 8,
          child: ValueListenableBuilder<ScanTorchState>(
            valueListenable: _camera.torch,
            builder: (context, torch, _) => Material(
              color: Colors.black45,
              shape: const CircleBorder(),
              child: IconButton(
                key: const Key('continuous-scan-torch'),
                tooltip: 'Senter',
                color: Colors.white,
                onPressed: torch == ScanTorchState.unavailable
                    ? null
                    : () => unawaited(_camera.toggleTorch()),
                icon: Icon(
                  torch == ScanTorchState.on ? Icons.flash_on : Icons.flash_off,
                ),
              ),
            ),
          ),
        ),
        if (feedback != null)
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: _buildFeedback(context, feedback),
          ),
      ],
    );
  }

  Widget _buildFeedback(BuildContext context, _ScanFeedback feedback) {
    final theme = Theme.of(context);
    final (Color background, Color foreground) = switch (feedback.kind) {
      _FeedbackKind.success => (const Color(0xFF1B5E20), Colors.white),
      _FeedbackKind.warning => (
        const Color(0xFFFFF3CD),
        const Color(0xFF8A5A00),
      ),
      _FeedbackKind.notFound => (
        theme.colorScheme.error,
        theme.colorScheme.onError,
      ),
    };
    return Container(
      key: const Key('continuous-scan-feedback'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        feedback.message,
        key: const Key('continuous-scan-feedback-text'),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: foreground,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildCartPanel(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      elevation: 8,
      child: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final lines = widget.controller.lines;
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${widget.controller.itemCount} item',
                        key: const Key('continuous-scan-item-count'),
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    Text(
                      formatRupiah(widget.controller.total),
                      key: const Key('continuous-scan-total'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: lines.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            'Keranjang masih kosong. Arahkan kamera ke barcode '
                            'untuk menambah item.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        itemCount: lines.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, index) =>
                            _buildCartRow(context, index),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildCartRow(BuildContext context, int index) {
    final theme = Theme.of(context);
    final line = widget.controller.lines[index];
    final stock = widget.controller.stockFor(line);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  line.productName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
                Text(
                  '${line.unitName} • ${formatRupiah(line.unitPrice)} • '
                  '${stock.label}',
                  key: Key('continuous-stock-$index'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: stock.isShort ? theme.colorScheme.error : null,
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            key: Key('continuous-qty-$index'),
            onPressed: widget.controller.isBusy
                ? null
                : () => showPosLineQtyDialog(context, widget.controller, index),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              minimumSize: const Size(44, 44),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text('${line.qty}'),
          ),
          Text(formatRupiah(line.lineTotal), style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}

class _ScanErrorView extends StatelessWidget {
  const _ScanErrorView({required this.error});

  final MobileScannerException error;

  @override
  Widget build(BuildContext context) {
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
            ],
          ),
        ),
      ),
    );
  }
}
