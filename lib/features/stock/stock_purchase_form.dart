/// Formulir restok / pembelian (`postPurchase`).
///
/// Alur batch: isi pemasok dulu, lalu tambahkan beberapa barang (produk,
/// satuan, qty, harga beli, catatan) ke daftar batch. Satu batch disimpan
/// sebagai satu dokumen pembelian dengan satu pemasok.
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/queries/product_queries.dart';
import '../../domain/queries/stock_queries.dart';
import '../../domain/services/costing.dart';
import '../../domain/services/domain_errors.dart';
import '../../domain/services/stock_service.dart';
import '../products/money_format.dart';
import 'stock_controllers.dart';

/// Formulir restok berbatch: satu pemasok, banyak baris barang.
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

/// Satu baris draft batch restok (belum disimpan).
final class _PurchaseDraftLine {
  const _PurchaseDraftLine({
    required this.product,
    required this.unit,
    required this.qty,
    required this.unitPrice,
    this.note,
  });

  final ProductCatalogRow product;
  final ProductUnitRow unit;
  final int qty;
  final int unitPrice;
  final String? note;

  int get totalAmount => qty * unitPrice;
}

class _StockPurchaseFormState extends State<StockPurchaseForm> {
  final _supplier = TextEditingController();
  final _qty = TextEditingController();
  final _price = TextEditingController();
  final _note = TextEditingController();
  final List<_PurchaseDraftLine> _draft = <_PurchaseDraftLine>[];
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
    _supplier.dispose();
    _qty.dispose();
    _price.dispose();
    _note.dispose();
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

  ProductUnitRow? _findUnit(ProductCatalogRow? product, String? id) {
    if (product == null) return null;
    for (final unit in product.units) {
      if (unit.id == id) return unit;
    }
    return product.baseUnit;
  }

  ProductUnitRow? get _selectedUnit => _findUnit(_selectedProduct, _unitId);

  int get _draftTotal {
    var total = 0;
    for (final line in _draft) {
      total += line.totalAmount;
    }
    return total;
  }

  /// Pemasok wajib terisi sebelum barang boleh masuk batch.
  String? _requireSupplier() {
    final supplierName = _supplier.text.trim();
    if (supplierName.isEmpty) {
      setState(() => _error = 'Nama pemasok wajib diisi sebelum menambah '
          'barang.');
      return null;
    }
    return supplierName;
  }

  void _addLine() {
    if (widget.controller.isBusy) return;
    if (_requireSupplier() == null) return;
    final product = _selectedProduct;
    final unit = _selectedUnit;
    final qty = int.tryParse(_qty.text.trim());
    final price = parseRupiah(_price.text);
    if (product == null || unit == null) {
      setState(() => _error = 'Pilih produk dan satuannya dulu.');
      return;
    }
    if (qty == null || qty <= 0) {
      setState(() => _error = 'Jumlah beli wajib angka lebih dari 0.');
      return;
    }
    if (price == null) {
      setState(() => _error = 'Harga beli per satuan wajib diisi.');
      return;
    }
    setState(() {
      _error = null;
      _draft.add(
        _PurchaseDraftLine(
          product: product,
          unit: unit,
          qty: qty,
          unitPrice: price,
          note: _note.text.trim().isEmpty ? null : _note.text.trim(),
        ),
      );
      _qty.clear();
      _price.clear();
      _note.clear();
    });
    widget.controller.markPayloadChanged();
  }

