/// Formulir restok / pembelian (`postPurchase`).
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/queries/product_queries.dart';
import '../../domain/queries/stock_queries.dart';
import '../../domain/services/costing.dart';
import '../../domain/services/domain_errors.dart';
import '../../domain/services/stock_service.dart';
import '../products/money_format.dart';
import 'stock_controllers.dart';

/// Formulir restok satu baris: produk, satuan, gudang, qty, total bayar.
class StockPurchaseForm extends StatefulWidget {
  const StockPurchaseForm({
    super.key,
    required this.service,
    required this.controller,
    required this.onSaved,
  });

  final StockService service;
  final StockPurchaseController controller;
  final VoidCallback onSaved;

  @override
  State<StockPurchaseForm> createState() => _StockPurchaseFormState();
}

class _StockPurchaseFormState extends State<StockPurchaseForm> {
  final _qty = TextEditingController();
  final _total = TextEditingController();
  List<ProductCatalogRow> _products = const [];
  List<WarehouseRow> _warehouses = const [];
  String? _productId;
  String? _unitId;
  String? _warehouseId;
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
    _qty.dispose();
    _total.dispose();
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
          _unitId ??= current.baseUnit?.id;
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

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (widget.controller.isBusy) return;
    final product = _selectedProduct;
    final qty = int.tryParse(_qty.text.trim());
    final total = parseRupiah(_total.text);
    if (product == null || _warehouseId == null) {
      setState(() {
        _error = 'Pilih produk dan gudang tujuan terlebih dahulu.';
      });
      return;
    }
    if (_unitId == null) {
      setState(() => _error = 'Produk ini belum punya satuan.');
      return;
    }
    if (qty == null || qty <= 0) {
      setState(() => _error = 'Jumlah beli wajib angka lebih dari 0.');
      return;
    }
    if (total == null || total < 0) {
      setState(() => _error = 'Total bayar wajib angka rupiah.');
      return;
    }
    setState(() => _error = null);
    try {
      final result = await widget.controller.submit(
        productId: product.id,
        productUnitId: _unitId!,
        warehouseId: _warehouseId!,
        qty: qty,
        totalAmount: total,
      );
      if (!mounted) return;
      _qty.clear();
      _total.clear();
      widget.onSaved();
      _showMessage(
        result.reusedExisting
            ? 'Restok ini sudah tercatat sebelumnya. Stok tidak ditambah lagi.'
            : 'Restok tercatat: $qty unit, modal '
                  '${formatRupiah(result.totalAmount)}.',
      );
    } on IdempotencyConflictException {
      if (!mounted) return;
      setState(() {
        _error =
            'Isian restok berubah sejak percobaan sebelumnya. Periksa lagi '
            'lalu simpan.';
      });
    } on DomainException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Restok gagal disimpan. Periksa isian lalu coba lagi.';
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
                  'Catat barang masuk dari supplier. Stok dan nilai modal '
                  'persediaan dihitung otomatis.',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey('purchase-product-${product?.id}'),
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
                      final selected = _findProduct(value);
                      setState(() {
                        _productId = value;
                        _unitId = selected?.baseUnit?.id;
                      });
                      widget.controller.markPayloadChanged();
                    },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey('purchase-unit-${product?.id}-$_unitId'),
              initialValue: _unitId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Satuan beli',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final unit in product?.units ?? const <ProductUnitRow>[])
                  DropdownMenuItem(
                    value: unit.id,
                    child: Text(
                      unit.conversionFactor == 1
                          ? unit.name
                          : '${unit.name} (isi ${unit.conversionFactor})',
                    ),
                  ),
              ],
              onChanged: widget.controller.isBusy
                  ? null
                  : (value) {
                      setState(() => _unitId = value);
                      widget.controller.markPayloadChanged();
                    },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey('purchase-warehouse-$_warehouseId'),
              initialValue: _warehouseId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Gudang tujuan',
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
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('purchase-qty'),
                    controller: _qty,
                    enabled: !widget.controller.isBusy,
                    keyboardType: TextInputType.number,
                    onChanged: (_) {
                      widget.controller.markPayloadChanged();
                      setState(() {});
                    },
                    decoration: const InputDecoration(
                      labelText: 'Jumlah beli',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    key: const Key('purchase-total'),
                    controller: _total,
                    enabled: !widget.controller.isBusy,
                    keyboardType: TextInputType.number,
                    inputFormatters: const [RupiahInputFormatter()],
                    onChanged: (_) {
                      widget.controller.markPayloadChanged();
                      setState(() {});
                    },
                    decoration: const InputDecoration(
                      labelText: 'Total bayar',
                      prefixText: 'Rp ',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            if (product != null) ...[
              const SizedBox(height: 8),
              Text(
                'Stok sekarang ${_productQty(product.id)}. '
                '${_conversionNote(product)}',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                key: const Key('purchase-error'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('purchase-save'),
              onPressed: widget.controller.isBusy ? null : _save,
              icon: widget.controller.isBusy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.add_box_outlined),
              label: Text(
                widget.controller.isBusy ? 'Menyimpan...' : 'Simpan Restok',
              ),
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

  String _conversionNote(ProductCatalogRow product) {
    final unitId = _unitId;
    if (unitId == null) return '';
    for (final unit in product.units) {
      if (unit.id != unitId || unit.conversionFactor == 1) continue;
      final qty = int.tryParse(_qty.text.trim());
      if (qty == null || qty <= 0) {
        return '1 ${unit.name} = ${unit.conversionFactor} '
            '${product.baseUnit?.name ?? 'satuan dasar'}.';
      }
      try {
        final baseQty = multiplyInt64(qty, unit.conversionFactor);
        return 'Masuk ke stok: $baseQty '
            '${product.baseUnit?.name ?? 'satuan dasar'}.';
      } on DomainException {
        return 'Jumlah terlalu besar. Periksa lagi.';
      }
    }
    return '';
  }
}
