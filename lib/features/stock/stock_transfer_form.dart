/// Formulir transfer antar gudang (`postTransfer`, langsung completed).
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/queries/product_queries.dart';
import '../../domain/queries/stock_queries.dart';
import '../../domain/services/domain_errors.dart';
import '../../domain/services/stock_service.dart';
import 'stock_controllers.dart';

/// Formulir transfer stok. Bila toko hanya punya satu gudang, tampil
/// penjelasan ramah tanpa CRUD gudang baru.
class StockTransferForm extends StatefulWidget {
  const StockTransferForm({
    super.key,
    required this.service,
    required this.controller,
    required this.onSaved,
  });

  final StockService service;
  final StockTransferController controller;
  final VoidCallback onSaved;

  @override
  State<StockTransferForm> createState() => _StockTransferFormState();
}

class _StockTransferFormState extends State<StockTransferForm> {
  final _qty = TextEditingController();
  List<ProductCatalogRow> _products = const [];
  List<WarehouseRow> _warehouses = const [];
  String? _productId;
  String? _unitId;
  String? _fromId;
  String? _toId;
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
        if (warehouses.length >= 2) {
          _fromId ??= warehouses.first.id;
          _toId ??= warehouses
              .firstWhere((warehouse) => warehouse.id != _fromId)
              .id;
        }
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
    if (product == null || _unitId == null) {
      setState(() => _error = 'Pilih produk dan satuannya terlebih dahulu.');
      return;
    }
    if (_fromId == null || _toId == null) {
      setState(() => _error = 'Pilih gudang asal dan gudang tujuan.');
      return;
    }
    if (_fromId == _toId) {
      setState(() => _error = 'Gudang asal dan tujuan wajib berbeda.');
      return;
    }
    if (qty == null || qty <= 0) {
      setState(() => _error = 'Jumlah transfer wajib angka lebih dari 0.');
      return;
    }
    setState(() => _error = null);
    try {
      final outcome = await widget.controller.submit(
        fromWarehouseId: _fromId!,
        toWarehouseId: _toId!,
        productId: product.id,
        productUnitId: _unitId!,
        qty: qty,
      );
      if (!mounted) return;
      _qty.clear();
      widget.onSaved();
      _showMessage(
        outcome.alreadyRecorded
            ? 'Transfer ini sudah tercatat sebelumnya. Tidak ada stok yang '
                  'dipindahkan lagi.'
            : 'Transfer tercatat: $qty unit dipindahkan.',
      );
    } on DomainException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Transfer gagal disimpan. Periksa isian lalu coba lagi.';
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
    if (_warehouses.length < 2) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Card(
              key: const Key('transfer-single-warehouse'),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.warehouse_outlined,
                      size: 40,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Toko ini baru punya satu gudang',
                      style: theme.textTheme.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Transfer antar gudang belum diperlukan. Semua stok masih '
                      'tersimpan di satu tempat, jadi tidak ada yang perlu '
                      'dipindahkan.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (_products.isEmpty) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              'Belum ada produk aktif. Tambah produk dulu di menu Produk.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge,
            ),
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
                  'Pindahkan stok antar gudang. Stok total toko tidak berubah; '
                  'hanya lokasi barangnya yang berpindah.',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey('transfer-from-$_fromId'),
              initialValue: _fromId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Gudang asal',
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
                      setState(() => _fromId = value);
                      widget.controller.markPayloadChanged();
                    },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey('transfer-to-$_toId'),
              initialValue: _toId,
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
                      setState(() => _toId = value);
                      widget.controller.markPayloadChanged();
                    },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey('transfer-product-${product?.id}'),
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
              key: ValueKey('transfer-unit-${product?.id}-$_unitId'),
              initialValue: _unitId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Satuan',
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
            TextField(
              key: const Key('transfer-qty'),
              controller: _qty,
              enabled: !widget.controller.isBusy,
              keyboardType: TextInputType.number,
              onChanged: (_) => widget.controller.markPayloadChanged(),
              decoration: const InputDecoration(
                labelText: 'Jumlah dipindahkan',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                key: const Key('transfer-error'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('transfer-save'),
              onPressed: widget.controller.isBusy ? null : _save,
              icon: widget.controller.isBusy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.swap_horiz),
              label: Text(
                widget.controller.isBusy ? 'Menyimpan...' : 'Simpan Transfer',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