  void _removeLine(int index) {
    setState(() {
      _draft.removeAt(index);
      _error = null;
    });
    widget.controller.markPayloadChanged();
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (widget.controller.isBusy) return;
    final supplierName = _requireSupplier();
    if (supplierName == null) return;
    if (_warehouseId == null) {
      setState(() => _error = 'Pilih gudang tujuan terlebih dahulu.');
      return;
    }
    if (_draft.isEmpty) {
      setState(() => _error = 'Batch restok masih kosong. Tambah barang dulu.');
      return;
    }
    setState(() => _error = null);
    final lineCount = _draft.length;
    try {
      final result = await widget.controller.submitBatch(
        supplierName: supplierName,
        warehouseId: _warehouseId!,
        lines: [
          for (final line in _draft)
            StockPurchaseLineInput(
              productId: line.product.id,
              productUnitId: line.unit.id,
              qty: line.qty,
              totalAmount: line.totalAmount,
              note: line.note,
            ),
        ],
      );
      if (!mounted) return;
      setState(() => _draft.clear());
      widget.onSaved();
      _showMessage(
        result.reusedExisting
            ? 'Restok ini sudah tercatat sebelumnya. Stok tidak ditambah lagi.'
            : 'Batch restok tercatat: $lineCount barang, modal '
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
    final unit = _selectedUnit;
    final qty = int.tryParse(_qty.text.trim()) ?? 0;
    final price = parseRupiah(_price.text) ?? 0;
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
                  'Catat barang masuk dari supplier. Isi pemasok dulu, '
                  'tambahkan beberapa barang, lalu simpan satu batch. Stok '
                  'dan nilai modal dihitung otomatis.',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('purchase-supplier'),
              controller: _supplier,
              enabled: !widget.controller.isBusy,
              textCapitalization: TextCapitalization.words,
              onChanged: (_) {
                widget.controller.markPayloadChanged();
                setState(() => _error = null);
              },
              decoration: const InputDecoration(
                labelText: 'Pemasok (wajib)',
                hintText: 'Nama toko / pemasok barang',
                border: OutlineInputBorder(),
                helperText: 'Wajib diisi sebelum barang ditambahkan.',
              ),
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
            const SizedBox(height: 16),
            Text('Tambah barang', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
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
              initialValue: unit?.id,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Satuan beli',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final item in product?.units ?? const <ProductUnitRow>[])
                  DropdownMenuItem(
                    value: item.id,
                    child: Text(
                      item.conversionFactor == 1
                          ? item.name
                          : '${item.name} (isi ${item.conversionFactor})',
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
                    key: const Key('purchase-price'),
                    controller: _price,
                    enabled: !widget.controller.isBusy,
                    keyboardType: TextInputType.number,
                    inputFormatters: const [RupiahInputFormatter()],
                    onChanged: (_) {
                      widget.controller.markPayloadChanged();
                      setState(() {});
                    },
                    decoration: const InputDecoration(
                      labelText: 'Harga beli / satuan',
                      prefixText: 'Rp ',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('purchase-note'),
              controller: _note,
              enabled: !widget.controller.isBusy,
              decoration: const InputDecoration(
                labelText: 'Catatan baris (opsional)',
                border: OutlineInputBorder(),
              ),
            ),
            if (product != null && unit != null) ...[
              const SizedBox(height: 8),
              Text(
                'Stok sekarang ${_productQty(product.id)}. '
                '${_conversionNote(product, unit, qty)}',
                style: theme.textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 8),
            Text(
              'Total baris: ${formatRupiah(qty * price)}',
              key: const Key('purchase-line-total'),
            ),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              key: const Key('purchase-add-line'),
              onPressed: widget.controller.isBusy ? null : _addLine,
              icon: const Icon(Icons.add_circle_outline),
              label: const Text('Tambah ke batch'),
            ),
            const SizedBox(height: 16),
            Text('Barang di batch ini', style: theme.textTheme.titleMedium),
            if (_draft.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Batch masih kosong. Tambahkan barang di atas.',
                ),
              )
            else
              for (var index = 0; index < _draft.length; index++)
                Card(
                  child: ListTile(
                    key: Key('purchase-draft-$index'),
                    title: Text(
                      '${_draft[index].product.name} · '
                      '${_draft[index].unit.name}',
                    ),
                    subtitle: Text(
                      '${_draft[index].qty} × '
                      '${formatRupiah(_draft[index].unitPrice)} = '
                      '${formatRupiah(_draft[index].totalAmount)}'
                      '${_draft[index].note == null ? '' : ' · ${_draft[index].note}'}',
                    ),
                    trailing: IconButton(
                      key: Key('purchase-draft-remove-$index'),
                      tooltip: 'Hapus baris',
                      onPressed: widget.controller.isBusy
                          ? null
                          : () => _removeLine(index),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ),
                ),
            if (_draft.isNotEmpty) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Text('Total batch', style: theme.textTheme.titleMedium),
                  const Spacer(),
                  Text(
                    formatRupiah(_draftTotal),
                    key: const Key('purchase-draft-total'),
                    style: theme.textTheme.titleMedium,
                  ),
                ],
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

  String _conversionNote(
    ProductCatalogRow product,
    ProductUnitRow unit,
    int qty,
  ) {
    if (unit.conversionFactor == 1) return '';
    final baseName = product.baseUnit?.name ?? 'satuan dasar';
    if (qty <= 0) {
      return '1 ${unit.name} = ${unit.conversionFactor} $baseName.';
    }
    try {
      final baseQty = multiplyInt64(qty, unit.conversionFactor);
      return 'Masuk ke stok: $baseQty $baseName.';
    } on DomainException {
      return 'Jumlah terlalu besar. Periksa lagi.';
    }
  }
}
