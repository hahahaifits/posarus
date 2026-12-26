/// Formulir koreksi / penyesuaian stok (`postAdjustment`).
library;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/queries/product_queries.dart';
import '../../domain/queries/stock_queries.dart';
import '../../domain/services/domain_errors.dart';
import '../../domain/services/stock_service.dart';
import '../common/barcode_scan_sheet.dart';
import '../products/money_format.dart';
import 'stock_controllers.dart';

/// Formulir koreksi stok: tambah/kurang, alasan wajib, modal opsional.
///
/// `docs/rules.md` hanya mewajibkan PIN admin untuk void penjualan, jadi
/// koreksi stok tidak meminta PIN.
class StockAdjustmentForm extends StatefulWidget {
  const StockAdjustmentForm({
    super.key,
    required this.service,
    required this.controller,
    required this.onSaved,
  });

  final StockService service;
  final StockAdjustmentController controller;
  final VoidCallback onSaved;

  @override
  State<StockAdjustmentForm> createState() => _StockAdjustmentFormState();
}

class _StockAdjustmentFormState extends State<StockAdjustmentForm> {
  final _barcode = TextEditingController();
  final _qty = TextEditingController();
  final _reason = TextEditingController();
  final _unitCost = TextEditingController();
  List<ProductCatalogRow> _products = const [];
  List<WarehouseRow> _warehouses = const [];
  String? _productId;
  String? _warehouseId;
  bool _add = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    _loadOptions();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _barcode.dispose();
    _qty.dispose();
    _reason.dispose();
    _unitCost.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  void _loadOptions() {
    try {
      final products = widget.service.sellableProducts();
      final warehouses = widget.service.activeWarehouses();
      setState(() {
        _products = products;
        _warehouses = warehouses;
        _warehouseId ??= warehouses.isEmpty ? null : warehouses.first.id;
        if (products.isNotEmpty) {
          final current = _findProduct(_productId) ?? products.first;
          _productId = current.id;
        }
        _error = null;
      });
    } on DomainException catch (error) {
      setState(() => _error = error.message);
    }
  }

  ProductCatalogRow? _findProduct(String? id) {
    for (final product in _products) {
      if (product.id == id) return product;
    }
    return null;
  }

  ProductCatalogRow? get _selectedProduct => _findProduct(_productId);

  /// Mencari produk lewat barcode satuan mana pun, lalu memilih produknya.
  void _lookupBarcode({String? code}) {
    final value = (code ?? _barcode.text).trim();
    if (value.isEmpty) return;
    for (final product in _products) {
      for (final unit in product.units) {
        if (unit.barcode == value) {
          setState(() {
            _productId = product.id;
            _barcode.clear();
            _error = null;
          });
          widget.controller.markPayloadChanged();
          _showMessage('${product.name} dipilih dari barcode.');
          return;
        }
      }
    }
    setState(() => _error = 'Barcode belum terdaftar.');
  }

