/// Riwayat penjualan lokal `C&W` hari ini, dibuka dari pojok kanan atas layar
/// kasir (pola yang sama dengan `O&A`).
///
/// Tata letak kartu, halaman **Rincian**, tombol **Salin Struk** dan
/// **Bagikan Struk**, serta paginasi 50 baris mengikuti layar Riwayat `O&A`.
/// Data berasal dari [CwPosFacade] dan hilang sendiri setelah katalog berikutnya
/// diterima.
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/services/cw_pos_facade.dart';
import '../pos/receipt_image.dart';
import '../pos/receipt_share.dart';
import '../pos/receipt_text.dart';
import '../products/money_format.dart';

/// Riwayat penjualan lokal satu hari kerja pada berkas temp kasir.
class CwHistoryScreen extends StatefulWidget {
  const CwHistoryScreen({
    super.key,
    required this.facade,
    required this.staffId,
    this.copyText = copyTextToClipboard,
  });

  final CwPosFacade facade;
  final String staffId;

  /// Penyalin struk; tes boleh menggantinya agar tidak memakai papan klip OS.
  final TextCopier copyText;

  @override
  State<CwHistoryScreen> createState() => _CwHistoryScreenState();
}

class _CwHistoryScreenState extends State<CwHistoryScreen> {
  /// Riwayat dipaginasi 50 baris per halaman, terbaru ke terlama.
  static const int _pageSize = 50;

  List<CwLocalSale> _sales = const <CwLocalSale>[];
  String _businessDate = '';
  String? _error;
  bool _busy = false;
  int _page = 1;

  int get _pageCount =>
      _sales.isEmpty ? 1 : ((_sales.length - 1) ~/ _pageSize) + 1;

  List<CwLocalSale> get _pageSales {
    final start = (_page - 1) * _pageSize;
    if (start >= _sales.length) return const <CwLocalSale>[];
    final end = start + _pageSize;
    return _sales.sublist(start, end > _sales.length ? _sales.length : end);
  }

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload({int? page}) {
    try {
      final businessDate = widget.facade.businessDateNow();
      final sales = widget.facade.salesForBusinessDate(businessDate);
      final pageCount = sales.isEmpty ? 1 : ((sales.length - 1) ~/ _pageSize) + 1;
      var target = page ?? _page;
      if (target > pageCount) target = pageCount;
      if (target < 1) target = 1;
      setState(() {
        _sales = sales;
        _businessDate = businessDate;
        _page = target;
        _error = null;
      });
    } on CwPosFacadeException catch (error) {
      setState(() {
        _sales = const <CwLocalSale>[];
        _page = 1;
        _error = error.message;
      });
    }
  }

  void _goToPage(int page) {
    if (page == _page || page < 1 || page > _pageCount) return;
    setState(() => _page = page);
  }

  /// Nomor halaman yang tampil; `null` berarti elipsis.
  ///
  /// Sampai 6 halaman, semua nomor tampil. Lebih dari itu, hanya halaman
  /// pertama, terakhir, dan jendela di sekitar halaman aktif.
  List<int?> _visiblePages() {
    if (_pageCount <= 6) {
      return [for (var page = 1; page <= _pageCount; page++) page];
    }
    final pages = <int?>{1, _pageCount};
    for (var page = _page - 1; page <= _page + 1; page++) {
      if (page >= 1 && page <= _pageCount) pages.add(page);
    }
    final sorted = pages.whereType<int>().toList()..sort();
    final result = <int?>[];
    for (var index = 0; index < sorted.length; index++) {
      if (index > 0 && sorted[index] - sorted[index - 1] > 1) {
        result.add(null);
      }
      result.add(sorted[index]);
    }
    return result;
  }

