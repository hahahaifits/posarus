/// Daftar master produk: cari, tambah, ubah, dan kelola status aktif.
library;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/queries/product_queries.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/product_service.dart';
import '../../domain/services/staff_roles.dart';
import '../common/keyboard_dismiss.dart';
import 'money_format.dart';
import 'product_form_screen.dart';

class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key, required this.session, this.service});

  final AppSession session;
  final ProductService? service;

  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  late final ProductService _service;
  final _search = TextEditingController();
  List<ProductCatalogRow> _products = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? ProductService(session: widget.session);
    _reload();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _reload() {
    try {
      final products = _service.listProducts(search: _search.text);
      setState(() {
        _products = products;
        _error = null;
      });
    } catch (error) {
      setState(() {
        _error = error is ProductServiceException
            ? error.message
            : 'Daftar produk tidak dapat dibaca. Coba lagi.';
      });
    }
  }

  Future<void> _openForm([ProductCatalogRow? product]) async {
    final canDeletePermanently =
        widget.session.activeStaffRole?.can(
          Capability.deleteProductPermanently,
        ) ??
        false;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ProductFormScreen(
          service: _service,
          product: product,
          canDeletePermanently: canDeletePermanently,
        ),
      ),
    );
    if (changed == true) {
      _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDesktop =
        defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS;
    return DismissKeyboard(
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Produk'),
          actions: [
            if (isDesktop)
              TextButton.icon(
                key: const Key('product-add'),
                onPressed: () => _openForm(),
                icon: const Icon(Icons.add),
                label: const Text('Tambah Produk'),
              ),
            IconButton(
              tooltip: 'Muat ulang',
              onPressed: _reload,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        floatingActionButton: isDesktop
            ? null
            : FloatingActionButton.extended(
                key: const Key('product-add'),
                onPressed: () => _openForm(),
                icon: const Icon(Icons.add),
                label: const Text('Tambah Produk'),
              ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 980),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: TextField(
                      key: const Key('product-search'),
                      controller: _search,
                      onChanged: (_) => _reload(),
                      decoration: const InputDecoration(
                        labelText: 'Cari produk / barcode',
                        prefixIcon: Icon(Icons.search),
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        _error!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                  Expanded(
                    child: _products.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                _search.text.trim().isEmpty
                                    ? 'Belum ada produk. Tekan "Tambah Produk" '
                                          'untuk mulai berjualan.'
                                    : 'Produk tidak ditemukan. Coba kata kunci lain.',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyLarge,
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                            itemCount: _products.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (context, index) {
                              final product = _products[index];
                              return _ProductCard(
                                product: product,
                                onTap: () => _openForm(product),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProductCard extends StatelessWidget {
  const _ProductCard({required this.product, required this.onTap});

  final ProductCatalogRow product;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final category = product.category?.trim();
    return Card(
      child: ListTile(
        onTap: onTap,
        leading: CircleAvatar(
          backgroundColor: product.isActive
              ? theme.colorScheme.primaryContainer
              : theme.colorScheme.surfaceContainerHighest,
          child: Icon(
            product.isActive ? Icons.inventory_2 : Icons.inventory_2_outlined,
          ),
        ),
        title: Row(
          children: [
            Flexible(child: Text(product.name)),
            if (!product.isActive) ...[
              const SizedBox(width: 8),
              Chip(
                label: const Text('Nonaktif'),
                visualDensity: VisualDensity.compact,
                backgroundColor: theme.colorScheme.surfaceContainerHighest,
              ),
            ],
          ],
        ),
        subtitle: Text(
          '${category == null || category.isEmpty ? 'Tanpa kategori' : category}'
          ' • ${formatRupiah(product.basePrice)}'
          ' • Stok ${product.stockQty}',
        ),
        trailing: const Icon(Icons.chevron_right),
      ),
    );
  }
}