  Future<void> _scanBarcode() async {
    FocusScope.of(context).unfocus();
    final code = await showBarcodeScanSheet(context);
    if (!mounted || code == null) return;
    _barcode.text = code.trim();
    _lookupBarcode(code: code);
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (widget.controller.isBusy) return;
    final product = _selectedProduct;
    final qty = int.tryParse(_qty.text.trim());
    final reason = _reason.text.trim();
    final unitCost = _add ? parseRupiah(_unitCost.text) : null;
    if (product == null || _warehouseId == null) {
      setState(() {
        _error = 'Pilih produk dan gudang terlebih dahulu.';
      });
      return;
    }
    if (qty == null || qty <= 0) {
      setState(() => _error = 'Jumlah koreksi wajib angka lebih dari 0.');
      return;
    }
    if (reason.isEmpty) {
      setState(() => _error = 'Alasan koreksi wajib diisi.');
      return;
    }
    if (_add && _unitCost.text.trim().isNotEmpty && unitCost == null) {
      setState(() => _error = 'Modal per unit wajib angka rupiah.');
      return;
    }
    setState(() => _error = null);
    try {
      final result = await widget.controller.submit(
        productId: product.id,
        warehouseId: _warehouseId!,
        add: _add,
        qty: qty,
        reason: reason,
        unitCost: unitCost,
      );
      if (!mounted) return;
      _qty.clear();
      _reason.clear();
      _unitCost.clear();
      widget.onSaved();
      final direction = result.qtyDelta > 0 ? 'menambah' : 'mengurangi';
      _showMessage(
        'Koreksi tercatat: $direction ${result.qtyDelta.abs()} unit. '
        'Sisa stok ${result.stockQty}.',
      );
    } on IdempotencyConflictException {
      if (!mounted) return;
      setState(() {
        _error =
            'Isian koreksi berubah sejak percobaan sebelumnya. Periksa lagi '
            'lalu simpan.';
      });
    } on DomainException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Koreksi stok gagal disimpan. Periksa isian lalu coba lagi.';
      });
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_products.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Belum ada produk aktif. Tambah produk dulu di menu Produk.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge,
          ),
        ),
      );
    }
    final product = _selectedProduct;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              color: theme.colorScheme.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  'Koreksi dipakai untuk barang rusak, hilang, atau salah hitung. '
                  'Riwayat lama tidak dihapus; sistem mencatat koreksi baru.',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('adjustment-barcode'),
              controller: _barcode,
              enabled: !widget.controller.isBusy,
              textInputAction: TextInputAction.search,
              onSubmitted: (value) {
                widget.controller.markPayloadChanged();
                _lookupBarcode(code: value);
              },
              decoration: InputDecoration(
                labelText: 'Scan / cari barcode (opsional)',
                hintText: 'Arahkan scanner atau ketik barcode',
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      key: const Key('adjustment-barcode-search'),
                      tooltip: 'Cari barcode',
                      onPressed: widget.controller.isBusy
                          ? null
                          : () {
                              widget.controller.markPayloadChanged();
                              _lookupBarcode();
                            },
                      icon: const Icon(Icons.search),
                    ),
                    if (defaultTargetPlatform == TargetPlatform.android)
                      IconButton(
                        key: const Key('adjustment-barcode-scan'),
                        tooltip: 'Scan dengan kamera',
                        onPressed: widget.controller.isBusy
                            ? null
                            : _scanBarcode,
                        icon: const Icon(Icons.photo_camera_outlined),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey('adjustment-product-${product?.id}'),
              initialValue: product?.id,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Produk',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final item in _products)
                  DropdownMenuItem(value: item.id, child: Text(item.name)),
              ],
              onChanged: widget.controller.isBusy
                  ? null
                  : (value) {
                      setState(() => _productId = value);
                      widget.controller.markPayloadChanged();
                    },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey('adjustment-warehouse-$_warehouseId'),
              initialValue: _warehouseId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Gudang',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final warehouse in _warehouses)
                  DropdownMenuItem(
                    value: warehouse.id,
                    child: Text(warehouse.name),
                  ),
              ],
              onChanged: widget.controller.isBusy
                  ? null
                  : (value) {
                      setState(() => _warehouseId = value);
                      widget.controller.markPayloadChanged();
                    },
            ),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              key: const Key('adjustment-direction'),
              segments: const [
                ButtonSegment(value: true, label: Text('Tambah stok')),
                ButtonSegment(value: false, label: Text('Kurangi stok')),
              ],
              selected: {_add},
              onSelectionChanged: widget.controller.isBusy
                  ? null
                  : (selection) {
                      setState(() => _add = selection.first);
                      widget.controller.markPayloadChanged();
                    },
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('adjustment-qty'),
              controller: _qty,
              enabled: !widget.controller.isBusy,
              keyboardType: TextInputType.number,
              onChanged: (_) {
                widget.controller.markPayloadChanged();
                setState(() {});
              },
              decoration: InputDecoration(
                labelText: 'Jumlah koreksi (satuan dasar)',
                helperText: product == null
                    ? null
                    : 'Satuan dasar: '
                          '${product.baseUnit?.name ?? 'satuan'}. Stok sekarang '
                          '${_productQty(product.id)}.',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('adjustment-reason'),
              controller: _reason,
              enabled: !widget.controller.isBusy,
              maxLength: 120,
              onChanged: (_) => widget.controller.markPayloadChanged(),
              decoration: const InputDecoration(
                labelText: 'Alasan koreksi (wajib)',
                hintText: 'Contoh: rusak kena air',
                border: OutlineInputBorder(),
                counterText: '',
              ),
            ),
            if (_add) ...[
              const SizedBox(height: 12),
              TextField(
                key: const Key('adjustment-unit-cost'),
                controller: _unitCost,
                enabled: !widget.controller.isBusy,
                keyboardType: TextInputType.number,
                inputFormatters: const [RupiahInputFormatter()],
                onChanged: (_) => widget.controller.markPayloadChanged(),
                decoration: const InputDecoration(
                  labelText: 'Modal per unit (opsional)',
                  prefixText: 'Rp ',
                  helperText: 'Isi bila modal barang ini diketahui. Kosongkan bila belum.',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                key: const Key('adjustment-error'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('adjustment-save'),
              onPressed: widget.controller.isBusy ? null : _save,
              icon: widget.controller.isBusy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.tune),
              label: Text(
                widget.controller.isBusy ? 'Menyimpan...' : 'Simpan Koreksi',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Catatan: PIN admin hanya diminta untuk void penjualan, sesuai '
              'aturan toko.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  int _productQty(String productId) {
    for (final row in widget.service.stockRows(activeOnly: false)) {
      if (row.productId == productId) return row.stockQty;
    }
    return 0;
  }
}
