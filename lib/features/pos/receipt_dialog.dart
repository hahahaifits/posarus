/// Dialog struk pembayaran: ringkasan, gambar struk, kirim WhatsApp, dan salin
/// teks.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/utils/phone_norm.dart';
import '../products/money_format.dart';
import 'pos_controller.dart';
import 'receipt_image.dart';
import 'receipt_image_preview.dart';
import 'receipt_image_share.dart';
import 'wa_receipt.dart';

/// Struk setelah pembayaran berhasil.
///
/// Nomor WhatsApp diisi manual per transaksi (tidak disimpan ke DB) lalu
/// dinormalkan lewat [normalizePhoneNumber] sebelum membuka `wa.me`. Selain
/// teks, kasir dapat membuka **Pratinjau struk gambar** (PNG) lalu membagikan
/// gambarnya lewat lembar berbagi Android/Windows. Bila WhatsApp tidak
/// terpasang atau tautan gagal dibuka, kasir diarahkan memakai tombol
/// "Salin struk" yang tidak butuh dependensi apa pun.
class ReceiptDialog extends StatefulWidget {
  const ReceiptDialog({
    super.key,
    required this.storeName,
    required this.receipt,
    this.cashierName,
    this.footer = '',
    this.printedAtLabel,
    this.openUrl = openExternalUrl,
    this.copyText = copyTextToClipboard,
    this.renderImage = renderReceiptPng,
    this.shareImage = shareReceiptImage,
  });

  /// Nama toko dari `settings` untuk judul struk.
  final String storeName;

  /// Ringkasan transaksi yang baru dibayar.
  final PosReceipt receipt;

  /// Nama kasir yang tampil di gambar struk, bila diisi.
  final String? cashierName;

  /// Catatan kaki struk dari `settings`, bila diisi.
  final String footer;

  /// Label tanggal cetak pada gambar struk, mis. `23 Des 2026 11:32`.
  final String? printedAtLabel;

  /// Pembuka tautan; diganti pada tes agar tidak membuka aplikasi luar.
  final ExternalUrlOpener openUrl;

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
  final _phone = TextEditingController();
  late final String _receiptText = buildWhatsAppReceipt(
    storeName: widget.storeName,
    receipt: widget.receipt,
  );
  String? _phoneError;
  String? _feedback;
  bool _feedbackIsError = false;

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _sendWhatsApp() async {
    final phone = normalizePhoneNumber(_phone.text);
    if (phone == null) {
      setState(() {
        _phoneError = 'Nomor WhatsApp belum valid. Contoh: 0812-3456-7890.';
        _feedback = null;
      });
      return;
    }
    setState(() => _phoneError = null);
    final uri = buildWhatsAppUri(phone: phone, text: _receiptText);
    if (!isWhatsAppLinkWithinLimit(uri)) {
      setState(() {
        _feedbackIsError = true;
        _feedback =
            'Struk terlalu panjang untuk tautan WhatsApp. '
            'Gunakan "Salin struk" lalu tempel di chat.';
      });
      return;
    }
    final opened = await widget.openUrl(uri);
    if (!mounted) return;
    setState(() {
      _feedbackIsError = !opened;
      _feedback = opened
          ? 'Struk dibuka di WhatsApp.'
          : 'WhatsApp tidak dapat dibuka. Salin struk lalu tempel manual.';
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

  String get _imageCaption {
    final name = widget.storeName.trim();
    final invoice = widget.receipt.invoiceNumber;
    return name.isEmpty ? 'Struk $invoice' : 'Struk $invoice - $name';
  }

  void _openImagePreview() {
    final receipt = widget.receipt;
    showReceiptImagePreview(
      context,
      data: ReceiptImageData(
        storeName: widget.storeName,
        invoiceNumber: receipt.invoiceNumber,
        lines: [
          for (final line in receipt.lines)
            ReceiptImageLine(
              productName: line.productName,
              unitName: line.unitName,
              qty: line.qty,
              unitPrice: line.unitPrice,
              lineTotal: line.lineTotal,
            ),
        ],
        totalAmount: receipt.totalAmount,
        paidAmount: receipt.paidAmount,
        changeAmount: receipt.changeAmount,
        cashierName: widget.cashierName,
        footer: widget.footer,
        printedAtLabel: widget.printedAtLabel,
      ),
      caption: _imageCaption,
      renderImage: widget.renderImage,
      shareImage: widget.shareImage,
    );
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
              const SizedBox(height: 16),
              TextField(
                key: const Key('wa-phone'),
                controller: _phone,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: 'Nomor WhatsApp (opsional)',
                  hintText: '0812-3456-7890',
                  helperText: 'Nomor hanya dipakai sekali dan tidak disimpan.',
                  errorText: _phoneError,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) {
                  if (_phoneError != null) {
                    setState(() => _phoneError = null);
                  }
                },
              ),
              if (_feedback != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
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
        TextButton.icon(
          key: const Key('receipt-image'),
          onPressed: _openImagePreview,
          icon: const Icon(Icons.image_outlined),
          label: const Text('Gambar'),
        ),
        FilledButton.tonalIcon(
          key: const Key('receipt-wa'),
          onPressed: _sendWhatsApp,
          icon: const Icon(Icons.send_outlined),
          label: const Text('Kirim via WhatsApp'),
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
