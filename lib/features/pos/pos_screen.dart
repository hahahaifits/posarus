/// Layar kasir: scan/ketik produk, keranjang, pembayaran, struk, dan void.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/queries/product_queries.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/domain_errors.dart';
import '../../domain/services/pos_service.dart';
import '../common/barcode_scan_sheet.dart';
import '../common/keyboard_dismiss.dart';
import '../products/money_format.dart';
import 'continuous_scan_screen.dart';
import 'pos_cart_dialogs.dart';
import 'pos_controller.dart';
import 'pos_history_screen.dart';

/// Jeda singkat setelah ketikan terakhir sebelum barcode dicoba ditambahkan.
///
/// Scanner USB mengetik seluruh barcode lalu (biasanya) mengirim Enter. Debounce
/// ini membuat barcode tetap masuk walau scanner tidak mengirim Enter, tanpa
/// mengganggu kasir yang sedang mengetik nama produk.
const Duration kPosScanAutoAddDelay = Duration(milliseconds: 150);

class PosScreen extends StatefulWidget {
  const PosScreen({
    super.key,
    required this.session,
    this.service,
    this.scanBarcode,
    this.continuousScanCamera,
  });

  final AppSession session;
  final PosService? service;
  final BarcodeScanLauncher? scanBarcode;

  /// Kamera mode scan beruntun; diinjeksi pada tes, `null` = kamera asli.
  final ContinuousScanCamera? continuousScanCamera;