  Future<void> _voidSale(CwLocalSale sale) async {
    final reason = await _askVoidReason(sale);
    if (reason == null || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.facade.voidSale(
        staffId: widget.staffId,
        voidRefId: sale.eventId,
        reason: reason,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      _reload();
    } on CwPosFacadeException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    }
  }
  Future<String?> _askVoidReason(CwLocalSale sale) async {
    var reason = 'Salah input';
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('cw-pos-void-dialog'),
        title: Text('Void ${sale.invoiceNumber}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Void hanya berlaku untuk penjualan hari kerja yang sama dan '
              'tetap ditinjau Admin saat Tutup Buku.',
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const Key('cw-pos-void-reason'),
              initialValue: reason,
              autofocus: true,
              maxLength: 120,
              onChanged: (value) => reason = value,
              decoration: const InputDecoration(
                labelText: 'Alasan void',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            key: const Key('cw-pos-void-cancel'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            key: const Key('cw-pos-void-confirm'),
            onPressed: () {
              final text = reason.trim();
              if (text.isEmpty) {
                return;
              }
              Navigator.of(context).pop(text);
            },
            child: const Text('Void'),
          ),
        ],
      ),
    );
    if (mounted) {
      FocusScope.of(context).unfocus();
    }
    final trimmed = result?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    return trimmed;
  }

  /// Rincian transaksi: item, total, dibayar, kembalian, status.
  ///
  /// Layar lebar menampilkan dialog terpusat (maks. 600 px), bukan bottom sheet
  /// selebar penuh.
  Future<void> _openDetails(CwLocalSale sale) async {
    FocusScope.of(context).unfocus();
    if (MediaQuery.sizeOf(context).width >= 700) {
      await showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: _CwHistoryDetailsSheet(
              facade: widget.facade,
              sale: sale,
              copyText: widget.copyText,
            ),
          ),
        ),
      );
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _CwHistoryDetailsSheet(
        facade: widget.facade,
        sale: sale,
        copyText: widget.copyText,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Riwayat Transaksi')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: Column(
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Text(
                      _error!,
                      key: const Key('cw-pos-history-error'),
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                Expanded(
                  child: RepaintBoundary(
                    child: _sales.isEmpty
                        ? ListView(
                            padding: const EdgeInsets.all(16),
                            children: const [
                              Text('Belum ada penjualan lokal hari ini.'),
                            ],
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.all(16),
                            itemCount: _pageSales.length + 1,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (context, index) {
                              if (index == 0) {
                                return Text(
                                  'Penjualan hari ini ($_businessDate)',
                                  key: const Key('cw-pos-history-date'),
                                  style: theme.textTheme.titleMedium,
                                );
                              }
                              return _buildHistoryItem(
                                context,
                                _pageSales[index - 1],
                              );
                            },
                          ),
                  ),
                ),
                if (_pageCount > 1) _buildPaginationBar(context, theme),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Baris navigasi halaman: Prev, nomor halaman, Next.
  Widget _buildPaginationBar(BuildContext context, ThemeData theme) {
    final pages = _visiblePages();
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                key: const Key('cw-history-page-prev'),
                tooltip: 'Halaman sebelumnya',
                onPressed: _page > 1 ? () => _goToPage(_page - 1) : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final page in pages)
                        if (page == null)
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 4),
                            child: Text('...'),
                          )
                        else
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: page == _page
                                ? FilledButton(
                                    key: Key('cw-history-page-$page'),
                                    onPressed: null,
                                    child: Text('$page'),
                                  )
                                : TextButton(
                                    key: Key('cw-history-page-$page'),
                                    onPressed: () => _goToPage(page),
                                    child: Text('$page'),
                                  ),
                          ),
                    ],
                  ),
                ),
              ),
              IconButton(
                key: const Key('cw-history-page-next'),
                tooltip: 'Halaman berikutnya',
                onPressed: _page < _pageCount
                    ? () => _goToPage(_page + 1)
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHistoryItem(BuildContext context, CwLocalSale sale) {
    return _buildHistoryCard(context, sale);
  }

  Widget _buildHistoryCard(BuildContext context, CwLocalSale sale) {
    final theme = Theme.of(context);
    return Card(
      key: Key('cw-pos-sale-${sale.invoiceNumber}'),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: sale.voided
              ? theme.colorScheme.errorContainer
              : theme.colorScheme.primaryContainer,
          child: Icon(sale.voided ? Icons.undo : Icons.receipt_long),
        ),
        title: Text(sale.invoiceNumber),
        subtitle: Text(
          '${_timeLabel(sale.createdAt)} • ${sale.lines.length} item • '
          '${formatRupiah(sale.totalAmount)}',
        ),
        onTap: () => _openDetails(sale),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              key: Key('cw-pos-details-${sale.invoiceNumber}'),
              tooltip: 'Rincian',
              onPressed: () => _openDetails(sale),
              icon: const Icon(Icons.receipt_long),
            ),
            if (sale.voided)
              const Chip(
                label: Text('Void'),
                visualDensity: VisualDensity.compact,
              )
            else
              TextButton(
                key: Key('cw-pos-void-${sale.invoiceNumber}'),
                onPressed: _busy ? null : () => _voidSale(sale),
                child: const Text('Void'),
              ),
          ],
        ),
      ),
    );
  }

  String _timeLabel(String iso) {
    final parsed = DateTime.tryParse(iso);
    if (parsed == null) return iso;
    final local = parsed.toLocal();
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }
}

/// Rincian satu penjualan lokal `C&W`, termasuk salin dan bagikan struk.
class _CwHistoryDetailsSheet extends StatefulWidget {
  const _CwHistoryDetailsSheet({
    required this.facade,
    required this.sale,
    required this.copyText,
  });

  final CwPosFacade facade;
  final TextCopier copyText;
  final CwLocalSale sale;

  @override
  State<_CwHistoryDetailsSheet> createState() => _CwHistoryDetailsSheetState();
}

