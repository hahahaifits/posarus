/// Layar Gudang aplikasi `C&W`: catat stok masuk per batch dan usulkan barang
/// baru ke `O&A`.
///
/// Alur batch: isi pemasok dulu, tambah beberapa barang (qty, harga, catatan),
/// lalu simpan satu batch. Daftar barang yang masuk di batch saat ini dan
/// riwayat batch tampil di layar ini; katalog lengkap ada di menu Katalog.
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
import '../common/dynamic_choice_field.dart';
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
  final _supplier = TextEditingController();
  final _search = TextEditingController();
  final List<_BatchDraftLine> _draft = <_BatchDraftLine>[];
  List<CwCatalogProduct> _catalog = const <CwCatalogProduct>[];
  List<CwPurchaseBatch> _batches = const <CwPurchaseBatch>[];
  List<String> _supplierOptions = const <String>[];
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
    _supplier.dispose();
    super.dispose();
  }

  void _onSearchChanged() => setState(() {});

  void _reload() {
    try {
      setState(() {
        _catalog = widget.facade.catalog(
          query: _search.text,
          sellableOnly: false,
        );
        _batches = widget.facade.purchaseBatches();
        _supplierOptions = widget.facade.supplierNames();
        _pending = widget.facade.pendingEventCount();
        _error = null;
      });
    } on CwPosFacadeException catch (error) {
      setState(() {
        _catalog = const <CwCatalogProduct>[];
        _batches = const <CwPurchaseBatch>[];
        _supplierOptions = const <String>[];
        _pending = 0;
        _error = error.message;
      });
    }
  }

  /// Nama pemasok batch; wajib diisi sebelum barang boleh ditambahkan.
  String? _requireSupplier() {
    final name = _supplier.text.trim();
    if (name.isEmpty) {
      setState(
        () => _error = 'Isi pemasok (atau pemasok/consignor) dulu sebelum '
            'menambah barang.',
      );
      return null;
    }
    return name;
  }

  Future<void> _addProduct(
    CwCatalogProduct product, {
    CwCatalogUnit? scannedUnit,
  }) async {
    if (_requireSupplier() == null) return;
    final unit = scannedUnit ??
        (product.units.length > 1
            ? await _pickUnit(product)
            : product.baseUnit);
    if (unit == null || !mounted) {
      return;
    }
    final line = await showDialog<_BatchDraftLine>(
      context: context,
      builder: (context) => _StockLineDialog(product: product, unit: unit),
    );
    if (line == null || !mounted) {
      return;
    }
    setState(() {
      _error = null;
      _notice = null;
      _draft.add(line);
    });
  }

  Future<void> _editLine(int index) async {
    final current = _draft[index];
    final line = await showDialog<_BatchDraftLine>(
      context: context,
      builder: (context) => _StockLineDialog(
        product: current.product,
        unit: current.unit,
        initial: current,
      ),
    );
    if (line == null || !mounted) return;
    setState(() {
      _draft[index] = line;
      _error = null;
    });
  }

  void _removeLine(int index) {
    setState(() {
      _draft.removeAt(index);
      _error = null;
    });
  }

  /// Membatalkan seluruh isi batch yang belum disimpan.
  ///
  /// Pemasok dibiarkan terisi supaya pengguna bisa langsung menyusun batch
  /// baru; hanya baris barang yang dihapus.
  Future<void> _cancelBatch() async {
    if (_busy || _draft.isEmpty) return;
    final count = _draft.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('cw-wh-cancel-batch-dialog'),
        title: const Text('Batalkan batch ini?'),
        content: Text(
          '$count barang yang belum disimpan akan dihapus dari batch. '
          'Pemasok tetap terisi.',
        ),
        actions: [
          TextButton(
            key: const Key('cw-wh-cancel-batch-keep'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Lanjutkan isi'),
          ),
          FilledButton(
            key: const Key('cw-wh-cancel-batch-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Batalkan batch'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _draft.clear();
      _error = null;
      _notice = 'Batch dibatalkan. $count barang dihapus dari batch.';
    });
  }

  Future<CwCatalogUnit?> _pickUnit(CwCatalogProduct product) {
    return showDialog<CwCatalogUnit>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('cw-wh-unit-dialog'),
        title: Text(product.name),
        content: SizedBox(
          width: 360,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final unit in product.units)
                ListTile(
                  key: Key('cw-wh-unit-${unit.id}'),
                  title: Text(unit.name),
                  subtitle: Text(
                    unit.isBaseUnit
                        ? 'Satuan dasar'
                        : '1 ${unit.name} = ${unit.conversionFactor} satuan '
                              'dasar',
                  ),
                  onTap: () => Navigator.of(context).pop(unit),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const Key('cw-wh-unit-cancel'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Batal'),
          ),
        ],
      ),
    );
  }

  /// Membuka tambah barang untuk barcode yang dibaca kamera/scanner.
  void _handleBarcode(String rawCode) {
    final code = rawCode.trim();
    if (code.isEmpty) return;
    if (_requireSupplier() == null) return;
    final match = widget.facade.findByBarcode(code, sellableOnly: false);
    if (match == null) {
      setState(
        () => _error =
            'Barcode $code tidak ditemukan di katalog Gudang. Muat ulang '
            'katalog atau usulkan barang baru.',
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

  int get _draftTotal {
    var total = 0;
    for (final line in _draft) {
      total += line.lineTotal;
    }
    return total;
  }

  Future<void> _saveBatch() async {
    if (_busy) return;
    final supplier = _requireSupplier();
    if (supplier == null) return;
    if (_draft.isEmpty) {
      setState(() => _error = 'Batch masih kosong. Tambah barang dulu.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final total = _draftTotal;
      await widget.facade.purchaseBatch(
        staffId: widget.staffId,
        supplierName: supplier,
        note: null,
        lines: [
          for (final line in _draft)
            CwBatchPurchaseLine(
              productId: line.product.id,
              unitId: line.unit.id,
              conversionFactor: line.unit.conversionFactor,
              qty: line.qty,
              unitPrice: line.unitPrice,
              unitName: line.unit.name,
              note: line.note,
            ),
        ],
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _draft.clear();
        _notice = 'Batch dari $supplier tersimpan di antrean '
            '(${formatRupiah(total)}).';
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

  Future<void> _proposeNewProduct() async {
    final supplier = _requireSupplier();
    if (supplier == null) return;
    final request = await showDialog<_NewProductRequest>(
      context: context,
      builder: (context) => _NewProductDialog(
        scanBarcode: widget.scanBarcode,
        categories: widget.facade.categoryNames(),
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
      await widget.facade.proposeNewProduct(
        staffId: widget.staffId,
        supplierName: supplier,
        name: request.name,
        category: request.category,
        unitName: request.unitName,
        sellPrice: request.sellPrice,
        qty: request.qty,
        unitPrice: request.unitPrice,
        barcode: request.barcode,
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
      appBar: AppBar(title: Text('Gudang · ${widget.staffName}')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                DynamicChoiceField(
                  fieldKey: const Key('cw-wh-supplier'),
                  addButtonKey: const Key('cw-wh-supplier-add'),
                  addFieldKey: const Key('cw-wh-supplier-new'),
                  addTitle: 'Tambah Pemasok',
                  controller: _supplier,
                  options: _supplierOptions,
                  enabled: !_busy,
                  labelText: 'Pemasok / consignor (wajib)',
                  helperText: 'Wajib diisi sebelum barang ditambahkan.',
                  onChanged: (_) => setState(() => _error = null),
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
                TextField(
                  key: const Key('cw-wh-search'),
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  onSubmitted: _handleBarcode,
                  decoration: InputDecoration(
                    labelText: 'Cari barang / barcode / kategori',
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
                if (_search.text.trim().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  if (_catalog.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text('Tidak ada barang yang cocok.'),
                    )
                  else
                    for (final product in _catalog)
                      Card(
                        child: ListTile(
                          key: Key('cw-wh-product-${product.id}'),
                          title: Text(product.name),
                          subtitle: Text(
                            '${product.status == 'synced' ? 'Resmi' : 'Usulan'}'
                            '${product.category == null ? '' : ' · ${product.category}'}'
                            ' · stok snapshot ${product.qtySnapshot}',
                          ),
                          trailing: const Icon(Icons.add_circle_outline),
                          onTap: _busy ? null : () => _addProduct(product),
                        ),
                      ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Text(
                      'Barang di batch ini',
                      style: theme.textTheme.titleMedium,
                    ),
                    const Spacer(),
                    TextButton.icon(
                      key: const Key('cw-wh-new-product'),
                      onPressed: _busy ? null : _proposeNewProduct,
                      icon: const Icon(Icons.add_box_outlined),
                      label: const Text('Usul Barang Baru'),
                    ),
                  ],
                ),
                if (_draft.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Belum ada barang. Cari barang di atas atau scan '
                      'barcode untuk menambah ke batch.',
                    ),
                  )
                else ...[
                  for (var index = 0; index < _draft.length; index++)
                    Card(
                      child: ListTile(
                        key: Key('cw-wh-draft-$index'),
                        title: Text(
                          '${_draft[index].product.name} · '
                          '${_draft[index].unit.name}',
                        ),
                        subtitle: Text(
                          '${_draft[index].qty} × '
                          '${formatRupiah(_draft[index].unitPrice)} = '
                          '${formatRupiah(_draft[index].lineTotal)}'
                          '${_draft[index].note == null ? '' : ' · ${_draft[index].note}'}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              key: Key('cw-wh-draft-edit-$index'),
                              tooltip: 'Ubah baris',
                              onPressed: _busy ? null : () => _editLine(index),
                              icon: const Icon(Icons.edit_outlined),
                            ),
                            IconButton(
                              key: Key('cw-wh-draft-remove-$index'),
                              tooltip: 'Batalkan barang ini',
                              onPressed: _busy ? null : () => _removeLine(index),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text('Total batch', style: theme.textTheme.titleMedium),
                      const Spacer(),
                      Text(
                        formatRupiah(_draftTotal),
                        key: const Key('cw-wh-draft-total'),
                        style: theme.textTheme.titleMedium,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    key: const Key('cw-wh-save-batch'),
                    onPressed: _busy ? null : _saveBatch,
                    icon: const Icon(Icons.save_outlined),
                    label: const Text('Simpan batch stok masuk'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const Key('cw-wh-cancel-batch'),
                    onPressed: _busy ? null : _cancelBatch,
                    icon: const Icon(Icons.delete_sweep_outlined),
                    label: const Text('Batalkan batch'),
                  ),
                ],
                const SizedBox(height: 20),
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
                const SizedBox(height: 16),
                Text(
                  'Riwayat batch (sampai katalog berikutnya)',
                  style: theme.textTheme.titleMedium,
                ),
                if (_batches.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('Belum ada batch stok masuk yang tercatat.'),
                  )
                else
                  for (final batch in _batches)
                    Card(
                      key: Key('cw-wh-batch-${batch.eventId}'),
                      child: ExpansionTile(
                        title: Text(batch.supplierName),
                        subtitle: Text(
                          '${batch.businessDate} · '
                          '${batch.lines.length} barang · '
                          '${formatRupiah(batch.totalBayar)}',
                        ),
                        children: [
                          for (final line in batch.lines)
                            ListTile(
                              dense: true,
                              title: Text(
                                line.unitName.isEmpty
                                    ? line.productName
                                    : '${line.productName} · ${line.unitName}',
                              ),
                              subtitle: Text(
                                '${line.qty} × '
                                '${formatRupiah(line.unitPrice)}'
                                '${line.note == null ? '' : ' · ${line.note}'}',
                              ),
                              trailing: Text(formatRupiah(line.lineTotal)),
                            ),
                          if (batch.note != null)
                            ListTile(
                              dense: true,
                              title: const Text('Catatan batch'),
                              subtitle: Text(batch.note!),
                            ),
                        ],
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

/// Satu baris barang draft batch (belum disimpan).
final class _BatchDraftLine {
  const _BatchDraftLine({
    required this.product,
    required this.unit,
    required this.qty,
    required this.unitPrice,
    this.note,
  });

  final CwCatalogProduct product;
  final CwCatalogUnit unit;
  final int qty;
  final int unitPrice;
  final String? note;

  int get lineTotal => qty * unitPrice;
}

class _StockLineDialog extends StatefulWidget {
  const _StockLineDialog({
    required this.product,
    required this.unit,
    this.initial,
  });

  final CwCatalogProduct product;
  final CwCatalogUnit unit;
  final _BatchDraftLine? initial;

  @override
  State<_StockLineDialog> createState() => _StockLineDialogState();
}

class _StockLineDialogState extends State<_StockLineDialog> {
  final _qty = TextEditingController();
  final _price = TextEditingController();
  final _note = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial != null) {
      _qty.text = '${initial.qty}';
      _price.text = '${initial.unitPrice}';
      _note.text = initial.note ?? '';
    }
  }

  @override
  void dispose() {
    _qty.dispose();
    _price.dispose();
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    final qty = int.tryParse(_qty.text.trim());
    final price = parseRupiah(_price.text);
    if (qty == null || qty <= 0) {
      setState(() => _error = 'Qty wajib angka > 0.');
      return;
    }
    if (price == null) {
      setState(() => _error = 'Harga beli per satuan wajib diisi.');
      return;
    }
    Navigator.of(context).pop(
      _BatchDraftLine(
        product: widget.product,
        unit: widget.unit,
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
      key: const Key('cw-wh-stock-dialog'),
      title: Text('Tambah ${widget.product.name}'),
      content: SizedBox(
        width: 380,
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('Satuan: ${widget.unit.name}'),
              subtitle: Text(
                widget.unit.isBaseUnit
                    ? 'Satuan dasar'
                    : '1 ${widget.unit.name} = ${widget.unit.conversionFactor} '
                          'satuan dasar',
              ),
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
            Text('Total baris: ${formatRupiah(qty * price)}'),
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
          child: const Text('Tambah ke batch'),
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
    this.barcode,
    this.note,
  });

  final String name;
  final String? category;
  final String unitName;
  final int sellPrice;
  final int qty;
  final int unitPrice;
  final String? barcode;
  final String? note;
}

class _NewProductDialog extends StatefulWidget {
  const _NewProductDialog({this.scanBarcode, this.categories = const []});

  /// Pembuka kamera scan barcode; tes boleh menggantinya.
  final BarcodeScanLauncher? scanBarcode;

  /// Kategori katalog tersimpan untuk dropdown.
  final List<String> categories;

  @override
  State<_NewProductDialog> createState() => _NewProductDialogState();
}

class _NewProductDialogState extends State<_NewProductDialog> {
  final _name = TextEditingController();
  final _category = TextEditingController();
  final _unit = TextEditingController(text: 'pcs');
  final _barcode = TextEditingController();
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
    _barcode.dispose();
    _sellPrice.dispose();
    _qty.dispose();
    _price.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _scanBarcode() async {
    final code =
        await (widget.scanBarcode ?? showBarcodeScanSheet)(context);
    if (code == null || !mounted) return;
    setState(() {
      _barcode.text = code.trim();
      _error = null;
    });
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
        barcode: _barcode.text.trim().isEmpty ? null : _barcode.text.trim(),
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
            DynamicChoiceField(
              fieldKey: const Key('cw-wh-new-category'),
              addButtonKey: const Key('cw-wh-new-category-add'),
              addFieldKey: const Key('cw-wh-new-category-new'),
              addTitle: 'Tambah Kategori',
              controller: _category,
              options: widget.categories,
              labelText: 'Kategori (opsional)',
            ),
            TextField(
              key: const Key('cw-wh-new-unit'),
              controller: _unit,
              decoration: const InputDecoration(labelText: 'Nama satuan dasar'),
            ),
            TextField(
              key: const Key('cw-wh-new-barcode'),
              controller: _barcode,
              decoration: InputDecoration(
                labelText: 'Barcode (opsional)',
                suffixIcon: defaultTargetPlatform == TargetPlatform.android
                    ? IconButton(
                        key: const Key('cw-wh-new-scan-camera'),
                        tooltip: 'Scan barcode',
                        onPressed: _scanBarcode,
                        icon: const Icon(Icons.photo_camera_outlined),
                      )
                    : null,
              ),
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
