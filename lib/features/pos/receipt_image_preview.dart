/// Pratinjau gambar struk dan tombol bagi ke WhatsApp.
///
/// Dipakai aplikasi `O&A` (POS) maupun `C&W` (kasir) agar templat struk dan
/// alur berbagi hanya ada di satu tempat.
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'receipt_image.dart';
import 'receipt_image_share.dart';

/// Membuka dialog pratinjau gambar struk.
Future<void> showReceiptImagePreview(
  BuildContext context, {
  required ReceiptImageData data,
  required String caption,
  ReceiptImageRenderer renderImage = renderReceiptPng,
  ReceiptImageSharer shareImage = shareReceiptImage,
  String? fileName,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => ReceiptImagePreviewDialog(
      data: data,
      caption: caption,
      renderImage: renderImage,
      shareImage: shareImage,
      fileName: fileName,
    ),
  );
}

/// Dialog pratinjau PNG struk beserta tombol berbagi.
class ReceiptImagePreviewDialog extends StatefulWidget {
  const ReceiptImagePreviewDialog({
    super.key,
    required this.data,
    required this.caption,
    this.renderImage = renderReceiptPng,
    this.shareImage = shareReceiptImage,
    this.fileName,
  });

  final ReceiptImageData data;

  /// Teks pendek yang ikut dikirim bersama gambar.
  final String caption;

  final ReceiptImageRenderer renderImage;
  final ReceiptImageSharer shareImage;

  /// Nama berkas; baku mengikuti nomor invoice.
  final String? fileName;

  @override
  State<ReceiptImagePreviewDialog> createState() =>
      _ReceiptImagePreviewDialogState();
}

class _ReceiptImagePreviewDialogState extends State<ReceiptImagePreviewDialog> {
  Uint8List? _png;
  String? _error;
  String? _feedback;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _render();
  }

  Future<void> _render() async {
    try {
      final png = await widget.renderImage(widget.data);
      if (!mounted) return;
      setState(() => _png = png);
    } on Exception {
      if (!mounted) return;
      setState(() => _error = 'Gambar struk gagal dibuat.');
    }
  }

  Future<void> _share() async {
    final png = _png;
    if (png == null || _busy) {
      return;
    }
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      final result = await widget.shareImage(
        pngBytes: png,
        fileName:
            widget.fileName ?? receiptPngFileName(widget.data.invoiceNumber),
        caption: widget.caption,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _feedback = result.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _feedback = 'Gambar struk gagal dibagikan.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final png = _png;
    return AlertDialog(
      key: const Key('receipt-image-preview'),
      title: const Text('Pratinjau struk gambar'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Periksa gambar, lalu bagikan ke WhatsApp pelanggan.'),
              const SizedBox(height: 12),
              if (png != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: theme.colorScheme.outlineVariant,
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Image.memory(
                      png,
                      key: const Key('receipt-image-preview-png'),
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                    ),
                  ),
                )
              else if (_error != null)
                Text(
                  _error!,
                  key: const Key('receipt-image-error'),
                  style: TextStyle(color: theme.colorScheme.error),
                )
              else
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: CircularProgressIndicator()),
                ),
              if (_feedback != null) ...[
                const SizedBox(height: 12),
                Text(_feedback!, key: const Key('receipt-image-feedback')),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('receipt-image-close'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Tutup'),
        ),
        FilledButton.icon(
          key: const Key('receipt-image-share'),
          onPressed: png == null || _busy ? null : _share,
          icon: const Icon(Icons.share_outlined),
          label: Text(_busy ? 'Menyiapkan…' : 'Bagikan'),
        ),
      ],
    );
  }
}
