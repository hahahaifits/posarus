/// Dialog struk pembayaran: ringkasan, bagikan gambar struk, dan salin teks.
library;

import 'package:material_ui/material_ui.dart';

import '../products/money_format.dart';
import 'pos_controller.dart';
import 'receipt_image.dart';
import 'receipt_image_share.dart';
import 'receipt_share.dart';
import 'receipt_text.dart';

/// Struk setelah pembayaran berhasil.
///
/// Hanya ada **satu** aksi berbagi: **Bagikan** merender struk menjadi PNG
/// lalu langsung membuka lembar berbagi sistem (WhatsApp, Telegram, email, dan
/// seterusnya) tanpa dialog pratinjau atau isian nomor. Tombol **Salin struk**
/// tetap ada sebagai cadangan bila gambar gagal dibuat/dibagikan.
class ReceiptDialog extends StatefulWidget {
  const ReceiptDialog({
    super.key,
    required this.receipt,
    required this.imageData,
    this.copyText = copyTextToClipboard,
    this.renderImage = renderReceiptPng,
    this.shareImage = shareReceiptImage,
  });

  /// Ringkasan transaksi yang baru dibayar.
  final PosReceipt receipt;

  /// Isi gambar struk, termasuk template tampilan dari Pengaturan.
  final ReceiptImageData imageData;

  /// Penyalin teks; diganti pada tes agar tidak menyentuh papan klip nyata.
  final TextCopier copyText;

  /// Pembuat PNG; diganti pada tes agar tidak merender di mesin uji.
  final ReceiptImageRenderer renderImage;

  /// Pembagi gambar; diganti pada tes agar tidak membuka lembar berbagi.
  final ReceiptImageSharer shareImage;

  @override
  State<ReceiptDialog> createState() => _ReceiptDialogState();
}

class _ReceiptDialogState extends State<ReceiptDialog> {
  late final String _receiptText = buildReceiptText(
    storeName: widget.imageData.storeName,
    receipt: widget.receipt,
  );
  String? _feedback;
  bool _feedbackIsError = false;
  bool _busy = false;

  String get _imageCaption {
    final name = widget.imageData.storeName.trim();
    final invoice = widget.imageData.invoiceNumber;
    return name.isEmpty ? 'Struk $invoice' : 'Struk $invoice - $name';
  }

  Future<void> _share() async {
    if (_busy) {
      return;
    }
    setState(() {
      _busy = true;
      _feedback = null;
    });
    final result = await shareReceiptData(
      data: widget.imageData,
      caption: _imageCaption,
      renderImage: widget.renderImage,
      shareImage: widget.shareImage,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _feedbackIsError = !result.shared && !result.cancelled;
      _feedback = result.message;
    });
  }

  Future<void> _copy() async {
    await widget.copyText(_receiptText);
    if (!mounted) return;
    setState(() {
      _feedbackIsError = false;
      _feedback = 'Struk disalin ke papan klip.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final receipt = widget.receipt;
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Struk Pembayaran'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(receipt.invoiceNumber, style: theme.textTheme.titleSmall),
              const Divider(),
              for (final line in receipt.lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text('${line.productName} (${line.unitName})'),
                      ),
                      Text('${line.qty} x ${formatRupiah(line.unitPrice)}'),
                      const SizedBox(width: 8),
                      Text(formatRupiah(line.lineTotal)),
                    ],
                  ),
                ),
              const Divider(),
              _AmountRow(
                label: 'Total',
                value: formatRupiah(receipt.totalAmount),
                emphasize: true,
              ),
              _AmountRow(
                label: 'Dibayar',
                value: formatRupiah(receipt.paidAmount),
              ),
              _AmountRow(
                label: 'Kembalian',
                value: formatRupiah(receipt.changeAmount),
                emphasize: true,
              ),
              if (receipt.stockShortage) ...[
                const SizedBox(height: 8),
                Text(
                  'Peringatan: stok produk ini tercatat minus. Periksa stok '
                  'fisik lewat opname.',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ],
              if (_feedback != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _feedback!,
                    key: const Key('receipt-feedback'),
                    style: _feedbackIsError
                        ? TextStyle(color: theme.colorScheme.error)
                        : null,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton.icon(
          key: const Key('receipt-copy'),
          onPressed: _copy,
          icon: const Icon(Icons.copy_outlined),
          label: const Text('Salin struk'),
        ),
        FilledButton.tonalIcon(
          key: const Key('receipt-share'),
          onPressed: _busy ? null : _share,
          icon: const Icon(Icons.share_outlined),
          label: Text(_busy ? 'Menyiapkan…' : 'Bagikan'),
        ),
        FilledButton(
          key: const Key('receipt-done'),
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Selesai'),
        ),
      ],
    );
  }
}

class _AmountRow extends StatelessWidget {
  const _AmountRow({
    required this.label,
    required this.value,
    this.emphasize = false,
  });

  final String label;
  final String value;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final style = emphasize
        ? Theme.of(context).textTheme.titleMedium
        : Theme.of(context).textTheme.bodyMedium;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(value, style: style),
        ],
      ),
    );
  }
}
