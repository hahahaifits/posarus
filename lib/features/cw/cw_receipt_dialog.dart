/// Dialog struk `C&W`: ringkasan penjualan lokal + satu aksi berbagi gambar.
///
/// Identitas toko dan tampilan struk ikut paket katalog dari `O&A`, jadi gambar
/// `C&W` sama dengan struk `O&A` (nama toko, alamat, kontak, catatan kaki).
library;

import 'package:material_ui/material_ui.dart';

import '../pos/receipt_image.dart';
import '../pos/receipt_image_share.dart';
import '../pos/receipt_share.dart';
import '../products/money_format.dart';

/// Struk setelah penjualan kasir tersimpan di antrean lokal.
///
/// Sama seperti `O&A`, hanya ada **satu** aksi berbagi: **Bagikan** merender
/// PNG lalu membuka lembar berbagi sistem.
class CwReceiptDialog extends StatefulWidget {
  const CwReceiptDialog({
    super.key,
    required this.data,
    required this.caption,
    this.renderImage = renderReceiptPng,
    this.shareImage = shareReceiptImage,
  });

  /// Isi gambar struk yang akan dibagikan.
  final ReceiptImageData data;

  /// Teks pendek yang ikut dikirim bersama gambar.
  final String caption;

  /// Pembuat PNG; diganti pada tes agar tidak merender di mesin uji.
  final ReceiptImageRenderer renderImage;

  /// Pembagi gambar; diganti pada tes agar tidak membuka lembar berbagi.
  final ReceiptImageSharer shareImage;

  @override
  State<CwReceiptDialog> createState() => _CwReceiptDialogState();
}

class _CwReceiptDialogState extends State<CwReceiptDialog> {
  String? _feedback;
  bool _feedbackIsError = false;
  bool _busy = false;

  Future<void> _share() async {
    if (_busy) {
      return;
    }
    setState(() {
      _busy = true;
      _feedback = null;
    });
    final result = await shareReceiptData(
      data: widget.data,
      caption: widget.caption,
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final data = widget.data;
    return AlertDialog(
      key: const Key('cw-pos-receipt'),
      title: const Text('Penjualan tersimpan'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Invoice: ${data.invoiceNumber}'),
          Text('Total: ${formatRupiah(data.totalAmount)}'),
          Text('Kembalian: ${formatRupiah(data.changeAmount)}'),
          const SizedBox(height: 8),
          const Text(
            'Transaksi baru masuk buku besar setelah paket dikirim dan '
            'Tutup Buku dikonfirmasi Admin di O&A.',
          ),
          if (_feedback != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _feedback!,
                key: const Key('cw-pos-receipt-feedback'),
                style: _feedbackIsError
                    ? TextStyle(color: theme.colorScheme.error)
                    : null,
              ),
            ),
        ],
      ),
      actions: [
        TextButton.icon(
          key: const Key('cw-pos-receipt-share'),
          onPressed: _busy ? null : _share,
          icon: const Icon(Icons.share_outlined),
          label: Text(_busy ? 'Menyiapkan…' : 'Bagikan'),
        ),
        FilledButton(
          key: const Key('cw-pos-receipt-done'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Tutup'),
        ),
      ],
    );
  }
}
