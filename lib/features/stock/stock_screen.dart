/// Layar stok & gudang: ringkasan, riwayat mutasi, restok, koreksi, transfer.
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/queries/stock_queries.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/domain_errors.dart';
import '../../domain/services/product_service.dart';
import '../../domain/services/stock_service.dart';
import '../common/keyboard_dismiss.dart';
import '../products/money_format.dart';
import 'stock_adjustment_form.dart';
import 'stock_controllers.dart';
import 'stock_movements_tab.dart';
import 'stock_purchase_form.dart';
import 'stock_transfer_form.dart';

class StockScreen extends StatefulWidget {
  const StockScreen({
    super.key,
    required this.session,
    this.service,
    this.purchaseController,
    this.adjustmentController,
    this.transferController,
  });

  final AppSession session;
  final StockService? service;
  final StockPurchaseController? purchaseController;
  final StockAdjustmentController? adjustmentController;
  final StockTransferController? transferController;

  @override
  State<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends State<StockScreen> {
  late final StockService _service;
  late final StockPurchaseController _purchase;
  late final StockAdjustmentController _adjustment;
  late final StockTransferController _transfer;
  bool _ownsPurchase = false;
  bool _ownsAdjustment = false;
  bool _ownsTransfer = false;
  List<ProductStockRow> _stockRows = const [];
  Map<String, List<({String name, int qty})>> _warehouseQty = const {};
  int _totalValue = 0;
  int _reloadToken = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? StockService(session: widget.session);
    final providedPurchase = widget.purchaseController;
    if (providedPurchase == null) {
      _purchase = StockPurchaseController(service: _service);
      _ownsPurchase = true;
    } else {
      _purchase = providedPurchase;
    }
    final providedAdjustment = widget.adjustmentController;
    if (providedAdjustment == null) {
      _adjustment = StockAdjustmentController(service: _service);
      _ownsAdjustment = true;
    } else {
      _adjustment = providedAdjustment;
    }
    final providedTransfer = widget.transferController;
    if (providedTransfer == null) {
      _transfer = StockTransferController(service: _service);
      _ownsTransfer = true;
    } else {
      _transfer = providedTransfer;
    }
    _load();
  }

  @override
  void dispose() {
    if (_ownsPurchase) _purchase.dispose();
    if (_ownsAdjustment) _adjustment.dispose();
    if (_ownsTransfer) _transfer.dispose();
    super.dispose();
  }

  void _load() {
    try {
      final rows = _service.stockRows(activeOnly: false);
      final warehouses = _service.activeWarehouses();
      final warehouseNames = {
        for (final warehouse in warehouses) warehouse.id: warehouse.name,
      };
      final grouped = <String, List<({String name, int qty})>>{};
      for (final row in _service.warehouseStock()) {
        final name = warehouseNames[row.warehouseId] ?? 'Gudang';
        grouped
            .putIfAbsent(row.productId, () => <({String name, int qty})>[])
            .add((name: name, qty: row.qty));
      }
      final total = _service.inventoryValue();
      setState(() {
        _stockRows = rows;
        _warehouseQty = grouped;
        _totalValue = total;
        _error = null;
      });
    } on DomainException catch (error) {
      setState(() => _error = error.message);
    } catch (_) {
      setState(() {
        _error = 'Ringkasan stok tidak dapat dibaca. Coba lagi.';
      });
    }
  }

