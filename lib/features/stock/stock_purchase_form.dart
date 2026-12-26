/// Formulir restok / pembelian (`postPurchase`).
///
/// Alur batch: isi pemasok dulu, lalu tambahkan beberapa barang (produk,
/// satuan, qty, harga beli, harga jual, catatan) ke daftar batch. Satu batch
/// disimpan sebagai satu dokumen pembelian dengan satu pemasok.
///
/// Draf batch disimpan di DB SQLCipher lokal setiap kali berubah, sehingga
/// bertahan saat pengguna pindah layar atau aplikasi ditutup. Draf dihapus
/// setelah simpan sukses atau lewat tombol "Kosongkan draf".
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/queries/product_queries.dart';
import '../../domain/queries/stock_queries.dart';
import '../../domain/services/costing.dart';
import '../../domain/services/domain_errors.dart';
import '../../domain/services/product_service.dart';
import '../../domain/services/stock_service.dart';
import '../products/money_format.dart';
import '../products/product_form_screen.dart';
import '../common/barcode_scan_sheet.dart';
import '../common/dynamic_choice_field.dart';
import 'stock_controllers.dart';

/// Formulir restok berbatch: satu pemasok, banyak baris barang.
class StockPurchaseForm extends StatefulWidget {
  const StockPurchaseForm({
    super.key,
    required this.service,
    required this.controller,
    required this.onSaved,
    this.productService,
  });

  final StockService service;
  final StockPurchaseController controller;
  final VoidCallback onSaved;

  /// Layanan produk untuk mode tambah produk baru di dalam restok.
  final ProductService? productService;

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
    required this.sellPrice,
    this.note,
  });

  final ProductCatalogRow product;
  final ProductUnitRow unit;
  final int qty;
  final int unitPrice;
  final int sellPrice;
  final String? note;

  int get totalAmount => qty * unitPrice;
}

