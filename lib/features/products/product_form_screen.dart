/// Form tambah/ubah produk beserta satuan, barcode, harga, dan stok awal.
library;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/queries/product_queries.dart';
import '../../domain/services/domain_errors.dart';
import '../../domain/services/product_service.dart';
import '../common/barcode_scan_sheet.dart';
import '../common/dynamic_choice_field.dart';
import '../common/keyboard_dismiss.dart';
import 'money_format.dart';

/// Satuan dasar yang paling sering dipakai warung.
///
/// Pengguna tetap bisa mengetik nama lain lewat kolom manual (`+ Lainnya`).
const List<String> kBaseUnitChoices = <String>[
  'pcs',
  'unit',
  'bks',
  'botol',
  'sachet',
  'gram',
  'kg',
  'ml',
  'liter',
];

/// Satuan tambahan yang ditawarkan sebagai tombol cepat.
List<String> extraUnitChoices(String baseUnitName) {
  switch (baseUnitName.trim().toLowerCase()) {
    case 'gram':
      return const <String>['kg'];
    case 'ml':
      return const <String>['liter'];
    default:
      return const <String>['dus', 'pack', 'lusin', 'kodi', 'karung'];
  }
}

/// Isian awal satuan tambahan berdasarkan satuan dasar.
///
/// `gram` -> `kg` (1 kg = 1000 gram) dan `ml` -> `liter` (1 liter = 1000 ml)
/// langsung terisi 1000. Satuan hitung (`pcs`, `bks`, ...) diarahkan ke `dus`
/// tanpa menebak isinya karena tiap warung berbeda.
({String name, int? factor})? defaultExtraUnit(String baseUnitName) {
  switch (baseUnitName.trim().toLowerCase()) {
    case 'gram':
      return (name: 'kg', factor: 1000);
    case 'ml':
      return (name: 'liter', factor: 1000);
    case 'pcs':
    case 'unit':
    case 'bks':
    case 'botol':
    case 'sachet':
      return (name: 'dus', factor: null);
  }
  return null;
}

class ProductFormScreen extends StatefulWidget {
  const ProductFormScreen({
    super.key,
    required this.service,
    this.product,
    this.scanBarcode,
    this.canDeletePermanently = false,
    this.embedded = false,
    this.onSaved,
  });

  final ProductService service;
  final ProductCatalogRow? product;
  final BarcodeScanLauncher? scanBarcode;

  /// Hapus permanen hanya untuk Pemilik (`deleteProductPermanently`).
  final bool canDeletePermanently;

  /// True bila form dipasang di dalam layar lain (mis. restok).
  ///
  /// Mode ini tidak membuat `Scaffold`/AppBar dan tidak menggulir sendiri,
  /// sehingga bisa menjadi bagian dari daftar milik pemanggil.
  final bool embedded;

  /// Dipanggil setelah simpan sukses pada mode [embedded].
  final ValueChanged<ProductCatalogRow>? onSaved;