class _CwHistoryDetailsSheetState extends State<_CwHistoryDetailsSheet> {
  String? _feedback;
  bool _feedbackIsError = false;
  bool _shareBusy = false;

  CwLocalSale get _sale => widget.sale;

  String get _statusLabel => _sale.voided ? 'Void' : 'Selesai';

  ReceiptImageData _imageData() {
    final identity = widget.facade.receiptIdentity;
    final template = widget.facade.receiptTemplate;
    final parsed = DateTime.tryParse(_sale.createdAt)?.toLocal();
    return ReceiptImageData(
      storeName: widget.facade.storeName,
      storeAddress: identity.address,
      storePhone: identity.phone,
      storeEmail: identity.email,
      storeLink: identity.link,
      invoiceNumber: _sale.invoiceNumber,
      lines: [
        for (final line in _sale.lines)
          ReceiptImageLine(
            productName: line.productName,
            unitName: line.unitName,
            qty: line.qty,
            unitPrice: line.unitPrice,
            lineTotal: line.lineTotal,
          ),
      ],
      totalAmount: _sale.totalAmount,
      paidAmount: _sale.paidAmount,
      changeAmount: _sale.changeAmount,
      footer: identity.footer,
      printedAtLabel: parsed == null ? null : formatReceiptDateLabel(parsed),
      accentColor: template.accentColor,
      title: template.effectiveTitle,
      headerFields: template.headerFields,
      metaOrder: template.metaOrder,
      footerFields: template.footerFields,
      logoBase64: template.logoBase64,
      blockOrder: template.blockOrder,
      fontFamily: template.fontFamily,
      fontSize: template.fontSize,
      bold: template.bold,
      italic: template.italic,
      alignment: template.alignment,
      dividerStyle: template.dividerStyle,
      sectionSpacing: template.sectionSpacing,
    );
  }

  Future<void> _copyReceipt() async {
    final text = buildReceiptTextFromItems(
      storeName: widget.facade.storeName,
      invoiceNumber: _sale.invoiceNumber,
      items: [
        for (final line in _sale.lines)
          ReceiptTextItem(
            productName: line.productName,
            unitName: line.unitName,
            qty: line.qty,
            unitPrice: line.unitPrice,
            lineTotal: line.lineTotal,
          ),
      ],
      totalAmount: _sale.totalAmount,
      paidAmount: _sale.paidAmount,
      changeAmount: _sale.changeAmount,
    );
    try {
      await widget.copyText(text);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _feedbackIsError = true;
        _feedback = 'Struk gagal disalin. Coba lagi.';
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _feedbackIsError = false;
      _feedback = 'Struk disalin ke papan klip.';
    });
  }

  Future<void> _shareReceipt() async {
    if (_shareBusy) return;
    setState(() {
      _shareBusy = true;
      _feedback = null;
    });
    final result = await shareReceiptData(
      data: _imageData(),
      caption: 'Struk ${_sale.invoiceNumber}',
    );
    if (!mounted) return;
    setState(() {
      _shareBusy = false;
      _feedbackIsError = !result.shared && !result.cancelled;
      _feedback = result.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Rincian ${_sale.invoiceNumber}',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              '${_timeLabel(_sale.createdAt)} • Status: $_statusLabel',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            for (final line in _sale.lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Expanded(child: Text(line.productName)),
                    const SizedBox(width: 8),
                    Text('${line.qty} ${line.unitName}'),
                    const SizedBox(width: 8),
                    Text(formatRupiah(line.lineTotal)),
                  ],
                ),
              ),
            const Divider(height: 24),
            _AmountRow(label: 'Total', value: formatRupiah(_sale.totalAmount)),
            _AmountRow(label: 'Dibayar', value: formatRupiah(_sale.paidAmount)),
            _AmountRow(
              label: 'Kembalian',
              value: formatRupiah(_sale.changeAmount),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextButton.icon(
                    key: const Key('cw-history-copy-receipt'),
                    onPressed: _copyReceipt,
                    icon: const Icon(Icons.copy_outlined),
                    label: const Text('Salin Struk'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    key: const Key('cw-history-share-receipt'),
                    onPressed: _shareBusy ? null : _shareReceipt,
                    icon: const Icon(Icons.share_outlined),
                    label: Text(_shareBusy ? 'Menyiapkan…' : 'Bagikan Struk'),
                  ),
                ),
              ],
            ),
            if (_feedback != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _feedback!,
                  key: const Key('cw-history-receipt-feedback'),
                  style: _feedbackIsError
                      ? TextStyle(color: theme.colorScheme.error)
                      : null,
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _timeLabel(String iso) {
    final parsed = DateTime.tryParse(iso);
    if (parsed == null) return iso;
    final local = parsed.toLocal();
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }
}

class _AmountRow extends StatelessWidget {
  const _AmountRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
          Text(value, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}
