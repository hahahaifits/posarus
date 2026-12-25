/// Layar Gudang aplikasi `C&W`: lihat katalog temp, catat stok masuk, dan
/// usulkan barang baru ke `O&A`.
///
/// Semua penulisan lewat [CwPosFacade] (berkas temp saja). Barang baru
/// berstatus `local_temp` dan baru bisa dijual setelah closing + konfirmasi
/// admin di DB Utama.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/services/cw_pos_facade.dart';
import '../common/barcode_scan_sheet.dart';
import '../products/money_format.dart';

/// Layar Gudang offline berkas temp `C&W`.
class CwWarehouseScreen extends StatefulWidget {
  const CwWarehouseScreen({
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
  State<CwWarehouseScreen> createState() => _CwWarehouseScreenState();
}

class _CwWarehouseScreenState extends State<CwWarehouseScreen> {
  final _search = TextEditingController();
  List<CwCatalogProduct> _catalog = const <CwCatalogProduct>[];
  int _pending = 0;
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
    super.dispose();
  }

  void _onSearchChanged() => setState(() {});

  void _reload() {
    try {
      setState(() {
        _catalog = widget.facade.catalog(query: _search.text);
        _pending = widget.facade.pendingEventCount();
        _error = null;
      });
    } on CwPosFacadeException catch (error) {
      setState(() {
        _catalog = const <CwCatalogProduct>[];
        _pending = 0;
        _error = error.message;
      });
    }
  }

  Future<void> _stockIn(
    CwCatalogProduct product, {
    CwCatalogUnit? scannedUnit,
  }) async {
    final request = await showDialog<_StockInRequest>(
      context: context,
      builder: (context) => _StockInDialog(
        product: product,
        initialUnit: scannedUnit,
      ),
    );
    if (request == null || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await widget.facade.stockIn(
        staffId: widget.staffId,
        productId: product.id,
        unitId: request.unit.id,
        conversionFactor: request.unit.conversionFactor,
        qty: request.qty,
        unitPrice: request.unitPrice,
        note: request.note,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _notice =
            'Stok masuk ${product.name} (${request.qty} ${request.unit.name}) '
            'tersimpan di antrean.';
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

  /// Membuka stok masuk untuk barang yang barcode-nya dibaca kamera/scanner.
  void _handleBarcode(String rawCode) {
    final code = rawCode.trim();
    if (code.isEmpty) return;
    final match = widget.facade.findByBarcode(code, sellableOnly: false);
    if (match == null) {
      setState(
        () => _error =
            'Barcode $code tidak ditemukan di katalog Gudang. Muat ulang '
            'katalog bila perlu.',
      );
      return;
    }
    unawaited(_stockIn(match.product, scannedUnit: match.unit));
  }

  Future<void> _openScanSheet() async {
    final code = await (widget.scanBarcode ?? showBarcodeScanSheet)(context);
    if (code == null || !mounted) return;
    _handleBarcode(code);
  }

  Future<void> _proposeNewProduct() async {
    final request = await showDialog<_NewProductRequest>(
      context: context,
      builder: (context) => const _NewProductDialog(),
    );
    if (request == null || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await widget.facade.proposeNewProduct(
        staffId: widget.staffId,
        name: request.name,
        category: request.category,
        unitName: request.unitName,
        sellPrice: request.sellPrice,
        qty: request.qty,
        unitPrice: request.unitPrice,
        note: request.note,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _notice =
            'Usulan ${request.name} tersimpan. Barang baru bisa dijual '
            'setelah closing dan konfirmasi Admin di O&A.';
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text('Gudang · ${widget.staffName}'),
        actions: [
          IconButton(
            key: const Key('cw-wh-refresh'),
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
                  key: const Key('cw-wh-search'),
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  onSubmitted: _handleBarcode,
                  decoration: InputDecoration(
                    labelText: 'Cari barang / barcode',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: defaultTargetPlatform == TargetPlatform.android
                        ? IconButton(
                            key: const Key('cw-wh-scan-camera'),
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
                    key: const Key('cw-wh-error'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
                if (_notice != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _notice!,
                    key: const Key('cw-wh-notice'),
                    style: TextStyle(color: theme.colorScheme.primary),
                  ),
                ],
                const SizedBox(height: 12),
                Card(
                  key: const Key('cw-wh-pending'),
                  child: ListTile(
                    leading: const Icon(Icons.outbox_outlined),
                    title: Text('$_pending peristiwa menunggu dikirim'),
                    subtitle: const Text(
                      'Kirim dari beranda lewat "Kirim Data ke O&A", lalu '
                      'impor paket itu di Menu Audit O&A setelah Tutup Buku.',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text('Katalog Gudang', style: theme.textTheme.titleMedium),
                    const Spacer(),
                    FilledButton.tonalIcon(
                      key: const Key('cw-wh-new-product'),
                      onPressed: _busy ? null : _proposeNewProduct,
                      icon: const Icon(Icons.add_box_outlined),
                      label: const Text('Usul Barang Baru'),
                    ),
                  ],
                ),
                if (_catalog.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Katalog masih kosong. Terima paket katalog dari O&A '
                      'lebih dulu.',
                    ),
                  )
                else
                  for (final product in _catalog)
                    Card(
                      child: ListTile(
                        key: Key('cw-wh-product-${product.id}'),
                        title: Text(product.name),
                        subtitle: Text(
                          '${product.status == 'synced' ? 'Resmi' : 'Usulan'} · '
                          'stok snapshot ${product.qtySnapshot}',
                        ),
                        trailing: Text(
                          product.units.isEmpty
                              ? '-'
                              : product.units
                                    .map(
                                      (unit) =>
                                          '${unit.name} '
                                          '${formatRupiah(unit.sellPrice)}',
                                    )
                                    .join(' · '),
                          textAlign: TextAlign.end,
                        ),
                        onTap: _busy ? null : () => _stockIn(product),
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

final class _StockInRequest {
  const _StockInRequest({
    required this.unit,
    required this.qty,
    required this.unitPrice,
    required this.note,
  });

  final CwCatalogUnit unit;
  final int qty;
  final int unitPrice;
  final String? note;
}

class _StockInDialog extends StatefulWidget {
  const _StockInDialog({required this.product, this.initialUnit});

  final CwCatalogProduct product;

  /// Satuan yang dipilih dari hasil scan barcode; `null` = satuan dasar.
  final CwCatalogUnit? initialUnit;

  @override
  State<_StockInDialog> createState() => _StockInDialogState();
}

class _StockInDialogState extends State<_StockInDialog> {
  final _qty = TextEditingController();
  final _price = TextEditingController();
  final _note = TextEditingController();
  late CwCatalogUnit? _unit = widget.initialUnit ?? widget.product.baseUnit;
  String? _error;

  @override
  void dispose() {
    _qty.dispose();
    _price.dispose();
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    final unit = _unit;
    final qty = int.tryParse(_qty.text.trim());
    final price = parseRupiah(_price.text);
    if (unit == null) {
      setState(() => _error = 'Pilih satuan dulu.');
      return;
    }
    if (qty == null || qty <= 0) {
      setState(() => _error = 'Qty wajib angka > 0.');
      return;
    }
    if (price == null) {
      setState(() => _error = 'Harga beli per satuan wajib diisi.');
      return;
    }
    Navigator.of(context).pop(
      _StockInRequest(
        unit: unit,
        qty: qty,
        unitPrice: price,
        note: _note.text.trim().isEmpty ? null : _note.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final unit = _unit;
    final qty = int.tryParse(_qty.text.trim()) ?? 0;
    final price = parseRupiah(_price.text) ?? 0;
    return AlertDialog(
      key: const Key('cw-wh-stock-dialog'),
      title: Text('Stok masuk ${widget.product.name}'),
      content: SizedBox(
        width: 380,
        child: ListView(
          shrinkWrap: true,
          children: [
            if (widget.product.units.length > 1)
              DropdownButtonFormField<CwCatalogUnit>(
                key: const Key('cw-wh-stock-unit'),
                initialValue: unit,
                decoration: const InputDecoration(labelText: 'Satuan'),
                items: [
                  for (final item in widget.product.units)
                    DropdownMenuItem(value: item, child: Text(item.name)),
                ],
                onChanged: (value) => setState(() => _unit = value),
              ),
            TextField(
              key: const Key('cw-wh-stock-qty'),
              controller: _qty,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Qty masuk'),
            ),
            TextField(
              key: const Key('cw-wh-stock-price'),
              controller: _price,
              keyboardType: TextInputType.number,
              inputFormatters: const [RupiahInputFormatter()],
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Harga beli / satuan'),
            ),
            TextField(
              key: const Key('cw-wh-stock-note'),
              controller: _note,
              decoration: const InputDecoration(labelText: 'Catatan (opsional)'),
            ),
            const SizedBox(height: 8),
            Text('Total bayar: ${formatRupiah(qty * price)}'),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                key: const Key('cw-wh-stock-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('cw-wh-stock-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('cw-wh-stock-submit'),
          onPressed: _submit,
          child: const Text('Simpan stok masuk'),
        ),
      ],
    );
  }
}

final class _NewProductRequest {
  const _NewProductRequest({
    required this.name,
    required this.unitName,
    required this.sellPrice,
    required this.qty,
    required this.unitPrice,
    this.category,
    this.note,
  });

  final String name;
  final String? category;
  final String unitName;
  final int sellPrice;
  final int qty;
  final int unitPrice;
  final String? note;
}

class _NewProductDialog extends StatefulWidget {
  const _NewProductDialog();

  @override
  State<_NewProductDialog> createState() => _NewProductDialogState();
}

class _NewProductDialogState extends State<_NewProductDialog> {
  final _name = TextEditingController();
  final _category = TextEditingController();
  final _unit = TextEditingController(text: 'pcs');
  final _sellPrice = TextEditingController();
  final _qty = TextEditingController();
  final _price = TextEditingController();
  final _note = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _category.dispose();
    _unit.dispose();
    _sellPrice.dispose();
    _qty.dispose();
    _price.dispose();
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    final unit = _unit.text.trim();
    final sellPrice = parseRupiah(_sellPrice.text);
    final qty = int.tryParse(_qty.text.trim());
    final price = parseRupiah(_price.text);
    if (name.isEmpty) {
      setState(() => _error = 'Nama barang wajib diisi.');
      return;
    }
    if (unit.isEmpty) {
      setState(() => _error = 'Nama satuan wajib diisi.');
      return;
    }
    if (sellPrice == null) {
      setState(() => _error = 'Harga jual wajib diisi.');
      return;
    }
    if (qty == null || qty <= 0) {
      setState(() => _error = 'Qty masuk wajib angka > 0.');
      return;
    }
    if (price == null) {
      setState(() => _error = 'Harga beli wajib diisi.');
      return;
    }
    Navigator.of(context).pop(
      _NewProductRequest(
        name: name,
        category: _category.text.trim().isEmpty
            ? null
            : _category.text.trim(),
        unitName: unit,
        sellPrice: sellPrice,
        qty: qty,
        unitPrice: price,
        note: _note.text.trim().isEmpty ? null : _note.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final qty = int.tryParse(_qty.text.trim()) ?? 0;
    final price = parseRupiah(_price.text) ?? 0;
    return AlertDialog(
      key: const Key('cw-wh-new-dialog'),
      title: const Text('Usul barang baru'),
      content: SizedBox(
        width: 400,
        child: ListView(
          shrinkWrap: true,
          children: [
            TextField(
              key: const Key('cw-wh-new-name'),
              controller: _name,
              decoration: const InputDecoration(labelText: 'Nama barang'),
            ),
            TextField(
              key: const Key('cw-wh-new-category'),
              controller: _category,
              decoration: const InputDecoration(
                labelText: 'Kategori (opsional)',
              ),
            ),
            TextField(
              key: const Key('cw-wh-new-unit'),
              controller: _unit,
              decoration: const InputDecoration(labelText: 'Nama satuan dasar'),
            ),
            TextField(
              key: const Key('cw-wh-new-sell'),
              controller: _sellPrice,
              keyboardType: TextInputType.number,
              inputFormatters: const [RupiahInputFormatter()],
              decoration: const InputDecoration(labelText: 'Harga jual'),
            ),
            TextField(
              key: const Key('cw-wh-new-qty'),
              controller: _qty,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Qty masuk'),
            ),
            TextField(
              key: const Key('cw-wh-new-price'),
              controller: _price,
              keyboardType: TextInputType.number,
              inputFormatters: const [RupiahInputFormatter()],
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Harga beli / satuan'),
            ),
            TextField(
              key: const Key('cw-wh-new-note'),
              controller: _note,
              decoration: const InputDecoration(labelText: 'Catatan (opsional)'),
            ),
            const SizedBox(height: 8),
            Text('Total bayar: ${formatRupiah(qty * price)}'),
            const SizedBox(height: 8),
            const Text(
              'Barang baru tidak langsung bisa dijual; Admin mengonfirmasi '
              'saat Tutup Buku di O&A.',
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                key: const Key('cw-wh-new-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('cw-wh-new-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('cw-wh-new-submit'),
          onPressed: _submit,
          child: const Text('Simpan usulan'),
        ),
      ],
    );
  }
}
