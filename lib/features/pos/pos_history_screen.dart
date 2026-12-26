/// Halaman Riwayat transaksi kasir (dibuka dari ikon di AppBar Kasir).
///
/// Daftar transaksi memakai `RepaintBoundary`. Di perangkat sentuh, kartu bisa
/// digeser (swipe) dua arah: satu arah membuka rincian, arah lain meminta void.
/// Di desktop tersedia tombol **Rincian** eksplisit dan menu klik kanan; swipe
/// hanya pelengkap sentuh dan tidak dipasang di desktop.
library;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/queries/pos_queries.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/domain_errors.dart';
import '../../domain/services/pos_service.dart';
import '../auth/staff_pin_dialog.dart';
import '../common/keyboard_dismiss.dart';
import '../products/money_format.dart';
import 'pos_controller.dart';
import 'receipt_image.dart';
import 'receipt_share.dart';
import 'receipt_text.dart';

class PosHistoryScreen extends StatefulWidget {
  const PosHistoryScreen({super.key, required this.session, this.service});

  final AppSession session;
  final PosService? service;

  @override
  State<PosHistoryScreen> createState() => _PosHistoryScreenState();
}

class _PosHistoryScreenState extends State<PosHistoryScreen> {
  late final PosService _service;
  List<PosTransactionRow> _history = const [];
  String? _historyError;
  bool _voidBusy = false;

  /// Riwayat dipaginasi 50 baris per halaman, terbaru ke terlama.
  static const int _pageSize = 50;
  int _page = 1;
  int _pageCount = 1;

