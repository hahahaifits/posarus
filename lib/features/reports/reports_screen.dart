/// Layar laporan: penjualan harian/rentang, nilai persediaan, terlaris, void.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/utils/invoice_gen.dart';
import '../../domain/queries/sales_queries.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/reports_service.dart';
import '../products/money_format.dart';
import '../stock/stock_format.dart';
import 'reports_controller.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({
    super.key,
    required this.session,
    this.service,
    this.controller,
  });

  final AppSession session;
  final ReportsService? service;
  final ReportsController? controller;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  late final ReportsService _service;
  late final ReportsController _controller;
  bool _ownsController = false;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? ReportsService(session: widget.session);
    final provided = widget.controller;
    if (provided == null) {
      _controller = ReportsController(service: _service);
      _ownsController = true;
    } else {
      _controller = provided;
    }
    _controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _pickDay({required bool from}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: from ? _controller.fromDay : _controller.toDay,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: from ? 'Tanggal awal' : 'Tanggal akhir',
    );
    if (picked == null || !mounted) return;
    if (from) {
      _controller.setRange(picked, _controller.toDay);
    } else {
      _controller.setRange(_controller.fromDay, picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = _controller.summary;
    final rangeCard = _buildRangeCard(context);
    final errorCard = _controller.error == null
        ? null
        : Card(
            color: theme.colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(_controller.error!, key: const Key('reports-error')),
            ),
          );
    final summaryCard = summary == null
        ? null
        : _buildSummaryCard(context, summary);
    final dailyCard = _controller.daily.isEmpty
        ? null
        : _buildDailyCard(context);
    final inventoryCard = _controller.inventory == null
        ? null
        : _InventoryCard(report: _controller.inventory!);
    final bestSellerCard = _BestSellerCard(rows: _controller.bestSellers);
    final voidedCard = _VoidedCard(
      rows: _controller.voided,
      offset: _service.storeOffset,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Laporan'),
        actions: [
          IconButton(
            tooltip: 'Muat ulang',
            onPressed: _controller.load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 900;
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    rangeCard,
                    if (errorCard != null) ...[
                      const SizedBox(height: 12),
                      errorCard,
                    ],
                    if (wide)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                children: [
                                  ?summaryCard,
                                  if (inventoryCard != null) ...[
                                    if (summaryCard != null)
                                      const SizedBox(height: 12),
                                    inventoryCard,
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                children: [
                                  ?dailyCard,
                                  if (dailyCard != null)
                                    const SizedBox(height: 12),
                                  bestSellerCard,
                                  const SizedBox(height: 12),
                                  voidedCard,
                                ],
                              ),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      if (summaryCard != null) ...[
                        const SizedBox(height: 12),
                        summaryCard,
                      ],
                      if (dailyCard != null) ...[
                        const SizedBox(height: 12),
                        dailyCard,
                      ],
                      if (inventoryCard != null) ...[
                        const SizedBox(height: 12),
                        inventoryCard,
                      ],
                      const SizedBox(height: 12),
                      bestSellerCard,
                      const SizedBox(height: 12),
                      voidedCard,
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRangeCard(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Rentang tanggal (zona toko)',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('reports-from'),
                    onPressed: () => _pickDay(from: true),
                    icon: const Icon(Icons.event, size: 18),
                    label: Text('Dari ${formatLocalDay(_controller.fromDay)}'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('reports-to'),
                    onPressed: () => _pickDay(from: false),
                    icon: const Icon(Icons.event, size: 18),
                    label: Text('Sampai ${formatLocalDay(_controller.toDay)}'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                ActionChip(
                  label: const Text('Hari ini'),
                  onPressed: _controller.presetToday,
                ),
                ActionChip(
                  label: const Text('7 hari terakhir'),
                  onPressed: () => _controller.presetLastDays(7),
                ),
                ActionChip(
                  label: const Text('30 hari terakhir'),
                  onPressed: () => _controller.presetLastDays(30),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryCard(BuildContext context, SalesPeriodSummary summary) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Ringkasan penjualan', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            _ReportRow(
              label: 'Jumlah transaksi',
              value: '${summary.transactionCount}',
            ),
            _ReportRow(
              label: 'Omzet',
              value: formatRupiah(summary.revenue),
              emphasize: true,
              keyValue: const Key('reports-revenue'),
            ),
            _ReportRow(label: 'Modal (HPP)', value: formatRupiah(summary.cost)),
            _ReportRow(
              label: 'Laba kotor',
              value: formatRupiah(summary.grossProfit),
              emphasize: true,
              keyValue: const Key('reports-profit'),
            ),
            if (summary.unknownCostItemCount > 0) ...[
              const SizedBox(height: 8),
              Container(
                key: const Key('reports-cost-warning'),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${summary.unknownCostItemCount} item terjual '
                  'belum punya modal. Laba di atas bisa tampak lebih '
                  'besar dari sebenarnya. Isi modal lewat restok atau '
                  'koreksi stok.',
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDailyCard(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Rincian per hari', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            for (final day in _controller.daily)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Expanded(child: Text(_dayLabel(day.day))),
                    Text(
                      '${day.transactionCount} transaksi • '
                      '${formatRupiah(day.totalAmount)}',
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String _dayLabel(String isoDay) {
  final parts = isoDay.split('-');
  if (parts.length != 3) return isoDay;
  return '${parts[2]}/${parts[1]}/${parts[0]}';
}

class _InventoryCard extends StatelessWidget {
  const _InventoryCard({required this.report});

  final InventoryReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Nilai persediaan', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              formatRupiah(report.totalStockValue),
              key: const Key('reports-inventory-value'),
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              report.outOfStock.isEmpty
                  ? 'Tidak ada stok habis/minus.'
                  : 'Stok habis/minus (${report.outOfStock.length}):',
              style: theme.textTheme.bodyMedium,
            ),
            for (final product in report.outOfStock)
              Text(
                '• ${product.name} (${product.stockQty})',
                style: theme.textTheme.bodySmall,
              ),
            const SizedBox(height: 6),
            Text(
              report.unknownCost.isEmpty
                  ? 'Semua produk sudah punya modal.'
                  : 'Modal belum diketahui (${report.unknownCost.length}):',
              style: theme.textTheme.bodyMedium,
            ),
            for (final product in report.unknownCost)
              Text('• ${product.name}', style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

class _BestSellerCard extends StatelessWidget {
  const _BestSellerCard({required this.rows});

  final List<BestSellingProductRow> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      key: const Key('reports-best-sellers'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Produk terlaris', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            if (rows.isEmpty)
              Text(
                'Belum ada penjualan pada rentang ini.',
                style: theme.textTheme.bodyMedium,
              )
            else
              for (final row in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      Expanded(child: Text(row.productName)),
                      Text(
                        '${row.qtyBase} unit • ${formatRupiah(row.revenue)}',
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _VoidedCard extends StatelessWidget {
  const _VoidedCard({required this.rows, required this.offset});

  final List<VoidedTransactionRow> rows;
  final StoreOffset offset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      key: const Key('reports-voids'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Transaksi void', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            if (rows.isEmpty)
              Text(
                'Tidak ada transaksi void pada rentang ini.',
                style: theme.textTheme.bodyMedium,
              )
            else
              for (final row in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text(row.invoiceNumber)),
                          Text(formatRupiah(row.totalAmount)),
                        ],
                      ),
                      Text(
                        '${formatStoreDateTime(row.voidedAt, offset)} • '
                        '${row.voidReason}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _ReportRow extends StatelessWidget {
  const _ReportRow({
    required this.label,
    required this.value,
    this.emphasize = false,
    this.keyValue,
  });

  final String label;
  final String value;
  final bool emphasize;
  final Key? keyValue;

  @override
  Widget build(BuildContext context) {
    final style = emphasize
        ? Theme.of(context).textTheme.titleMedium
        : Theme.of(context).textTheme.bodyMedium;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(value, key: keyValue, style: style),
        ],
      ),
    );
  }
}