  @override
  State<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends State<ProductFormScreen> {
  final _name = TextEditingController();
  final _category = TextEditingController();
  final _units = <_UnitDraft>[];
  bool _isActive = true;
  bool _busy = false;
  String? _error;

  /// True saat harga satuan tambahan diisi otomatis, agar listener tidak
  /// menandainya sebagai isian manual.
  bool _syncingPrices = false;

  bool get _isEditing => widget.product != null;

  /// Kategori yang sudah tersimpan; dipakai dropdown begitu tidak kosong.
  List<String> _categoryOptions = const <String>[];

  @override
  void initState() {
    super.initState();
    try {
      _categoryOptions = widget.service.categoryNames();
    } on DomainException {
      _categoryOptions = const <String>[];
    }
    final product = widget.product;
    if (product == null) {
      _units.add(_UnitDraft.base());
    } else {
      _name.text = product.name;
      _category.text = product.category ?? '';
      _isActive = product.isActive;
      for (final unit in product.units) {
        _units.add(
          _UnitDraft(
            id: unit.id,
            name: unit.name,
            barcode: unit.barcode,
            conversionFactor: unit.conversionFactor,
            isBaseUnit: unit.isBaseUnit,
            sellPrice: unit.sellPrice,
            buyPrice: unit.buyPrice,
          ),
        );
      }
      if (_units.isEmpty) {
        _units.add(_UnitDraft.base());
      }
    }
    for (final unit in _units) {
      _attachDraft(unit);
    }
    _recomputeFromBase();
  }

  @override
  void dispose() {
    _name.dispose();
    _category.dispose();
    for (final unit in _units) {
      unit.detach(_onUnitFieldChanged);
      unit.dispose();
    }
    super.dispose();
  }

  /// Rebuild saat nama/isi satuan diketik agar teks bantuan ikut berubah
  /// (`1 sar = ... ar` -> `1 sar = 1 ar`).
  void _onUnitFieldChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _attachDraft(_UnitDraft draft) {
    draft.attach(_onUnitFieldChanged);
    if (draft.isBaseUnit) {
      draft.sellPrice.addListener(_recomputeFromBase);
      draft.buyPrice.addListener(_recomputeFromBase);
      draft.conversionFactor.addListener(_recomputeFromBase);
      return;
    }
    draft.conversionFactor.addListener(_recomputeFromBase);
    draft.sellPrice.addListener(() => _onExtraPriceChanged(draft, sell: true));
    draft.buyPrice.addListener(() => _onExtraPriceChanged(draft, sell: false));
  }

  /// Harga satuan tambahan manual menang sampai kolomnya dikosongkan.
  void _onExtraPriceChanged(_UnitDraft draft, {required bool sell}) {
    if (_syncingPrices) return;
    final controller = sell ? draft.sellPrice : draft.buyPrice;
    if (controller.text.trim().isEmpty) {
      if (sell) {
        draft.sellPriceManual = false;
      } else {
        draft.buyPriceManual = false;
      }
      _recomputeFromBase();
      return;
    }
    if (sell) {
      draft.sellPriceManual = true;
    } else {
      draft.buyPriceManual = true;
    }
    setState(() {});
  }

  /// Harga satuan tambahan = harga dasar x isi satuan, untuk jual dan beli.
  ///
  /// Hanya kolom yang belum diubah manual yang ditimpa. Kolom manual
  /// dipertahankan sampai pengguna mengosongkannya.
  void _recomputeFromBase() {
    if (_syncingPrices) return;
    final base = _baseUnit;
    if (base == null) return;
    _syncingPrices = true;
    try {
      final baseSell = parseRupiah(base.sellPrice.text);
      final baseBuy = parseRupiah(base.buyPrice.text);
      for (final unit in _units) {
        if (unit.isBaseUnit) continue;
        final factor = int.tryParse(unit.conversionFactor.text.trim());
        if (factor == null || factor <= 0) continue;
        if (!unit.sellPriceManual) {
          _setPriceText(
            unit.sellPrice,
            baseSell == null ? '' : groupRupiahDigits('${baseSell * factor}'),
          );
        }
        if (!unit.buyPriceManual) {
          _setPriceText(
            unit.buyPrice,
            baseBuy == null ? '' : groupRupiahDigits('${baseBuy * factor}'),
          );
        }
      }
    } finally {
      _syncingPrices = false;
    }
    if (mounted) setState(() {});
  }

  void _setPriceText(TextEditingController controller, String text) {
    if (controller.text == text) return;
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  _UnitDraft? get _baseUnit {
    for (final unit in _units) {
      if (unit.isBaseUnit) return unit;
    }
    return null;
  }

  Future<void> _scanBarcodeForUnit(_UnitDraft draft) async {
    FocusScope.of(context).unfocus();
    final code = await (widget.scanBarcode ?? showBarcodeScanSheet)(context);
    if (!mounted || code == null) return;
    final value = code.trim();
    if (value.isEmpty) return;
    draft.barcode.text = value;
    draft.barcode.selection = TextSelection.collapsed(offset: value.length);
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final units = <ProductUnitInput>[];
      for (final draft in _units) {
        final conversion = int.tryParse(draft.conversionFactor.text.trim());
        if (conversion == null || conversion <= 0) {
          throw const ProductServiceException(
            'Isi satuan wajib angka lebih dari 0.',
          );
        }
        final sellText = draft.sellPrice.text.trim();
        final sellPrice = sellText.isEmpty ? 0 : parseRupiah(sellText);
        if (sellPrice == null) {
          throw const ProductServiceException('Harga jual wajib angka rupiah.');
        }
        final buyText = draft.buyPrice.text.trim();
        final buyPrice = buyText.isEmpty ? 0 : parseRupiah(buyText);
        if (buyPrice == null) {
          throw const ProductServiceException('Harga beli wajib angka rupiah.');
        }
        units.add(
          ProductUnitInput(
            id: draft.id,
            name: draft.name.text,
            barcode: draft.barcode.text,
            conversionFactor: draft.isBaseUnit ? 1 : conversion,
            isBaseUnit: draft.isBaseUnit,
            sellPrice: sellPrice,
            buyPrice: buyPrice,
          ),
        );
      }

      final product = widget.product;
      final ProductCatalogRow saved;
      if (product == null) {
        saved = widget.service.createProduct(
          CreateProductRequest(
            name: _name.text,
            category: _category.text,
            units: units,
          ),
        );
      } else {
        saved = widget.service.updateProduct(
          product.id,
          UpdateProductRequest(
            name: _name.text,
            category: _category.text,
            isActive: _isActive,
            units: units,
          ),
        );
      }
      if (!mounted) return;
      if (widget.embedded) {
        widget.onSaved?.call(saved);
        return;
      }
      Navigator.of(context).pop(true);
    } on DomainException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Produk gagal disimpan. Periksa isian lalu coba lagi.';
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _deletePermanently() async {
    final product = widget.product;
    if (product == null || _busy || !widget.canDeletePermanently) return;
    FocusScope.of(context).unfocus();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Hapus produk permanen?'),
        content: Text(
          'Produk "${product.name}" akan dihapus permanen. Tindakan ini tidak '
          'bisa dibatalkan. Bila produk sudah pernah dipakai, nonaktifkan saja.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      widget.service.deleteProduct(product.id);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DomainException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  void _addUnit() {
    final baseName = _units.isEmpty ? '' : _units.first.name.text;
    final suggestion = defaultExtraUnit(baseName);
    final draft = _UnitDraft(
      name: suggestion?.name ?? '',
      barcode: null,
      conversionFactor: suggestion?.factor,
      isBaseUnit: false,
      sellPrice: 0,
      buyPrice: 0,
    );
    setState(() {
      _units.add(draft);
      _attachDraft(draft);
    });
    _recomputeFromBase();
  }

  void _removeUnit(int index) {
    if (_units[index].isBaseUnit) return;
    final removed = _units.removeAt(index);
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      removed.detach(_onUnitFieldChanged);
      removed.dispose();
    });
  }

  @override
  Widget build(BuildContext context) {
    final content = _buildFormContent(context);
    if (widget.embedded) {
      return content;
    }
    return DismissKeyboard(
      child: Scaffold(
        appBar: AppBar(
          title: Text(_isEditing ? 'Ubah Produk' : 'Tambah Produk'),
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            child: content,
          ),
        ),
      ),
    );
  }

