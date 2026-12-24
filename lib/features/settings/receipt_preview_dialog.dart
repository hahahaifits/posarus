/// Pratinjau struk gambar dari layar Pengaturan.
///
/// Memakai templat yang sama dengan struk asli, jadi warna aksen, judul, urutan
/// identitas, dan catatan kaki langsung terlihat sebelum disimpan.
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../pos/receipt_image.dart';

/// Dialog pratinjau PNG struk dengan data contoh.
class ReceiptPreviewDialog extends StatefulWidget {
  const ReceiptPreviewDialog({
    super.key,
    required this.data,
    this.renderImage = renderReceiptPng,
  });

  /// Isi gambar yang akan dipratinjau.
  final ReceiptImageData data;

  /// Pembuat PNG; diganti pada tes.
  final ReceiptImageRenderer renderImage;

  @override
  State<ReceiptPreviewDialog> createState() => _ReceiptPreviewDialogState();
}

class _ReceiptPreviewDialogState extends State<ReceiptPreviewDialog> {
  Uint8List? _png;
  String? _error;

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
      setState(() => _error = 'Pratinjau struk gagal dibuat.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final png = _png;
    return AlertDialog(
      key: const Key('receipt-preview-dialog'),
      title: const Text('Pratinjau struk'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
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
                      key: const Key('receipt-preview-png'),
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                    ),
                  ),
                )
              else if (_error != null)
                Text(
                  _error!,
                  key: const Key('receipt-preview-error'),
                  style: TextStyle(color: theme.colorScheme.error),
                )
              else
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: CircularProgressIndicator()),
                ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          key: const Key('receipt-preview-close'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Tutup'),
        ),
      ],
    );
  }
}