  @override
  State<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends State<PosScreen> {
  late final PosService _service;
  late final PosController _controller;
  final _scan = TextEditingController();
  final _paid = TextEditingController();
  final _scanFocus = FocusNode();
  final _paidFocus = FocusNode();
  Timer? _scanDebounce;
  List<ProductCatalogRow> _suggestions = const [];
  String? _scanError;
  String? _payError;
  bool _rejectInsufficientStock = false;

  /// Desktop memakai fokus tetap di kolom scan agar scanner USB langsung
  /// bekerja setelah dialog ditutup.
  bool get _isDesktop =>
      defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? PosService(session: widget.session);
    _controller = PosController(service: _service);
    _controller.addListener(_onControllerChanged);
    if (_isDesktop) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _scanFocus.requestFocus();
        }
      });
    }
  }

  @override
  void dispose() {
    _scanDebounce?.cancel();
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    _scan.dispose();
    _paid.dispose();
    _scanFocus.dispose();
    _paidFocus.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  /// Mengembalikan fokus ke kolom scan setelah dialog/rute ditutup.
  void _restoreScanFocusSoon() {
    if (!_isDesktop) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scanFocus.canRequestFocus) return;
      _scanFocus.requestFocus();
    });
  }

  /// Membuka halaman Riwayat sebagai rute baru, bukan tab.
  ///
  /// Fokus keyboard dilepas lebih dulu supaya keyboard tidak muncul lalu turun
  /// sendiri saat pengguna kembali ke Kasir. Di desktop, fokus dikembalikan ke
  /// kolom scan setelah halaman riwayat ditutup.
  Future<void> _openHistory() async {
    FocusManager.instance.primaryFocus?.unfocus();
    _scanFocus.unfocus();
    _paidFocus.unfocus();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            PosHistoryScreen(session: widget.session, service: _service),
      ),
    );
    _restoreScanFocusSoon();
  }

  void _onScanChanged(String text) {
    _scanDebounce?.cancel();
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
    // Hanya barcode satuan yang cocok tepat yang ditambahkan otomatis. Ketikan
    // nama produk tetap hanya menampilkan saran sampai kasir memilih sendiri.
    _scanDebounce = Timer(
      kPosScanAutoAddDelay,
      () => _tryAutoAddBarcode(query),
    );
  }

  /// Menambahkan produk bila [code] sama persis dengan barcode satu satuan.
  ///
  /// Dipanggil dari debounce `onChanged`, jadi scanner tanpa Enter tetap
  /// bekerja. Teks harus masih sama agar hasil lama tidak menambah item setelah
  /// kasir mengubah isian.
  void _tryAutoAddBarcode(String code) {
    if (!mounted || _controller.isBusy) return;
    if (_scan.text.trim() != code) return;
    final product = _service.findByBarcode(code);
    if (product == null) return;
    final unit = _exactUnitForBarcode(product, code);
    if (unit == null) return;
    _addProduct(product, unit);
  }

  Future<void> _openCameraScanner() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final code = await (widget.scanBarcode ?? showBarcodeScanSheet)(context);
    if (!mounted || code == null) return;
    final value = code.trim();
    if (value.isEmpty) return;
    _scan.text = value;
    _onScanSubmitted(value);
  }

  /// Membuka mode scan beruntun; keranjang tetap milik `_controller` yang sama.
  Future<void> _openContinuousScan() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ContinuousScanScreen(
          controller: _controller,
          service: _service,
          camera: widget.continuousScanCamera,
        ),
      ),
    );
    _restoreScanFocusSoon();
  }

  void _onScanSubmitted(String raw) {
    _scanDebounce?.cancel();
    final text = raw.trim();
    if (text.isEmpty) {
      // Enter susulan setelah auto-add: jangan menambah qty kedua kali.
      _restoreScanFocusSoon();
      return;
    }
    final product = _service.findByBarcode(text);
    if (product != null) {
      final unit = _exactUnitForBarcode(product, text);
      if (unit == null) {
        setState(
          () => _scanError = 'Barcode tidak cocok dengan satuan produk.',
        );
        _selectScanText();
        _restoreScanFocusSoon();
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
    // Pilih semua teks agar barcode berikutnya mengganti isian lama, bukan
    // menempel di belakangnya.
    _selectScanText();
    _restoreScanFocusSoon();
  }

  void _selectScanText() {
    _scan.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _scan.text.length,
    );
  }

  void _addProduct(ProductCatalogRow product, ProductUnitRow unit) {
    _scanDebounce?.cancel();
    _controller.addProduct(product, unit);
    _scan.clear();
    setState(() {
      _suggestions = const [];
      _scanError = null;
    });
    _restoreScanFocusSoon();
  }

  Future<void> _chooseUnitAndAdd(ProductCatalogRow product) async {
    _scanDebounce?.cancel();
    final units = product.units;
    if (units.isEmpty) {
      setState(() => _scanError = 'Produk tidak punya satuan.');
      _restoreScanFocusSoon();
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
    if (!mounted) return;
    if (selected != null) {
      _addProduct(product, selected);
    } else {
      _restoreScanFocusSoon();
    }
  }

  /// Satuan yang barcode-nya sama persis; tanpa fallback ke satuan dasar.
  ProductUnitRow? _exactUnitForBarcode(
    ProductCatalogRow product,
    String barcode,
  ) {
    for (final unit in product.units) {
      if (unit.barcode == barcode) return unit;
    }
    return null;
  }

  Future<void> _editPrice(int index) async {
    await showPosLinePriceDialog(context, _controller, index);
    _restoreScanFocusSoon();
  }

  Future<void> _editQty(int index) async {
    await showPosLineQtyDialog(context, _controller, index);
    _restoreScanFocusSoon();
  }

  Future<void> _pay() async {
    FocusScope.of(context).unfocus();
    if (_controller.isBusy) return;
    final paid = parseRupiah(_paid.text);
    if (paid == null) {
      setState(() => _payError = 'Isi uang dibayar terlebih dahulu.');
      _restoreScanFocusSoon();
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
      _restoreScanFocusSoon();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _payError =
            'Pembayaran gagal disimpan. Periksa koneksi data lalu '
            'coba lagi dengan nominal yang sama.';
      });
      _restoreScanFocusSoon();
    }
  }

  Future<void> _showReceipt() async {
    final receipt = _controller.receipt;
    if (receipt == null || !mounted) return;
    final navigator = Navigator.of(context);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              navigator.pop(),
        },
        child: AlertDialog(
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
                            child: Text(
                              '${line.productName} (${line.unitName})',
                            ),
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
              key: const Key('receipt-done'),
              autofocus: true,
              onPressed: () => navigator.pop(),
              child: const Text('Selesai'),
            ),
          ],
        ),
      ),
    );
    _controller.dismissReceipt();
    if (mounted) {
      FocusScope.of(context).unfocus();
      _restoreScanFocusSoon();
    }
  }

  @override
  Widget build(BuildContext context) {
    return DismissKeyboard(
      child: Scaffold(
        resizeToAvoidBottomInset: true,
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
            IconButton(
              key: const Key('pos-history'),
              tooltip: 'Riwayat',
              onPressed: _openHistory,
              icon: const Icon(Icons.history_rounded),
            ),
          ],
        ),
        body: SafeArea(child: _buildCartTab(context)),
      ),
    );
  }

  Widget _buildCartTab(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Desktop lebar: dua panel tetap. Tabel keranjang menggulir sendiri dan
        // panel pembayaran tidak lagi dibatasi 62% tinggi layar.
        if (constraints.maxWidth >= 900) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _buildProductAndCartArea(context)),
              SizedBox(width: 400, child: _buildPaymentPanel(context)),
            ],
          );
        }
        final maxPanelHeight = constraints.maxHeight.isFinite
            ? constraints.maxHeight * 0.62
            : 320.0;
        return Column(
          children: [
            Expanded(child: _buildProductAndCartArea(context)),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxPanelHeight),
              child: RepaintBoundary(child: _buildPaymentPanel(context)),
            ),
          ],
        );
      },
    );
  }

  Widget _buildProductAndCartArea(BuildContext context) {
    final theme = Theme.of(context);
    final lines = _controller.lines;
    return RepaintBoundary(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        children: [
          TextField(
            key: const Key('pos-scan'),
            controller: _scan,
            focusNode: _scanFocus,
            textInputAction: TextInputAction.search,
            onChanged: _onScanChanged,
            onSubmitted: _onScanSubmitted,
            decoration: InputDecoration(
              labelText: 'Scan barcode / ketik nama produk',
              prefixIcon: const Icon(Icons.qr_code_scanner),
              suffixIcon: defaultTargetPlatform == TargetPlatform.android
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          key: const Key('pos-scan-continuous'),
                          tooltip: 'Scan beruntun',
                          onPressed: _openContinuousScan,
                          icon: const Icon(Icons.qr_code_2_outlined),
                        ),
                        IconButton(
                          key: const Key('pos-scan-camera'),
                          tooltip: 'Scan dengan kamera',
                          onPressed: _openCameraScanner,
                          icon: const Icon(Icons.photo_camera_outlined),
                        ),
                      ],
                    )
                  : null,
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
          const SizedBox(height: 8),
          if (lines.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Text(
                'Keranjang masih kosong. Scan barcode atau ketik nama '
                'produk di atas.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge,
              ),
            )
          else
            for (var index = 0; index < lines.length; index++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _buildCartLine(context, index),
              ),
        ],
      ),
    );
  }

  Widget _buildCartLine(BuildContext context, int index) {
    final theme = Theme.of(context);
    final line = _controller.lines[index];
    final stock = _controller.stockFor(line);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(line.productName, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Text(line.unitName, style: theme.textTheme.bodySmall),
                      const SizedBox(width: 8),
                      TextButton(
                        key: Key('price-$index'),
                        onPressed: _controller.isBusy
                            ? null
                            : () => _editPrice(index),
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(formatRupiah(line.unitPrice)),
                      ),
                    ],
                  ),
                  Text(
                    stock.label,
                    key: Key('line-stock-$index'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: stock.isShort ? theme.colorScheme.error : null,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              key: Key('qty-minus-$index'),
              tooltip: 'Kurangi',
              onPressed: _controller.isBusy
                  ? null
                  : () => _controller.setQty(index, line.qty - 1),
              icon: const Icon(Icons.remove_circle_outline),
            ),
            TextButton(
              key: Key('qty-value-$index'),
              onPressed: _controller.isBusy ? null : () => _editQty(index),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(44, 44),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text('${line.qty}'),
            ),
            IconButton(
              key: Key('qty-plus-$index'),
              tooltip: 'Tambah',
              onPressed: _controller.isBusy
                  ? null
                  : () => _controller.setQty(index, line.qty + 1),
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
  }

  Widget _buildPaymentPanel(BuildContext context) {
    final theme = Theme.of(context);
    final total = _controller.total;
    final paid = parseRupiah(_paid.text);
    final change = paid == null ? null : paid - total;
    return Material(
      elevation: 8,
      child: SingleChildScrollView(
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
                focusNode: _paidFocus,
                enabled: !_controller.isBusy,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                inputFormatters: const [RupiahInputFormatter()],
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _pay(),
                decoration: InputDecoration(
                  labelText: 'Uang dibayar',
                  prefixText: 'Rp ',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  errorText: _payError,
                ),
              ),
              Builder(
                // `MediaQuery.viewInsetsOf` didaftarkan di subtree kecil ini
                // saja, jadi keyboard yang muncul/turun tidak me-rebuild seluruh
                // layar Kasir setiap frame.
                builder: (context) {
                  final keyboardOpen =
                      MediaQuery.viewInsetsOf(context).bottom > 0;
                  if (keyboardOpen) {
                    if (change == null) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        change < 0
                            ? 'Kurang ${formatRupiah(-change)}'
                            : 'Kembalian: ${formatRupiah(change)}',
                        key: const Key('pos-change'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: change < 0 ? theme.colorScheme.error : null,
                        ),
                      ),
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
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
                                    () => _rejectInsufficientStock =
                                        value ?? false,
                                  ),
                          ),
                          const Flexible(child: Text('Tolak jika stok kurang')),
                        ],
                      ),
                    ],
                  );
                },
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
      ),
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
