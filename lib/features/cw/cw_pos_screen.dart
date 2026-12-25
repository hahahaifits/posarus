/// Layar kasir aplikasi `C&W`: cari katalog, susun keranjang, bayar, lalu
/// batalkan penjualan hari yang sama.
///
/// Semua data berasal dari [CwPosFacade]; layar ini tidak menyentuh berkas
/// temp maupun buku besar `O&A`. Penjualan hanya masuk `pending_events` dan
/// baru menjadi transaksi resmi setelah Tutup Buku.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/services/cw_pos_facade.dart';
import '../common/barcode_scan_sheet.dart';
import '../pos/receipt_image.dart';
import 'cw_receipt_dialog.dart';
import '../products/money_format.dart';

/// Layar POS offline berkas kasir `C&W`.
class CwPosScreen extends StatefulWidget {
  const CwPosScreen({
    super.key,
    required this.facade,
    required this.staffId,
    required this.staffName,
    this.scanBarcode,
  });

  final CwPosFacade facade;
  final String staffId;
  final String staffName;

  /// Pembuka kamera scan barcode; tes boleh menggantinya.
  final BarcodeScanLauncher? scanBarcode;

  @override
  State<CwPosScreen> createState() => _CwPosScreenState();
}

class _CwPosScreenState extends State<CwPosScreen> {
  final _search = TextEditingController();
  final _paid = TextEditingController();
  final List<_CartLine> _cart = <_CartLine>[];
  List<CwCatalogProduct> _catalog = const <CwCatalogProduct>[];
  List<CwLocalSale> _sales = const <CwLocalSale>[];
  String _businessDate = '';
  String _method = 'cash';
  String? _error;
  String? _notice;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _search.addListener(_onSearchChanged);
    _reload();
  }

  @override
  void dispose() {
    _search.removeListener(_onSearchChanged);
    _search.dispose();
    _paid.dispose();
    super.dispose();
  }

  void _onSearchChanged() => setState(() {});

  void _reload() {
    try {
      final businessDate = widget.facade.businessDateNow();
      setState(() {
        _catalog = widget.facade.catalog(
          query: _search.text,
          sellableOnly: true,
        );
        _sales = widget.facade.salesForBusinessDate(businessDate);
        _businessDate = businessDate;
        _error = null;
      });
    } on CwPosFacadeException catch (error) {
      setState(() {
        _catalog = const <CwCatalogProduct>[];
        _sales = const <CwLocalSale>[];
        _error = error.message;
      });
    }
  }

  int get _total {
    var total = 0;
    for (final line in _cart) {
      total += line.qty * line.unit.sellPrice;
    }
    return total;
  }

  Future<void> _addProduct(
    CwCatalogProduct product, {
    CwCatalogUnit? scannedUnit,
  }) async {
    if (!product.isSynced) {
      setState(
        () => _error =
            'Barang ini belum resmi. Tunggu closing dan konfirmasi admin.',
      );
      return;
    }
    final unit = scannedUnit ??
        (product.units.length > 1
            ? await _pickUnit(product)
            : product.baseUnit);
    if (unit == null || !mounted) {
      return;
    }
    setState(() {
      _error = null;
      _notice = null;
      final index = _cart.indexWhere((line) => line.unit.id == unit.id);
      if (index >= 0) {
        _cart[index] = _cart[index].copyWith(qty: _cart[index].qty + 1);
      } else {
        _cart.add(_CartLine(product: product, unit: unit, qty: 1));
      }
    });
  }

  /// Menambahkan barang yang barcode-nya dibaca kamera atau scanner.
  void _handleBarcode(String rawCode) {
    final code = rawCode.trim();
    if (code.isEmpty) return;
    final match = widget.facade.findByBarcode(code);
    if (match == null) {
      setState(
        () => _error =
            'Barcode $code tidak ditemukan. Terima katalog terbaru dari O&A '
            'bila barang baru.',
      );
      return;
    }
    unawaited(_addProduct(match.product, scannedUnit: match.unit));
  }

  Future<void> _openScanSheet() async {
    final code = await (widget.scanBarcode ?? showBarcodeScanSheet)(context);
    if (code == null || !mounted) return;
    _handleBarcode(code);
  }

  Future<CwCatalogUnit?> _pickUnit(CwCatalogProduct product) {
    return showDialog<CwCatalogUnit>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('cw-pos-unit-dialog'),
        title: Text(product.name),
        content: SizedBox(
          width: 360,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final unit in product.units)
                ListTile(
                  key: Key('cw-pos-unit-${unit.id}'),
                  title: Text(unit.name),
                  subtitle: Text(
                    unit.isBaseUnit
                        ? 'Satuan dasar'
                        : '1 ${unit.name} = ${unit.conversionFactor} satuan '
                              'dasar',
                  ),
                  trailing: Text(formatRupiah(unit.sellPrice)),
                  onTap: () => Navigator.of(context).pop(unit),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const Key('cw-pos-unit-cancel'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Batal'),
          ),
        ],
      ),
    );
  }

  void _changeQty(_CartLine line, int delta) {
    setState(() {
      final index = _cart.indexOf(line);
      if (index < 0) return;
      final next = line.qty + delta;
      if (next <= 0) {
        _cart.removeAt(index);
      } else {
        _cart[index] = line.copyWith(qty: next);
      }
    });
  }

  void _removeLine(_CartLine line) {
    setState(() => _cart.remove(line));
  }

  void _clearCart() {
    setState(() {
      _cart.clear();
      _paid.clear();
      _error = null;
    });
  }

  Future<void> _pay() async {
    if (_busy) return;
    if (_cart.isEmpty) {
      setState(() => _error = 'Keranjang masih kosong.');
      return;
    }
    final total = _total;
    final paid = _method == 'cash' ? parseRupiah(_paid.text) : total;
    if (paid == null) {
      setState(() => _error = 'Isi uang dibayar dulu.');
      return;
    }
    if (paid < total) {
      setState(
        () => _error = 'Uang dibayar kurang dari total ${formatRupiah(total)}.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    final soldLines = List<_CartLine>.of(_cart);
    try {
      final outcome = await widget.facade.sell(
        staffId: widget.staffId,
        paymentMethod: _method,
        paidAmount: paid,
        lines: [
          for (final line in _cart)
            CwCartLine(
              productId: line.product.id,
              unitId: line.unit.id,
              qty: line.qty,
            ),
        ],
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _cart.clear();
        _paid.clear();
      });
      _reload();
      setState(
        () => _notice =
            'Penjualan ${outcome.invoiceNumber} tersimpan di antrean lokal.',
      );
      await _showReceipt(outcome, soldLines, paid);
    } on CwPosFacadeException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    }
  }

  Future<void> _showReceipt(
    CwSaleOutcome outcome,
    List<_CartLine> soldLines,
    int paidAmount,
  ) {
    final imageData = ReceiptImageData(
      invoiceNumber: outcome.invoiceNumber,
      cashierName: widget.staffName,
      lines: [
        for (final line in soldLines)
          ReceiptImageLine(
            productName: line.product.name,
            unitName: line.unit.name,
            qty: line.qty,
            unitPrice: line.unit.sellPrice,
            lineTotal: line.qty * line.unit.sellPrice,
          ),
      ],
      totalAmount: outcome.totalAmount,
      paidAmount: paidAmount,
      changeAmount: outcome.changeAmount,
    );
    final caption = 'Struk ${outcome.invoiceNumber}';
    return showDialog<void>(
      context: context,
      builder: (_) => CwReceiptDialog(data: imageData, caption: caption),
    );
  }

  Future<void> _voidSale(CwLocalSale sale) async {
    final reason = await _askVoidReason(sale);
    if (reason == null || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await widget.facade.voidSale(
        staffId: widget.staffId,
        voidRefId: sale.eventId,
        reason: reason,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _notice = 'Penjualan ${sale.invoiceNumber} dibatalkan lokal.';
      });
      _reload();
    } on CwPosFacadeException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    }
  }

  Future<String?> _askVoidReason(CwLocalSale sale) {
    var reason = '';
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('cw-pos-void-dialog'),
        title: Text('Batalkan ${sale.invoiceNumber}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Void hanya berlaku untuk penjualan hari kerja yang sama dan '
              'tetap ditinjau Admin saat Tutup Buku.',
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('cw-pos-void-reason'),
              onChanged: (value) => reason = value,
              decoration: const InputDecoration(labelText: 'Alasan void'),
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
            child: const Text('Batalkan penjualan'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = _total;
    return Scaffold(
      appBar: AppBar(
        title: Text('Kasir · ${widget.staffName}'),
        actions: [
          IconButton(
            key: const Key('cw-pos-refresh'),
            tooltip: 'Muat ulang katalog',
            onPressed: _busy ? null : _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                TextField(
                  key: const Key('cw-pos-search'),
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  onSubmitted: _handleBarcode,
                  decoration: InputDecoration(
                    labelText: 'Cari barang / barcode',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: defaultTargetPlatform == TargetPlatform.android
                        ? IconButton(
                            key: const Key('cw-pos-scan-camera'),
                            tooltip: 'Scan barcode',
                            onPressed: _busy ? null : _openScanSheet,
                            icon: const Icon(Icons.photo_camera_outlined),
                          )
                        : null,
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    key: const Key('cw-pos-error'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
                if (_notice != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _notice!,
                    key: const Key('cw-pos-notice'),
                    style: TextStyle(color: theme.colorScheme.primary),
                  ),
                ],
                const SizedBox(height: 12),
                Text('Katalog', style: theme.textTheme.titleMedium),
                if (_catalog.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Belum ada barang resmi. Terima katalog dari O&A lewat '
                      'menu Sinkronisasi setelah Tutup Buku.',
                    ),
                  )
                else
                  for (final product in _catalog)
                    Card(
                      child: ListTile(
                        key: Key('cw-pos-product-${product.id}'),
                        title: Text(product.name),
                        subtitle: Text(
                          product.units.length > 1
                              ? product.units
                                    .map(
                                      (unit) =>
                                          '${unit.name} '
                                          '${formatRupiah(unit.sellPrice)}',
                                    )
                                    .join(' · ')
                              : 'Stok snapshot: ${product.qtySnapshot}',
                        ),
                        trailing: Text(
                          product.baseUnit == null
                              ? '-'
                              : formatRupiah(product.baseUnit!.sellPrice),
                          style: theme.textTheme.titleMedium,
                        ),
                        onTap: _busy ? null : () => _addProduct(product),
                      ),
                    ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Text('Keranjang', style: theme.textTheme.titleMedium),
                    const Spacer(),
                    TextButton(
                      key: const Key('cw-pos-clear'),
                      onPressed: _cart.isEmpty ? null : _clearCart,
                      child: const Text('Kosongkan'),
                    ),
                  ],
                ),
                if (_cart.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('Ketuk barang untuk menambah ke keranjang.'),
                  )
                else
                  for (final line in _cart)
                    Card(
                      child: ListTile(
                        key: Key('cw-pos-line-${line.unit.id}'),
                        title: Text('${line.product.name} · ${line.unit.name}'),
                        subtitle: Text(
                          '${formatRupiah(line.unit.sellPrice)} × ${line.qty}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              key: Key('cw-pos-minus-${line.unit.id}'),
                              tooltip: 'Kurangi',
                              onPressed: _busy
                                  ? null
                                  : () => _changeQty(line, -1),
                              icon: const Icon(Icons.remove_circle_outline),
                            ),
                            Text('${line.qty}'),
                            IconButton(
                              key: Key('cw-pos-plus-${line.unit.id}'),
                              tooltip: 'Tambah',
                              onPressed: _busy
                                  ? null
                                  : () => _changeQty(line, 1),
                              icon: const Icon(Icons.add_circle_outline),
                            ),
                            IconButton(
                              key: Key('cw-pos-remove-${line.unit.id}'),
                              tooltip: 'Hapus baris',
                              onPressed: _busy ? null : () => _removeLine(line),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                      ),
                    ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Text('Total', style: theme.textTheme.titleMedium),
                            const Spacer(),
                            Text(
                              formatRupiah(total),
                              key: const Key('cw-pos-total'),
                              style: theme.textTheme.headlineSmall,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final method in _paymentMethods)
                              ChoiceChip(
                                key: Key('cw-pos-method-$method'),
                                label: Text(_paymentLabel(method)),
                                selected: _method == method,
                                onSelected: _busy
                                    ? null
                                    : (_) => setState(() => _method = method),
                              ),
                          ],
                        ),
                        if (_method == 'cash') ...[
                          const SizedBox(height: 8),
                          TextField(
                            key: const Key('cw-pos-paid'),
                            controller: _paid,
                            keyboardType: TextInputType.number,
                            inputFormatters: const [RupiahInputFormatter()],
                            decoration: const InputDecoration(
                              labelText: 'Uang dibayar',
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          key: const Key('cw-pos-pay'),
                          onPressed: _busy || _cart.isEmpty ? null : _pay,
                          icon: const Icon(Icons.payments_outlined),
                          label: Text(
                            _busy
                                ? 'Menyimpan…'
                                : 'Bayar ${formatRupiah(total)}',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Penjualan hari ini ($_businessDate)',
                  style: theme.textTheme.titleMedium,
                ),
                if (_sales.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('Belum ada penjualan lokal hari ini.'),
                  )
                else
                  for (final sale in _sales)
                    Card(
                      key: Key('cw-pos-sale-${sale.invoiceNumber}'),
                      child: ListTile(
                        title: Text(sale.invoiceNumber),
                        subtitle: Text(
                          '${_paymentLabel(sale.paymentMethod)} · '
                          '${formatRupiah(sale.totalAmount)}'
                          '${sale.voided ? ' · Dibatalkan' : ''}',
                        ),
                        trailing: sale.voided
                            ? const Icon(Icons.block)
                            : TextButton(
                                key: Key('cw-pos-void-${sale.invoiceNumber}'),
                                onPressed: _busy ? null : () => _voidSale(sale),
                                child: const Text('Batalkan'),
                              ),
                      ),
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

const List<String> _paymentMethods = <String>['cash', 'qris', 'transfer'];

String _paymentLabel(String method) {
  switch (method) {
    case 'qris':
      return 'QRIS';
    case 'transfer':
      return 'Transfer';
    default:
      return 'Tunai';
  }
}

final class _CartLine {
  const _CartLine({
    required this.product,
    required this.unit,
    required this.qty,
  });

  final CwCatalogProduct product;
  final CwCatalogUnit unit;
  final int qty;

  _CartLine copyWith({int? qty}) =>
      _CartLine(product: product, unit: unit, qty: qty ?? this.qty);
}