  Widget _buildFormContent(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 860;
            final dataSection = _buildDataSection(context);
            final unitsSection = _buildUnitsSection(context);
            if (!wide) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  dataSection,
                  const SizedBox(height: 16),
                  unitsSection,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: dataSection),
                const SizedBox(width: 24),
                Expanded(child: unitsSection),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildDataSection(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Data Produk', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        TextField(
          key: const Key('product-name'),
          controller: _name,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Nama produk',
            hintText: 'Contoh: Kopi Sachet',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        // Kategori masih satu tingkat. Kategori bertingkat
        // (induk -> sub-kategori) direncanakan lewat PR `schema_v3`.
        DynamicChoiceField(
          fieldKey: const Key('product-category'),
          addButtonKey: const Key('product-category-add'),
          addFieldKey: const Key('product-category-new'),
          addTitle: 'Tambah Kategori',
          controller: _category,
          options: _categoryOptions,
          labelText: 'Kategori (opsional)',
          hintText: 'Contoh: Minuman',
        ),
        if (_isEditing) ...[
          const SizedBox(height: 8),
          SwitchListTile(
            key: const Key('product-active'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Produk aktif'),
            subtitle: const Text(
              'Produk nonaktif tetap menyimpan riwayat, tetapi tidak '
              'muncul di kasir.',
            ),
            value: _isActive,
            onChanged: (value) => setState(() => _isActive = value),
          ),
        ],
      ],
    );
  }

  Widget _buildUnitsSection(BuildContext context) {
    final theme = Theme.of(context);
    final product = widget.product;
    final baseName = _units.isEmpty ? '' : _units.first.name.text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Satuan & Harga', style: theme.textTheme.titleMedium),
            ),
            TextButton.icon(
              onPressed: _busy ? null : _addUnit,
              icon: const Icon(Icons.add),
              label: const Text('Tambah satuan'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        for (var index = 0; index < _units.length; index++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _UnitEditor(
              key: ValueKey(_units[index].key),
              draft: _units[index],
              index: index,
              baseUnitName: baseName,
              canRemove: !_units[index].isBaseUnit,
              onRemove: () => _removeUnit(index),
              onScanBarcode: () => _scanBarcodeForUnit(_units[index]),
            ),
          ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(
            _error!,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
        const SizedBox(height: 20),
        FilledButton.icon(
          key: const Key('save-product'),
          onPressed: _busy ? null : _save,
          icon: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save),
          label: Text(_busy ? 'Menyimpan...' : 'Simpan Produk'),
        ),
        if (product != null && widget.canDeletePermanently) ...[
          const SizedBox(height: 16),
          const Divider(),
          const SizedBox(height: 8),
          Text('Hapus Produk', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(
            product.canDeletePermanently
                ? 'Produk ini belum punya riwayat stok/transaksi, jadi '
                      'boleh dihapus permanen.'
                : 'Produk sudah punya riwayat stok/transaksi. Hapus '
                      'permanen ditolak; nonaktifkan saja agar hilang dari '
                      'kasir.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('delete-product'),
            onPressed: _busy ? null : _deletePermanently,
            style: OutlinedButton.styleFrom(
              foregroundColor: theme.colorScheme.error,
            ),
            icon: const Icon(Icons.delete_forever),
            label: const Text('Hapus Permanen'),
          ),
        ],
      ],
    );
  }
}