  void _onSaved() {
    _load();
    setState(() => _reloadToken += 1);
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 5,
      child: UnfocusOnTabChange(
        child: DismissKeyboard(
          child: Scaffold(
            appBar: AppBar(
              title: const Text('Stok & Gudang'),
              actions: [
                IconButton(
                  tooltip: 'Muat ulang',
                  onPressed: _onSaved,
                  icon: const Icon(Icons.refresh),
                ),
              ],
              bottom: const TabBar(
                isScrollable: true,
                tabs: [
                  Tab(icon: Icon(Icons.inventory_2), text: 'Stok'),
                  Tab(icon: Icon(Icons.history), text: 'Riwayat'),
                  Tab(icon: Icon(Icons.add_box), text: 'Restok'),
                  Tab(icon: Icon(Icons.tune), text: 'Koreksi'),
                  Tab(icon: Icon(Icons.swap_horiz), text: 'Transfer'),
                ],
              ),
            ),
            body: SafeArea(
              child: TabBarView(
                children: [
                  _buildSummaryTab(context),
                  StockMovementsTab(
                    service: _service,
                    reloadToken: _reloadToken,
                  ),
                  StockPurchaseForm(
                    service: _service,
                    controller: _purchase,
                    onSaved: _onSaved,
                    productService: ProductService(session: widget.session),
                  ),
                  StockAdjustmentForm(
                    service: _service,
                    controller: _adjustment,
                    onSaved: _onSaved,
                  ),
                  StockTransferForm(
                    service: _service,
                    controller: _transfer,
                    onSaved: _onSaved,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSummaryTab(BuildContext context) {
    final theme = Theme.of(context);
    final outOfStock = _stockRows
        .where((row) => row.stockQty <= 0)
        .toList(growable: false);
    final unknownCost = _stockRows
        .where((row) => !row.costKnown)
        .toList(growable: false);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 1000;
            final cards = [
              for (final row in _stockRows)
                _ProductStockCard(
                  row: row,
                  warehouses: _warehouseQty[row.productId] ?? const [],
                ),
            ];
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_error != null)
                  Card(
                    color: theme.colorScheme.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(_error!, key: const Key('stock-error')),
                    ),
                  ),
                Card(
                  color: theme.colorScheme.primaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Nilai modal persediaan',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          formatRupiah(_totalValue),
                          key: const Key('stock-total-value'),
                          style: theme.textTheme.headlineSmall,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${_stockRows.length} produk terdaftar. Nilai ini '
                          'modal barang yang masih ada di gudang.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
                if (outOfStock.isNotEmpty || unknownCost.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      if (outOfStock.isNotEmpty)
                        Chip(
                          avatar: const Icon(Icons.warning_amber, size: 18),
                          label: Text(
                            '${outOfStock.length} produk habis/minus',
                          ),
                        ),
                      if (unknownCost.isNotEmpty)
                        Chip(
                          avatar: const Icon(Icons.help_outline, size: 18),
                          label: Text(
                            '${unknownCost.length} produk tanpa modal',
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                if (_stockRows.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Belum ada produk. Tambah produk dulu di menu Produk.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyLarge,
                    ),
                  )
                else if (wide)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final card in cards)
                        SizedBox(
                          width: (constraints.maxWidth - 32 - 8) / 2,
                          child: card,
                        ),
                    ],
                  )
                else
                  for (final card in cards) ...[
                    card,
                    const SizedBox(height: 8),
                  ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ProductStockCard extends StatelessWidget {
  const _ProductStockCard({required this.row, required this.warehouses});

  final ProductStockRow row;
  final List<({String name, int qty})> warehouses;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(row.name, style: theme.textTheme.titleSmall),
                ),
                if (row.stockQty < 0)
                  const Chip(
                    label: Text('Minus'),
                    visualDensity: VisualDensity.compact,
                  )
                else if (row.stockQty == 0)
                  const Chip(
                    label: Text('Habis'),
                    visualDensity: VisualDensity.compact,
                  ),
                if (!row.costKnown)
                  const Chip(
                    label: Text('Modal belum diketahui'),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text('Stok: ${row.stockQty}', style: theme.textTheme.bodyMedium),
            for (final warehouse in warehouses)
              Text(
                '${warehouse.name}: ${warehouse.qty}',
                style: theme.textTheme.bodySmall,
              ),
            const SizedBox(height: 4),
            Text(
              'Nilai modal: ${formatRupiah(row.stockValue)}',
              style: theme.textTheme.bodySmall,
            ),
            Text(
              row.costKnown
                  ? 'Modal terakhir: ${formatRupiah(row.lastCost)}'
                  : 'Modal terakhir: belum diketahui',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
