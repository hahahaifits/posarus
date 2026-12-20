/// Tab riwayat mutasi stok (read-only) dengan filter produk & rentang tanggal.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/utils/clock.dart';
import '../../domain/queries/stock_queries.dart';
import '../../domain/services/domain_errors.dart';
import '../../domain/services/stock_service.dart';
import '../products/money_format.dart';
import 'stock_format.dart';

/// Riwayat mutasi stok menurut zona waktu toko.
class StockMovementsTab extends StatefulWidget {
  const StockMovementsTab({
    super.key,
    required this.service,
    this.reloadToken = 0,
  });

  final StockService service;

  /// Berubah setiap ada penyimpanan stok baru agar riwayat ikut dimuat ulang.
  final int reloadToken;

  @override
  State<StockMovementsTab> createState() => _StockMovementsTabState();
}

class _StockMovementsTabState extends State<StockMovementsTab> {
  List<ProductStockRow> _products = const [];
  List<StockMovementRow> _movements = const [];
  String? _productId;
  late DateTime _fromDay;
  late DateTime _toDay;
  String? _error;

  @override
  void initState() {
    super.initState();
    final today = widget.service.currentStoreDay();
    _fromDay = today.subtract(const Duration(days: 6));
    _toDay = today;
    _load();
  }

  @override
  void didUpdateWidget(covariant StockMovementsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reloadToken != widget.reloadToken) {
      _load();
    }
  }

  void _load() {
    try {
      final products = widget.service.stockRows(activeOnly: false);
      final movements = widget.service.movements(
        productId: _productId,
        fromUtc: formatUtcIso8601(widget.service.storeDayStartUtc(_fromDay)),
        toUtc: formatUtcIso8601(widget.service.storeDayEndUtcExclusive(_toDay)),
      );
      setState(() {
        _products = products;
        _movements = movements;
        _error = null;
      });
    } on DomainException catch (error) {
      setState(() => _error = error.message);
    } catch (_) {
      setState(() {
        _error = 'Riwayat mutasi tidak dapat dibaca. Coba lagi.';
      });
    }
  }

  Future<void> _pickDay({required bool from}) async {
    final initial = from ? _fromDay : _toDay;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: from ? 'Tanggal awal' : 'Tanggal akhir',
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (from) {
        _fromDay = picked;
        if (_fromDay.isAfter(_toDay)) _toDay = _fromDay;
      } else {
        _toDay = picked;
        if (_toDay.isBefore(_fromDay)) _fromDay = _toDay;
      }
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 980),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Column(
                children: [
                  DropdownButtonFormField<String?>(
                    key: ValueKey('movement-product-$_productId'),
                    initialValue: _productId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Filter produk',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Semua produk'),
                      ),
                      for (final product in _products)
                        DropdownMenuItem<String?>(
                          value: product.productId,
                          child: Text(product.name),
                        ),
                    ],
                    onChanged: (value) {
                      setState(() => _productId = value);
                      _load();
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('movement-from'),
                          onPressed: () => _pickDay(from: true),
                          icon: const Icon(Icons.event, size: 18),
                          label: Text('Dari ${formatLocalDay(_fromDay)}'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('movement-to'),
                          onPressed: () => _pickDay(from: false),
                          icon: const Icon(Icons.event, size: 18),
                          label: Text('Sampai ${formatLocalDay(_toDay)}'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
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
              child: _movements.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'Belum ada mutasi stok pada rentang ini.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyLarge,
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: _movements.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final movement = _movements[index];
                        final positive = movement.qtyDelta >= 0;
                        return Card(
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: positive
                                  ? theme.colorScheme.primaryContainer
                                  : theme.colorScheme.errorContainer,
                              child: Icon(
                                positive ? Icons.south_west : Icons.north_east,
                                size: 20,
                              ),
                            ),
                            title: Text(
                              '${movement.productName} • '
                              '${signedQty(movement.qtyDelta)}',
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${movementTypeLabel(movement.movementType)} • '
                                  '${movement.warehouseName}',
                                ),
                                Text(
                                  formatStoreDateTime(
                                    movement.createdAt,
                                    widget.service.storeOffset,
                                  ),
                                ),
                                if (movement.note != null &&
                                    movement.note!.trim().isNotEmpty)
                                  Text('Catatan: ${movement.note}'),
                              ],
                            ),
                            trailing: movement.valueDelta == 0
                                ? null
                                : Text(
                                    formatRupiah(movement.valueDelta),
                                    style: theme.textTheme.bodySmall,
                                  ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
