/// Layar Katalog aplikasi `C&W` untuk peran Kasir maupun Gudang.
///
/// Katalog dikelompokkan per kategori dalam bagian yang bisa dibuka-tutup,
/// dengan pencarian nama, kategori, dan barcode. Layar ini hanya membaca
/// berkas temp lewat [CwPosFacade]; tidak ada penulisan.
library;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/services/cw_pos_facade.dart';
import '../common/barcode_scan_sheet.dart';
import '../products/money_format.dart';

/// Katalog temp baca-saja `C&W`.
class CwCatalogScreen extends StatefulWidget {
  const CwCatalogScreen({
    super.key,
    required this.facade,
    required this.role,
    this.scanBarcode,
  });

  final CwPosFacade facade;

  /// `cashier` hanya menampilkan barang resmi; `warehouse` termasuk usulan.
  final String role;

  /// Pembuka kamera scan barcode; tes boleh menggantinya.
  final BarcodeScanLauncher? scanBarcode;

  @override
  State<CwCatalogScreen> createState() => _CwCatalogScreenState();
}

class _CwCatalogScreenState extends State<CwCatalogScreen> {
  final _search = TextEditingController();
  List<CwCatalogProduct> _products = const <CwCatalogProduct>[];
  String? _error;

  bool get _sellableOnly => widget.role != 'warehouse';

  @override
  void initState() {
    super.initState();
    _search.addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    _search.removeListener(_reload);
    _search.dispose();
    super.dispose();
  }

  void _reload() {
    try {
      setState(() {
        _products = widget.facade.catalog(
          query: _search.text,
          sellableOnly: _sellableOnly,
        );
        _error = null;
      });
    } on CwPosFacadeException catch (error) {
      setState(() {
        _products = const <CwCatalogProduct>[];
        _error = error.message;
      });
    }
  }

  Future<void> _openScanSheet() async {
    final code = await (widget.scanBarcode ?? showBarcodeScanSheet)(context);
    if (code == null || !mounted) return;
    setState(() => _search.text = code.trim());
  }

  /// Produk per kategori, kategori dan produk diurutkan menurut nama.
  Map<String, List<CwCatalogProduct>> _grouped() {
    final groups = <String, List<CwCatalogProduct>>{};
    for (final product in _products) {
      final category = (product.category ?? '').trim();
      final key = category.isEmpty ? 'Tanpa kategori' : category;
      groups.putIfAbsent(key, () => <CwCatalogProduct>[]).add(product);
    }
    final names = groups.keys.toList()..sort();
    return {
      for (final name in names)
        name: (groups[name]!..sort((a, b) => a.name.compareTo(b.name))),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final grouped = _grouped();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Katalog'),
        actions: [
          IconButton(
            key: const Key('cw-catalog-refresh'),
            tooltip: 'Muat ulang katalog',
            onPressed: _reload,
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
                  key: const Key('cw-catalog-search'),
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    labelText: 'Cari nama / kategori / barcode',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: defaultTargetPlatform == TargetPlatform.android
                        ? IconButton(
                            key: const Key('cw-catalog-scan-camera'),
                            tooltip: 'Scan barcode',
                            onPressed: _openScanSheet,
                            icon: const Icon(Icons.photo_camera_outlined),
                          )
                        : null,
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    key: const Key('cw-catalog-error'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
                const SizedBox(height: 12),
                if (grouped.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      _search.text.trim().isEmpty
                          ? 'Katalog masih kosong. Terima paket katalog dari '
                                'O&A lebih dulu.'
                          : 'Tidak ada barang yang cocok dengan pencarian.',
                    ),
                  )
                else
                  for (final entry in grouped.entries)
                    Card(
                      key: Key('cw-catalog-category-${entry.key}'),
                      child: ExpansionTile(
                        initiallyExpanded: true,
                        title: Text(entry.key),
                        subtitle: Text('${entry.value.length} barang'),
                        children: [
                          for (final product in entry.value)
                            ListTile(
                              key: Key('cw-catalog-product-${product.id}'),
                              title: Text(product.name),
                              subtitle: Text(
                                '${product.isSynced ? 'Resmi' : 'Usulan'}'
                                '${product.units.isEmpty ? '' : ' · '
                                    '${product.units.map((unit) => '${unit.name} '
                                        '${formatRupiah(unit.sellPrice)}').join(' · ')}'}',
                              ),
                              trailing: Text(
                                'stok ${product.qtySnapshot}',
                                style: theme.textTheme.bodySmall,
                              ),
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
