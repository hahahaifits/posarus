/// Layar kasir: scan/ketik produk, keranjang, pembayaran, struk, dan void.
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/queries/pos_queries.dart';
import '../../domain/queries/product_queries.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/domain_errors.dart';
import '../../domain/services/pos_service.dart';
import '../auth/staff_pin_dialog.dart';
import '../products/money_format.dart';
import 'pos_controller.dart';

class PosScreen extends StatefulWidget {
  const PosScreen({super.key, required this.session, this.service});

  final AppSession session;
  final PosService? service;

  @override
  State<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends State<PosScreen> {
  late final PosService _service;
  late final PosController _controller;
  final _scan = TextEditingController();
  final _paid = TextEditingController();
  List<ProductCatalogRow> _suggestions = const [];
  List<PosTransactionRow> _history = const [];
  String? _scanError;
  String? _payError;
  String? _historyError;
  bool _rejectInsufficientStock = false;
  bool _voidBusy = false;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? PosService(session: widget.session);
    _controller = PosController(service: _service);
    _controller.addListener(_onControllerChanged);
    _loadHistory();
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    _scan.dispose();
    _paid.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  void _loadHistory() {
    try {
      final history = _service.recentTransactions();
      setState(() {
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

  void _onScanChanged(String text) {
    final query = text.trim();
    if (query.isEmpty) {
      setState(() {
        _suggestions = const [];
        _scanError = null;
      });
      return;
    }
    final matches = _service.searchProducts(query, limit: 6);
    setState(() {
      _suggestions = matches;
      _scanError = null;
    });
  }

  void _onScanSubmitted(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return;
    final product = _service.findByBarcode(text);
    if (product != null) {
      final unit = _unitForBarcode(product, text);
      if (unit == null) {
        setState(() => _scanError = 'Produk tidak punya satuan.');
        return;
      }
      _addProduct(product, unit);
      return;
    }
    final matches = _service.searchProducts(text, limit: 6);
    if (matches.length == 1) {
      _chooseUnitAndAdd(matches.first);
      return;
    }
    setState(() {
      _suggestions = matches;
      _scanError = matches.isEmpty ? 'Barcode/produk tidak ditemukan.' : null;
    });
  }

  void _addProduct(ProductCatalogRow product, ProductUnitRow unit) {
    _controller.addProduct(product, unit);
    _scan.clear();
    setState(() {
      _suggestions = const [];
      _scanError = null;
    });
  }

  Future<void> _chooseUnitAndAdd(ProductCatalogRow product) async {
    final units = product.units;
    if (units.isEmpty) {
      setState(() => _scanError = 'Produk tidak punya satuan.');
      return;
    }
    if (units.length == 1) {
      _addProduct(product, units.first);
      return;
    }
    final selected = await showDialog<ProductUnitRow>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Pilih satuan ${product.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final unit in units)
              ListTile(
                key: Key('unit-option-${unit.id}'),
                title: Text(unit.name),
                subtitle: Text(formatRupiah(unit.sellPrice)),
                onTap: () => Navigator.of(context).pop(unit),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Batal'),
          ),
        ],
      ),
    );
    if (selected != null && mounted) {
      _addProduct(product, selected);
    }
  }

  ProductUnitRow? _unitForBarcode(ProductCatalogRow product, String barcode) {
    for (final unit in product.units) {
      if (unit.barcode == barcode) return unit;
    }
    return product.baseUnit;
  }

  Future<void> _editPrice(int index) async {
    final line = _controller.lines[index];
    var text = line.unitPrice.toString();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Harga ${line.productName}'),
        content: TextFormField(
          key: const Key('line-price-input'),
          initialValue: text,
          autofocus: true,
          keyboardType: TextInputType.number,
          onChanged: (value) => text = value,
          decoration: const InputDecoration(
            labelText: 'Harga per satuan',
            prefixText: 'Rp ',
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
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    if (value == null) return;
    final parsed = parseRupiah(value);
    if (parsed == null) {
      _showMessage('Harga wajib angka rupiah.');
      return;
    }
    _controller.setUnitPrice(index, parsed);
  }

  Future<void> _pay() async {
    if (_controller.isBusy) return;
    final paid = parseRupiah(_paid.text);
    if (paid == null) {
      setState(() => _payError = 'Isi uang dibayar terlebih dahulu.');
      return;
    }
    try {
      await _controller.checkout(
        paidAmount: paid,
        rejectIfInsufficientStock: _rejectInsufficientStock,
      );
      if (!mounted) return;
      _paid.clear();
      setState(() => _payError = null);
      _loadHistory();
      await _showReceipt();
    } on DomainException catch (error) {
      if (!mounted) return;
      setState(() {
        _payError = switch (error) {
          IdempotencyConflictException() =>
            'Keranjang berubah setelah percobaan sebelumnya. Periksa lagi '
                'lalu tekan Bayar.',
          InvoiceConflictException() =>
            'Nomor invoice bentrok. Tekan Bayar sekali lagi untuk mencoba '
                'nomor berikutnya.',
          _ => error.message,
        };
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _payError =
            'Pembayaran gagal disimpan. Periksa koneksi data lalu '
            'coba lagi dengan nominal yang sama.';
      });
    }
  }

  Future<void> _showReceipt() async {
    final receipt = _controller.receipt;
    if (receipt == null || !mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Struk Pembayaran'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  receipt.invoiceNumber,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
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
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Selesai'),
          ),
        ],
      ),
    );
    _controller.dismissReceipt();
  }

  Future<void> _voidTransaction(PosTransactionRow row) async {
    if (_voidBusy) return;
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
    if (trimmed.isEmpty) {
      _showMessage('Alasan void wajib diisi.');
      return null;
    }
    return trimmed;
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Kasir'),
          actions: [
            IconButton(
              tooltip: 'Kosongkan keranjang',
              onPressed: _controller.lines.isEmpty
                  ? null
                  : _controller.clearCart,
              icon: const Icon(Icons.remove_shopping_cart_outlined),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(icon: Icon(Icons.point_of_sale), text: 'Kasir'),
              Tab(icon: Icon(Icons.receipt_long), text: 'Riwayat'),
            ],
          ),
        ),
        body: SafeArea(
          child: TabBarView(
            children: [_buildCartTab(context), _buildHistoryTab(context)],
          ),
        ),
      ),
    );
  }

  Widget _buildCartTab(BuildContext context) {
    final theme = Theme.of(context);
    final lines = _controller.lines;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('pos-scan'),
                controller: _scan,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onChanged: _onScanChanged,
                onSubmitted: _onScanSubmitted,
                decoration: InputDecoration(
                  labelText: 'Scan barcode / ketik nama produk',
                  prefixIcon: const Icon(Icons.qr_code_scanner),
                  border: const OutlineInputBorder(),
                  isDense: true,
                  errorText: _scanError,
                ),
              ),
              if (_suggestions.isNotEmpty)
                Card(
                  margin: const EdgeInsets.only(top: 6),
                  child: Column(
                    children: [
                      for (final product in _suggestions)
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.inventory_2_outlined),
                          title: Text(product.name),
                          subtitle: Text(
                            '${product.baseUnit?.name ?? '-'} • '
                            '${formatRupiah(product.basePrice)}',
                          ),
                          onTap: () => _chooseUnitAndAdd(product),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: lines.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Keranjang masih kosong. Scan barcode atau ketik nama '
                      'produk di atas.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: lines.length,
                  itemBuilder: (context, index) {
                    final line = lines[index];
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    line.productName,
                                    style: theme.textTheme.titleSmall,
                                  ),
                                  const SizedBox(height: 2),
                                  Row(
                                    children: [
                                      Text(
                                        line.unitName,
                                        style: theme.textTheme.bodySmall,
                                      ),
                                      const SizedBox(width: 8),
                                      TextButton(
                                        key: Key('price-$index'),
                                        onPressed: _controller.isBusy
                                            ? null
                                            : () => _editPrice(index),
                                        style: TextButton.styleFrom(
                                          padding: EdgeInsets.zero,
                                          minimumSize: Size.zero,
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        child: Text(
                                          formatRupiah(line.unitPrice),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              key: Key('qty-minus-$index'),
                              tooltip: 'Kurangi',
                              onPressed: _controller.isBusy
                                  ? null
                                  : () =>
                                        _controller.setQty(index, line.qty - 1),
                              icon: const Icon(Icons.remove_circle_outline),
                            ),
                            Text('${line.qty}'),
                            IconButton(
                              key: Key('qty-plus-$index'),
                              tooltip: 'Tambah',
                              onPressed: _controller.isBusy
                                  ? null
                                  : () =>
                                        _controller.setQty(index, line.qty + 1),
                              icon: const Icon(Icons.add_circle_outline),
                            ),
                            IconButton(
                              key: Key('remove-line-$index'),
                              tooltip: 'Hapus item',
                              onPressed: _controller.isBusy
                                  ? null
                                  : () => _controller.removeAt(index),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        _buildPaymentPanel(context),
      ],
    );
  }

  Widget _buildPaymentPanel(BuildContext context) {
    final theme = Theme.of(context);
    final total = _controller.total;
    final paid = parseRupiah(_paid.text);
    final change = paid == null ? null : paid - total;
    return Material(
      elevation: 8,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('Total', style: theme.textTheme.titleMedium),
                ),
                Text(
                  formatRupiah(total),
                  key: const Key('pos-total'),
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('paid-amount'),
              controller: _paid,
              enabled: !_controller.isBusy,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Uang dibayar',
                prefixText: 'Rp ',
                border: const OutlineInputBorder(),
                isDense: true,
                errorText: _payError,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                ActionChip(
                  label: const Text('Uang pas'),
                  onPressed: _controller.lines.isEmpty
                      ? null
                      : () {
                          _paid.text = total.toString();
                          setState(() => _payError = null);
                        },
                ),
                for (final nominal in const [20000, 50000, 100000])
                  ActionChip(
                    label: Text(formatRupiah(nominal)),
                    onPressed: _controller.lines.isEmpty
                        ? null
                        : () {
                            _paid.text = nominal.toString();
                            setState(() => _payError = null);
                          },
                  ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    change == null
                        ? 'Kembalian: -'
                        : change < 0
                        ? 'Kurang ${formatRupiah(-change)}'
                        : 'Kembalian: ${formatRupiah(change)}',
                    key: const Key('pos-change'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: change != null && change < 0
                          ? theme.colorScheme.error
                          : null,
                    ),
                  ),
                ),
                Checkbox(
                  key: const Key('reject-insufficient'),
                  value: _rejectInsufficientStock,
                  onChanged: _controller.isBusy
                      ? null
                      : (value) => setState(
                          () => _rejectInsufficientStock = value ?? false,
                        ),
                ),
                const Flexible(child: Text('Tolak jika stok kurang')),
              ],
            ),
            const SizedBox(height: 4),
            FilledButton.icon(
              key: const Key('pay-button'),
              onPressed: _controller.isBusy || _controller.lines.isEmpty
                  ? null
                  : _pay,
              icon: _controller.isBusy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.payments),
              label: Text(_controller.isBusy ? 'Menyimpan...' : 'Bayar'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryTab(BuildContext context) {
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
    return RefreshIndicator(
      onRefresh: () async => _loadHistory(),
      child: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: _history.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final row = _history[index];
          return Card(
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
              trailing: row.isVoided
                  ? const Chip(
                      label: Text('Void'),
                      visualDensity: VisualDensity.compact,
                    )
                  : TextButton(
                      key: Key('void-${row.transactionId}'),
                      onPressed: _voidBusy ? null : () => _voidTransaction(row),
                      child: const Text('Void'),
                    ),
            ),
          );
        },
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
