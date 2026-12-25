/// Riwayat penjualan lokal `C&W` hari ini, dibuka dari pojok kanan atas layar
/// kasir (pola yang sama dengan `O&A`).
///
/// Setiap baris adalah satu penjualan beserta rincian barang, uang dibayar,
/// kembalian, dan tombol void hari yang sama. Data berasal dari
/// [CwPosFacade] dan hilang sendiri setelah katalog berikutnya diterima.
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/services/cw_pos_facade.dart';
import '../products/money_format.dart';

/// Riwayat penjualan lokal satu hari kerja pada berkas temp kasir.
class CwHistoryScreen extends StatefulWidget {
  const CwHistoryScreen({
    super.key,
    required this.facade,
    required this.staffId,
  });

  final CwPosFacade facade;
  final String staffId;

  @override
  State<CwHistoryScreen> createState() => _CwHistoryScreenState();
}

class _CwHistoryScreenState extends State<CwHistoryScreen> {
  List<CwLocalSale> _sales = const <CwLocalSale>[];
  String _businessDate = '';
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    try {
      final businessDate = widget.facade.businessDateNow();
      setState(() {
        _sales = widget.facade.salesForBusinessDate(businessDate);
        _businessDate = businessDate;
        _error = null;
      });
    } on CwPosFacadeException catch (error) {
      setState(() {
        _sales = const <CwLocalSale>[];
        _error = error.message;
      });
    }
  }

  Future<void> _voidSale(CwLocalSale sale) async {
    final reason = await _askVoidReason(sale);
    if (reason == null || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.facade.voidSale(
        staffId: widget.staffId,
        voidRefId: sale.eventId,
        reason: reason,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      _reload();
    } on CwPosFacadeException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    }
  }

  Future<String?> _askVoidReason(CwLocalSale sale) {
    var reason = '';
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('cw-pos-void-dialog'),
        title: Text('Batalkan ${sale.invoiceNumber}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Void hanya berlaku untuk penjualan hari kerja yang sama dan '
              'tetap ditinjau Admin saat Tutup Buku.',
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('cw-pos-void-reason'),
              onChanged: (value) => reason = value,
              decoration: const InputDecoration(labelText: 'Alasan void'),
            ),
          ],
        ),
        actions: [
          TextButton(
            key: const Key('cw-pos-void-cancel'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            key: const Key('cw-pos-void-confirm'),
            onPressed: () {
              final text = reason.trim();
              if (text.isEmpty) {
                return;
              }
              Navigator.of(context).pop(text);
            },
            child: const Text('Batalkan penjualan'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Riwayat'),
        actions: [
          IconButton(
            key: const Key('cw-pos-history-refresh'),
            tooltip: 'Muat ulang riwayat',
            onPressed: _busy ? null : _reload,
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
                Text(
                  'Penjualan hari ini ($_businessDate)',
                  key: const Key('cw-pos-history-date'),
                  style: theme.textTheme.titleMedium,
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    key: const Key('cw-pos-history-error'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
                const SizedBox(height: 8),
                if (_sales.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('Belum ada penjualan lokal hari ini.'),
                  )
                else
                  for (final sale in _sales)
                    Card(
                      key: Key('cw-pos-sale-${sale.invoiceNumber}'),
                      child: ExpansionTile(
                        title: Text(sale.invoiceNumber),
                        subtitle: Text(
                          '${_paymentLabel(sale.paymentMethod)} · '
                          '${formatRupiah(sale.totalAmount)}'
                          '${sale.voided ? ' · Dibatalkan' : ''}',
                        ),
                        children: [
                          for (final line in sale.lines)
                            ListTile(
                              dense: true,
                              title: Text(
                                '${line.productName} · ${line.unitName}',
                              ),
                              subtitle: Text(
                                '${line.qty} × '
                                '${formatRupiah(line.unitPrice)}',
                              ),
                              trailing: Text(formatRupiah(line.lineTotal)),
                            ),
                          ListTile(
                            dense: true,
                            title: const Text('Dibayar'),
                            trailing: Text(formatRupiah(sale.paidAmount)),
                          ),
                          ListTile(
                            dense: true,
                            title: const Text('Kembalian'),
                            trailing: Text(formatRupiah(sale.changeAmount)),
                          ),
                          if (sale.voided)
                            const ListTile(
                              dense: true,
                              leading: Icon(Icons.block),
                              title: Text('Dibatalkan'),
                            )
                          else
                            Align(
                              alignment: Alignment.centerRight,
                              child: Padding(
                                padding: const EdgeInsets.only(right: 12),
                                child: TextButton(
                                  key: Key(
                                    'cw-pos-void-${sale.invoiceNumber}',
                                  ),
                                  onPressed: _busy
                                      ? null
                                      : () => _voidSale(sale),
                                  child: const Text('Batalkan'),
                                ),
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

String _paymentLabel(String method) {
  switch (method) {
    case 'qris':
      return 'QRIS';
    case 'transfer':
      return 'Transfer';
    default:
      return 'Tunai';
  }
}