  /// Swipe hanya untuk platform sentuh; desktop memakai tombol/menu eksplisit.
  bool get _isTouchPlatform =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? PosService(session: widget.session);
    _loadHistory();
  }

  void _loadHistory({int? page}) {
    try {
      final total = _service.transactionCount();
      final pageCount = total == 0 ? 1 : ((total - 1) ~/ _pageSize) + 1;
      var target = page ?? _page;
      if (target > pageCount) target = pageCount;
      if (target < 1) target = 1;
      final history = _service.recentTransactions(
        limit: _pageSize,
        offset: (target - 1) * _pageSize,
      );
      setState(() {
        _page = target;
        _pageCount = pageCount;
        _history = history;
        _historyError = null;
      });
    } catch (error) {
      setState(() {
        _historyError = error is PosServiceException
            ? error.message
            : 'Riwayat transaksi tidak dapat dibaca.';
      });
    }
  }

  void _goToPage(int page) {
    if (page == _page || page < 1 || page > _pageCount) return;
    _loadHistory(page: page);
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

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// Rincian transaksi: item, total, dibayar, kembalian, status.
  ///
  /// Layar lebar menampilkan dialog terpusat (maks. 600 px), bukan bottom sheet
  /// selebar penuh.
  Future<void> _openDetails(PosTransactionRow row) async {
    FocusScope.of(context).unfocus();
    if (MediaQuery.sizeOf(context).width >= 700) {
      await showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: _HistoryDetailsSheet(service: _service, row: row),
          ),
        ),
      );
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _HistoryDetailsSheet(service: _service, row: row),
    );
  }

  /// Menu klik kanan kartu riwayat.
  Future<void> _showRowMenu(
    PosTransactionRow row,
    Offset globalPosition,
  ) async {
    final overlay = Overlay.of(context).context.findRenderObject();
    if (overlay is! RenderBox) return;
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        globalPosition & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        const PopupMenuItem<String>(
          key: Key('history-menu-details'),
          value: 'details',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.receipt_long),
            title: Text('Rincian'),
          ),
        ),
        if (row.status == 'completed')
          const PopupMenuItem<String>(
            key: Key('history-menu-void'),
            value: 'void',
            child: ListTile(
              dense: true,
              leading: Icon(Icons.undo),
              title: Text('Void'),
            ),
          ),
      ],
    );
    if (!mounted || selected == null) return;
    if (selected == 'void') {
      await _voidTransaction(row);
    } else {
      await _openDetails(row);
    }
  }

  Future<void> _voidTransaction(PosTransactionRow row) async {
    if (_voidBusy || row.status != 'completed') return;
    final reason = await _askVoidReason(row);
    if (reason == null || !mounted) return;
    final adminName = _service.adminName;
    if (adminName == null) {
      _showMessage('Admin aktif tidak ditemukan. Masuk ulang sebagai admin.');
      return;
    }
    final verified = await showStaffPinDialog(
      context,
      staffName: adminName,
      onVerify: _service.verifyAdminPin,
    );
    if (mounted) {
      FocusScope.of(context).unfocus();
    }
    if (!verified || !mounted) return;
    setState(() => _voidBusy = true);
    try {
      _service.voidTransaction(
        transactionId: row.transactionId,
        reason: reason,
      );
      if (!mounted) return;
      _showMessage('Transaksi ${row.invoiceNumber} berhasil di-void.');
      _loadHistory();
    } on DomainException catch (error) {
      if (!mounted) return;
      _showMessage(error.message);
    } catch (_) {
      if (!mounted) return;
      _showMessage('Void gagal disimpan. Coba lagi.');
    } finally {
      if (mounted) setState(() => _voidBusy = false);
    }
  }

  Future<String?> _askVoidReason(PosTransactionRow row) async {
    var text = 'Salah input';
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Void ${row.invoiceNumber}?'),
        content: TextFormField(
          key: const Key('void-reason-input'),
          initialValue: text,
          autofocus: true,
          maxLength: 120,
          onChanged: (value) => text = value,
          decoration: const InputDecoration(
            labelText: 'Alasan void',
            border: OutlineInputBorder(),
          ),
          onFieldSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(text),
            child: const Text('Lanjut'),
          ),
        ],
      ),
    );
    final trimmed = reason?.trim() ?? '';
    if (mounted) {
      FocusScope.of(context).unfocus();
    }
    if (trimmed.isEmpty) {
      _showMessage('Alasan void wajib diisi.');
      return null;
    }
    return trimmed;
  }

  String _timeLabel(String iso) {
    final parsed = DateTime.tryParse(iso);
    if (parsed == null) return iso;
    final local = parsed.toLocal();
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  @override
  Widget build(BuildContext context) {
    return DismissKeyboard(
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Riwayat Transaksi'),
          actions: [
            IconButton(
              tooltip: 'Muat ulang',
              onPressed: _loadHistory,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(child: _buildBody(context)),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);
    if (_historyError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _historyError!,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ),
      );
    }
    if (_history.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Belum ada transaksi. Transaksi yang selesai akan muncul di sini.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge,
          ),
        ),
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 980),
        child: Column(
          children: [
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async => _loadHistory(),
                child: RepaintBoundary(
                  child: ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: _history.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) =>
                        _buildHistoryItem(context, _history[index]),
                  ),
                ),
              ),
            ),
            if (_pageCount > 1)
              _buildPaginationBar(context, theme),
          ],
        ),
      ),
    );
  }

  /// Baris navigasi halaman: Prev, nomor halaman, Next.
  ///
  /// Hanya tampil saat transaksi lebih dari satu halaman. Prev nonaktif di
  /// halaman pertama, Next nonaktif di halaman terakhir, dan halaman aktif
  /// ditandai.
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
                key: const Key('history-page-prev'),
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
                                    key: Key('history-page-$page'),
                                    onPressed: null,
                                    child: Text('$page'),
                                  )
                                : TextButton(
                                    key: Key('history-page-$page'),
                                    onPressed: () => _goToPage(page),
                                    child: Text('$page'),
                                  ),
                          ),
                    ],
                  ),
                ),
              ),
              IconButton(
                key: const Key('history-page-next'),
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

  Widget _buildHistoryItem(BuildContext context, PosTransactionRow row) {
    final theme = Theme.of(context);
    final canVoid = row.status == 'completed';
    final card = _buildHistoryCard(context, row);
    if (!_isTouchPlatform) {
      return card;
    }
    return Dismissible(
      key: ValueKey('history-swipe-${row.transactionId}'),
      direction: DismissDirection.horizontal,
      // Sengaja `false`: kartu tidak hilang dari daftar, hanya membuka
      // rincian atau dialog void.
      confirmDismiss: (direction) async {
        if (direction == DismissDirection.startToEnd) {
          await _openDetails(row);
        } else if (canVoid) {
          await _voidTransaction(row);
        } else {
          await _openDetails(row);
        }
        return false;
      },
      background: _SwipeHint(
        icon: Icons.receipt_long,
        label: 'Cek Rincian Riwayat',
        alignment: Alignment.centerLeft,
        color: theme.colorScheme.primaryContainer,
      ),
      secondaryBackground: _SwipeHint(
        icon: Icons.undo,
        label: canVoid ? 'Void' : 'Cek Rincian Riwayat',
        alignment: Alignment.centerRight,
        color: canVoid
            ? theme.colorScheme.errorContainer
            : theme.colorScheme.primaryContainer,
      ),
      child: card,
    );
  }

  Widget _buildHistoryCard(BuildContext context, PosTransactionRow row) {
    final theme = Theme.of(context);
    return GestureDetector(
      onSecondaryTapDown: (details) =>
          _showRowMenu(row, details.globalPosition),
      child: Card(
        child: ListTile(
          leading: CircleAvatar(
            backgroundColor: row.isVoided
                ? theme.colorScheme.errorContainer
                : theme.colorScheme.primaryContainer,
            child: Icon(row.isVoided ? Icons.undo : Icons.receipt_long),
          ),
          title: Text(row.invoiceNumber),
          subtitle: Text(
            '${_timeLabel(row.createdAt)} • ${row.itemCount} item • '
            '${formatRupiah(row.totalAmount)}',
          ),
          onTap: () => _openDetails(row),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: Key('details-${row.transactionId}'),
                tooltip: 'Rincian',
                onPressed: () => _openDetails(row),
                icon: const Icon(Icons.receipt_long),
              ),
              if (row.isVoided)
                const Chip(
                  label: Text('Void'),
                  visualDensity: VisualDensity.compact,
                )
              else
                TextButton(
                  key: Key('void-${row.transactionId}'),
                  onPressed: _voidBusy ? null : () => _voidTransaction(row),
                  child: const Text('Void'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Petunjuk arah geser di belakang kartu.
class _SwipeHint extends StatelessWidget {
  const _SwipeHint({
    required this.icon,
    required this.label,
    required this.alignment,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Alignment alignment;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      margin: const EdgeInsets.symmetric(vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [Icon(icon, size: 20), const SizedBox(width: 8), Text(label)],
      ),
    );
  }
}

/// Rincian satu transaksi.
class _HistoryDetailsSheet extends StatefulWidget {
  const _HistoryDetailsSheet({required this.service, required this.row});

  final PosService service;
  final PosTransactionRow row;

  @override
  State<_HistoryDetailsSheet> createState() => _HistoryDetailsSheetState();
}

class _HistoryDetailsSheetState extends State<_HistoryDetailsSheet> {
  List<PosTransactionItemRow>? _items;
  String? _error;
  String? _feedback;
  bool _feedbackIsError = false;
  bool _shareBusy = false;

  @override
  void initState() {
    super.initState();
    try {
      _items = widget.service.transactionItems(widget.row.transactionId);
    } catch (error) {
      _error = error is PosServiceException
          ? error.message
          : 'Rincian transaksi tidak dapat dibaca.';
    }
  }

  String get _statusLabel => switch (widget.row.status) {
    'completed' => 'Selesai',
    'voided' => 'Void',
    _ => widget.row.status,
  };

  PosReceipt _receipt() {
    final row = widget.row;
    return PosReceipt(
      transactionId: row.transactionId,
      invoiceNumber: row.invoiceNumber,
      lines: [
        for (final item in _items ?? const <PosTransactionItemRow>[])
          PosReceiptLine(
            productName: item.productName,
            unitName: item.unitName,
            qty: item.qty,
            unitPrice: item.unitPrice,
            lineTotal: item.lineTotal,
          ),
      ],
      totalAmount: row.totalAmount,
      paidAmount: row.paidAmount,
      changeAmount: row.changeAmount,
      stockShortage: false,
    );
  }

  ReceiptImageData _imageData() {
    final row = widget.row;
    final session = widget.service.session;
    final template = session.receiptTemplate;
    final identity = session.receiptIdentity;
    final parsed = DateTime.tryParse(row.createdAt)?.toLocal();
    return ReceiptImageData(
      storeName: session.storeName,
      storeAddress: identity.address,
      storePhone: identity.phone,
      storeEmail: identity.email,
      storeLink: identity.link,
      invoiceNumber: row.invoiceNumber,
      lines: [
        for (final item in _items ?? const <PosTransactionItemRow>[])
          ReceiptImageLine(
            productName: item.productName,
            unitName: item.unitName,
            qty: item.qty,
            unitPrice: item.unitPrice,
            lineTotal: item.lineTotal,
          ),
      ],
      totalAmount: row.totalAmount,
      paidAmount: row.paidAmount,
      changeAmount: row.changeAmount,
      footer: identity.footer,
      printedAtLabel: parsed == null
          ? null
          : formatReceiptDateLabel(parsed),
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
    final text = buildReceiptText(
      storeName: widget.service.session.storeName,
      receipt: _receipt(),
    );
    await copyTextToClipboard(text);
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
    final caption = 'Struk ${widget.row.invoiceNumber}';
    final result = await shareReceiptData(
      data: _imageData(),
      caption: caption,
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
    final row = widget.row;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Rincian ${row.invoiceNumber}',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              '${_timeLabel(row.createdAt)} • Status: $_statusLabel',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (_error != null)
              Text(
                _error!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              )
            else
              for (final item in _items ?? const <PosTransactionItemRow>[])
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Expanded(child: Text(item.productName)),
                      const SizedBox(width: 8),
                      Text('${item.qty} ${item.unitName}'),
                      const SizedBox(width: 8),
                      Text(formatRupiah(item.lineTotal)),
                    ],
                  ),
                ),
            const Divider(height: 24),
            _AmountRow(label: 'Total', value: formatRupiah(row.totalAmount)),
            _AmountRow(label: 'Dibayar', value: formatRupiah(row.paidAmount)),
            _AmountRow(
              label: 'Kembalian',
              value: formatRupiah(row.changeAmount),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextButton.icon(
                    key: const Key('history-copy-receipt'),
                    onPressed: _copyReceipt,
                    icon: const Icon(Icons.copy_outlined),
                    label: const Text('Salin Struk'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    key: const Key('history-share-receipt'),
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
                  key: const Key('history-receipt-feedback'),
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