class _UnitEditor extends StatelessWidget {
  const _UnitEditor({
    super.key,
    required this.draft,
    required this.index,
    required this.baseUnitName,
    required this.canRemove,
    required this.onRemove,
    required this.onScanBarcode,
  });

  final _UnitDraft draft;
  final int index;
  final String baseUnitName;
  final bool canRemove;
  final VoidCallback onRemove;
  final VoidCallback onScanBarcode;

  String get _baseLabel =>
      baseUnitName.trim().isEmpty ? 'satuan dasar' : baseUnitName.trim();

  String get _unitLabel => draft.name.text.trim().isEmpty
      ? 'satuan ${index + 1}'
      : draft.name.text.trim();

  /// Teks bantuan langsung: `1 dus = 12 pcs`, `1 sar = ... ar` saat kosong.
  String get _conversionHelper {
    final isi = draft.conversionFactor.text.trim();
    return '1 $_unitLabel = ${isi.isEmpty ? '...' : isi} $_baseLabel';
  }

  void _pickUnit(String name) {
    draft.name.text = name;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final choices = draft.isBaseUnit
        ? kBaseUnitChoices
        : extraUnitChoices(baseUnitName);
    final currentName = draft.name.text.trim();
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    draft.isBaseUnit
                        ? 'Satuan dasar'
                        : 'Satuan tambahan ${index + 1}',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                if (draft.isBaseUnit)
                  const Chip(
                    label: Text('Dasar'),
                    visualDensity: VisualDensity.compact,
                  )
                else if (canRemove)
                  IconButton(
                    key: Key('remove-unit-$index'),
                    tooltip: 'Hapus satuan',
                    onPressed: onRemove,
                    icon: const Icon(Icons.delete_outline),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final choice in choices)
                  ChoiceChip(
                    key: Key(
                      draft.isBaseUnit
                          ? 'base-unit-$choice'
                          : 'extra-unit-$index-$choice',
                    ),
                    label: Text(choice),
                    visualDensity: VisualDensity.compact,
                    selected: currentName == choice,
                    onSelected: (_) => _pickUnit(choice),
                  ),
                if (draft.isBaseUnit)
                  ChoiceChip(
                    key: const Key('base-unit-custom'),
                    label: const Text('+ Lainnya'),
                    visualDensity: VisualDensity.compact,
                    selected:
                        currentName.isNotEmpty &&
                        !kBaseUnitChoices.contains(currentName),
                    onSelected: (_) => _pickUnit(''),
                  )
                else
                  ChoiceChip(
                    key: Key('extra-unit-$index-clear'),
                    label: const Text('+ Ketik manual'),
                    visualDensity: VisualDensity.compact,
                    selected:
                        currentName.isNotEmpty &&
                        !choices.contains(currentName),
                    onSelected: (_) => _pickUnit(''),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: Key('unit-name-$index'),
              controller: draft.name,
              decoration: InputDecoration(
                labelText: draft.isBaseUnit
                    ? 'Nama satuan dasar'
                    : 'Nama satuan tambahan',
                hintText: 'pcs / botol / dus',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: Key('unit-barcode-$index'),
              controller: draft.barcode,
              decoration: InputDecoration(
                labelText: 'Barcode (opsional)',
                helperText:
                    defaultTargetPlatform != TargetPlatform.android &&
                        defaultTargetPlatform != TargetPlatform.iOS
                    ? 'Scan dengan scanner USB atau ketik manual'
                    : null,
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: defaultTargetPlatform == TargetPlatform.android
                    ? IconButton(
                        key: Key('unit-barcode-scan-$index'),
                        tooltip: 'Scan dengan kamera',
                        onPressed: onScanBarcode,
                        icon: const Icon(Icons.photo_camera_outlined),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 8),
            if (draft.isBaseUnit) ...[
              TextField(
                key: Key('unit-buy-price-$index'),
                controller: draft.buyPrice,
                keyboardType: TextInputType.number,
                inputFormatters: const [RupiahInputFormatter()],
                decoration: const InputDecoration(
                  labelText: 'Harga beli (opsional)',
                  prefixText: 'Rp ',
                  helperText: 'Boleh dikosongkan bila belum tahu modalnya.',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: Key('unit-price-$index'),
                controller: draft.sellPrice,
                keyboardType: TextInputType.number,
                inputFormatters: const [RupiahInputFormatter()],
                decoration: const InputDecoration(
                  labelText: 'Harga jual (opsional)',
                  prefixText: 'Rp ',
                  helperText:
                      'Boleh dikosongkan; isi nanti lewat restok atau ubah '
                      'produk.',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ] else ...[
              TextField(
                key: Key('unit-conversion-$index'),
                controller: draft.conversionFactor,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Isi satuan',
                  helperText: _conversionHelper,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: Key('unit-buy-price-$index'),
                      controller: draft.buyPrice,
                      keyboardType: TextInputType.number,
                      inputFormatters: const [RupiahInputFormatter()],
                      decoration: InputDecoration(
                        labelText: 'Harga beli',
                        prefixText: 'Rp ',
                        helperText: draft.buyPriceManual
                            ? 'Diisi manual'
                            : 'Otomatis dari harga dasar',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      key: Key('unit-price-$index'),
                      controller: draft.sellPrice,
                      keyboardType: TextInputType.number,
                      inputFormatters: const [RupiahInputFormatter()],
                      decoration: InputDecoration(
                        labelText: 'Harga jual',
                        prefixText: 'Rp ',
                        helperText: draft.sellPriceManual
                            ? 'Diisi manual'
                            : 'Otomatis dari harga dasar',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _UnitDraft {
  _UnitDraft({
    this.id,
    required String name,
    String? barcode,
    required int? conversionFactor,
    required this.isBaseUnit,
    required int sellPrice,
    required int buyPrice,
  }) : key = UniqueKey(),
       name = TextEditingController(text: name),
       barcode = TextEditingController(text: barcode ?? ''),
       conversionFactor = TextEditingController(
         text: conversionFactor?.toString() ?? '',
       ),
       sellPrice = TextEditingController(
         text: sellPrice == 0 ? '' : groupRupiahDigits('$sellPrice'),
       ),
       buyPrice = TextEditingController(
         text: buyPrice == 0 ? '' : groupRupiahDigits('$buyPrice'),
       ),
       sellPriceManual = !isBaseUnit && sellPrice != 0,
       buyPriceManual = !isBaseUnit && buyPrice != 0;

  factory _UnitDraft.base() => _UnitDraft(
    name: 'pcs',
    conversionFactor: 1,
    isBaseUnit: true,
    sellPrice: 0,
    buyPrice: 0,
  );

  final String? id;
  final UniqueKey key;
  final TextEditingController name;
  final TextEditingController barcode;
  final TextEditingController conversionFactor;
  final TextEditingController sellPrice;
  final TextEditingController buyPrice;
  final bool isBaseUnit;

  /// True bila harga satuan ini pernah diubah manual; nilai manual tidak
  /// ditimpa saat harga dasar berubah sampai kolomnya dikosongkan.
  bool sellPriceManual;
  bool buyPriceManual;

  /// Mendengarkan perubahan nama/isi satuan untuk teks bantuan langsung.
  void attach(VoidCallback listener) {
    name.addListener(listener);
    conversionFactor.addListener(listener);
  }

  void detach(VoidCallback listener) {
    name.removeListener(listener);
    conversionFactor.removeListener(listener);
  }

  void dispose() {
    name.dispose();
    barcode.dispose();
    conversionFactor.dispose();
    sellPrice.dispose();
    buyPrice.dispose();
  }
}