class _StockPurchaseFormState extends State<StockPurchaseForm> {
  final _supplier = TextEditingController();
  final _barcode = TextEditingController();
  final _qty = TextEditingController();
  final _price = TextEditingController();
  final _sellPrice = TextEditingController();
  final _note = TextEditingController();
  final List<_PurchaseDraftLine> _draft = <_PurchaseDraftLine>[];
  List<ProductCatalogRow> _products = const [];
  List<WarehouseRow> _warehouses = const [];
  List<String> _supplierOptions = const <String>[];
  String? _productId;
  String? _unitId;
  String? _warehouseId;
  String? _error;
  bool _inlineCreate = false;
  bool _restoring = false;
  Timer? _persistTimer;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    _loadOptions();
  }

  @override
  void dispose() {
    _persistTimer?.cancel();
    widget.controller.removeListener(_onControllerChanged);
    _supplier.dispose();
    _barcode.dispose();
    _qty.dispose();
    _price.dispose();
    _sellPrice.dispose();
    _note.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  void _loadOptions({String? selectProductId, String? selectUnitId}) {
    try {
      final products = widget.service.sellableProducts();
      final warehouses = widget.service.activeWarehouses();
      final suppliers = widget.service.supplierNames();
      setState(() {
        _products = products;
        _warehouses = warehouses;
        _supplierOptions = suppliers;
        _warehouseId ??= warehouses.isEmpty ? null : warehouses.first.id;
        if (products.isNotEmpty) {
          final previousProductId = _productId;
          final current =
              _findProduct(selectProductId) ??
              _findProduct(previousProductId) ??
              products.first;
          _productId = current.id;
          final preferredUnitId =
              selectUnitId ??
              (current.id == previousProductId ? _unitId : null) ??
              current.baseUnit?.id;
          _unitId = _findUnit(current, preferredUnitId)?.id ??
              current.baseUnit?.id;
          final initialUnit = _findUnit(current, _unitId);
          if (initialUnit != null &&
              _sellPrice.text.trim().isEmpty &&
              _price.text.trim().isEmpty) {
            _sellPrice.text = initialUnit.sellPrice > 0
                ? initialUnit.sellPrice.toString()
                : '';
            _price.text = initialUnit.buyPrice > 0
                ? initialUnit.buyPrice.toString()
                : '';
          }
        }
        _error = null;
      });
      if (!_restoring) {
        _restoreDraft();
      }
    } on DomainException catch (error) {
      setState(() => _error = error.message);
    }
  }

  /// Memuat draf yang tersimpan sekali saat form dibuka.
  void _restoreDraft() {
    _restoring = true;
    try {
      final draft = widget.service.loadRestockDraft();
      if (draft == null) return;
      final restored = <_PurchaseDraftLine>[];
      for (final line in draft.lines) {
        final product = _findProduct(line.productId);
        if (product == null) continue;
        final unit = _findUnit(product, line.productUnitId);
        if (unit == null) continue;
        restored.add(
          _PurchaseDraftLine(
            product: product,
            unit: unit,
            qty: line.qty,
            unitPrice: line.unitCost,
            sellPrice: line.sellPrice,
            note: line.note,
          ),
        );
      }
      setState(() {
        _supplier.text = draft.supplier;
        _warehouseId = draft.warehouseId ?? _warehouseId;
        _draft
          ..clear()
          ..addAll(restored);
      });
    } on DomainException catch (error) {
      setState(() => _error = error.message);
    } finally {
      _restoring = false;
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

  /// Menyimpan seluruh draf ke SQLCipher (debounce agar ketikan tidak
  /// menulis DB pada setiap huruf).
  void _schedulePersist() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 300), _persistDraft);
  }

  void _persistDraft() {
    if (_restoring) return;
    try {
      if (_draft.isEmpty && _supplier.text.trim().isEmpty) {
        widget.service.clearRestockDraft();
        return;
      }
      widget.service.saveRestockDraft(
        supplier: _supplier.text,
        warehouseId: _warehouseId,
        lines: [
          for (final line in _draft)
            RestockDraftLine(
              productId: line.product.id,
              productUnitId: line.unit.id,
              qty: line.qty,
              unitCost: line.unitPrice,
              sellPrice: line.sellPrice,
              note: line.note,
            ),
        ],
      );
    } on DomainException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  /// Menyalin harga jual master satuan ke kolom isian (bisa diedit).
  void _applyUnit(ProductCatalogRow product, ProductUnitRow unit) {
    _productId = product.id;
    _unitId = unit.id;
    _sellPrice.text = unit.sellPrice > 0 ? unit.sellPrice.toString() : '';
    _price.text = unit.buyPrice > 0 ? unit.buyPrice.toString() : '';
  }

  /// Mencari satuan lewat barcode, lalu memilih produk + satuannya.
  void _lookupBarcode({String? code}) {
    final value = (code ?? _barcode.text).trim();
    if (value.isEmpty) return;
    for (final product in _products) {
      for (final unit in product.units) {
        if (unit.barcode == value) {
          setState(() {
            _error = null;
            _applyUnit(product, unit);
            _barcode.clear();
          });
          widget.controller.markPayloadChanged();
          _showMessage('${product.name} (${unit.name}) dipilih dari barcode.');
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

  void _addLine() {
    if (widget.controller.isBusy) return;
    if (_requireSupplier() == null) return;
    final product = _selectedProduct;
    final unit = _selectedUnit;
    final qty = int.tryParse(_qty.text.trim());
    final price = parseRupiah(_price.text);
    final sellText = _sellPrice.text.trim();
    final sellPrice = sellText.isEmpty ? 0 : parseRupiah(sellText);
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
    if (sellPrice == null || sellPrice <= 0) {
      setState(() => _error = 'Harga jual wajib diisi.');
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
          sellPrice: sellPrice,
          note: _note.text.trim().isEmpty ? null : _note.text.trim(),
        ),
      );
      _qty.clear();
      _price.clear();
      _sellPrice.clear();
      _note.clear();
      _barcode.clear();
    });
    widget.controller.markPayloadChanged();
    _persistTimer?.cancel();
    _persistDraft();
  }

  void _removeLine(int index) {
    setState(() {
      _draft.removeAt(index);
      _error = null;
    });
    widget.controller.markPayloadChanged();
    _persistTimer?.cancel();
    _persistDraft();
  }

  Future<void> _clearDraft() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Kosongkan draf?'),
        content: const Text(
          'Semua barang di batch ini akan dihapus. Tindakan ini tidak bisa '
          'dibatalkan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Kosongkan'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    _persistTimer?.cancel();
    setState(() {
      _draft.clear();
      _supplier.clear();
      _barcode.clear();
      _qty.clear();
      _price.clear();
      _sellPrice.clear();
      _note.clear();
      _error = null;
    });
    try {
      widget.service.clearRestockDraft();
    } on DomainException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
    _showMessage('Draf restok dikosongkan.');
  }

  Future<void> _toggleInlineCreate() async {
    if (_inlineCreate) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Kembali ke daftar barang?'),
          content: const Text(
            'Isian produk baru akan ditutup. Barang yang sudah masuk batch '
            'tetap aman di draf.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Kembali'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      setState(() => _inlineCreate = false);
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Ingin menambah produk baru?'),
        content: const Text(
          'Form tambah produk akan dibuka di tempat ini. Produk baru harus '
          'disimpan dulu sebelum bisa dimasukkan ke batch restok.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Konfirmasi'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _inlineCreate = true);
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
              sellPrice: line.sellPrice,
            ),
        ],
      );
      if (!mounted) return;
      _persistTimer?.cancel();
      setState(() => _draft.clear());
      widget.service.clearRestockDraft();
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
            DynamicChoiceField(
              fieldKey: const Key('purchase-supplier'),
              addButtonKey: const Key('purchase-supplier-add'),
              addFieldKey: const Key('purchase-supplier-new'),
              addTitle: 'Tambah Pemasok',
              controller: _supplier,
              options: _supplierOptions,
              enabled: !widget.controller.isBusy,
              labelText: 'Pemasok (wajib)',
              hintText: 'Nama toko / pemasok barang',
              helperText: 'Wajib diisi sebelum barang ditambahkan.',
              onChanged: (_) {
                widget.controller.markPayloadChanged();
                _schedulePersist();
                setState(() => _error = null);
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
                      _schedulePersist();
                    },
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Tambah Barang',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                IconButton.filledTonal(
                  key: const Key('purchase-new-product'),
                  tooltip: _inlineCreate
                      ? 'Kembali ke daftar barang'
                      : 'Tambah produk baru',
                  onPressed: widget.controller.isBusy
                      ? null
                      : _toggleInlineCreate,
                  icon: Icon(_inlineCreate ? Icons.remove : Icons.add),
                ),
              ],
            ),
            if (_inlineCreate)
              _InlineProductForm(
                productService:
                    widget.productService ??
                    ProductService(session: widget.service.session),
                onSaved: (saved) {
                  setState(() => _inlineCreate = false);
                  _loadOptions(
                    selectProductId: saved.id,
                    selectUnitId: saved.baseUnit?.id,
                  );
                  _showMessage(
                    'Produk ${saved.name} ditambahkan. Lengkapi jumlah dan '
                    'harga beli untuk memasukkannya ke batch.',
                  );
                },
              )
            else ...[
              if (_products.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'Belum ada produk aktif. Tambah produk dulu lewat tombol '
                    '+ di atas.',
                    style: theme.textTheme.bodyMedium,
                  ),
                )
              else ...[
                TextField(
                  key: const Key('purchase-barcode'),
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
                          key: const Key('purchase-barcode-search'),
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
                            key: const Key('purchase-barcode-scan'),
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
                            if (selected != null) {
                              final base = selected.baseUnit;
                              if (base != null) {
                                _sellPrice.text = base.sellPrice > 0
                                    ? base.sellPrice.toString()
                                    : '';
                                _price.text = base.buyPrice > 0
                                    ? base.buyPrice.toString()
                                    : '';
                              }
                            }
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
                    for (final item in product?.units ??
                        const <ProductUnitRow>[])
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
                          final selected = _selectedProduct;
                          setState(() {
                            _unitId = value;
                            if (selected != null) {
                              final chosen = _findUnit(selected, value);
                              if (chosen != null) {
                                _sellPrice.text = chosen.sellPrice > 0
                                    ? chosen.sellPrice.toString()
                                    : '';
                                _price.text = chosen.buyPrice > 0
                                    ? chosen.buyPrice.toString()
                                    : '';
                              }
                            }
                          });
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
                  key: const Key('purchase-sell-price'),
                  controller: _sellPrice,
                  enabled: !widget.controller.isBusy,
                  keyboardType: TextInputType.number,
                  inputFormatters: const [RupiahInputFormatter()],
                  onChanged: (_) => widget.controller.markPayloadChanged(),
                  decoration: const InputDecoration(
                    labelText: 'Harga jual / satuan (wajib)',
                    prefixText: 'Rp ',
                    helperText:
                        'Terisi dari harga jual terakhir. Simpan restok juga '
                        'memperbarui harga jual master.',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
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
              ],
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Barang di batch ini',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                if (_draft.isNotEmpty)
                  TextButton.icon(
                    key: const Key('purchase-clear-draft'),
                    onPressed: widget.controller.isBusy ? null : _clearDraft,
                    icon: const Icon(Icons.delete_sweep_outlined),
                    label: const Text('Kosongkan draf'),
                  ),
              ],
            ),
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
                      '${formatRupiah(_draft[index].totalAmount)} · jual '
                      '${formatRupiah(_draft[index].sellPrice)}'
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

/// Pembungkus form produk yang dipasang di dalam area "Tambah barang".
class _InlineProductForm extends StatelessWidget {
  const _InlineProductForm({
    required this.productService,
    required this.onSaved,
  });

  final ProductService productService;
  final ValueChanged<ProductCatalogRow> onSaved;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: ProductFormScreen(
          service: productService,
          embedded: true,
          onSaved: onSaved,
        ),
      ),
    );
  }
}
