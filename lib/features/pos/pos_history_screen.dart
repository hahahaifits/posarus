/// Halaman Riwayat transaksi kasir (dibuka dari ikon di AppBar Kasir).
///
/// Daftar transaksi memakai `RepaintBoundary`, dan setiap kartu bisa digeser
/// (swipe) dua arah: satu arah membuka rincian, arah lain meminta void. Ketuk
/// kartu juga membuka rincian (jalur utama di Windows/desktop).
library;

import 'package:material_ui/material_ui.dart';

import '../../domain/queries/pos_queries.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/domain_errors.dart';
import '../../domain/services/pos_service.dart';
import '../auth/staff_pin_dialog.dart';
import '../common/keyboard_dismiss.dart';
import '../products/money_format.dart';

class PosHistoryScreen extends StatefulWidget {
  const PosHistoryScreen({super.key, required this.session, this.service});

  final AppSession session;
  final PosService? service;

  @override
  State<PosHistoryScreen> createState() => _PosHistoryScreenState();
}

class _PosHistoryScreenState extends State<PosHistoryScreen> {
  late final PosService _service;
  List<PosTransactionRow> _history = const [];
  String? _historyError;
  bool _voidBusy = false;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? PosService(session: widget.session);
    _loadHistory();
  }

  void _loadHistory() {
    try {
      final history = _service.recentTransactions();
      setState(() {
        _history = history;
        _historyError = null;
      });
    } catch (error) {
      setState(() {
        _historyError = error is PosServiceException
            ? error.message
            : 'Riwayat transaksi tidak dapat dibaca.';
      });
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// Rincian transaksi: item, total, dibayar, kembalian, status.
  Future<void> _openDetails(PosTransactionRow row) async {
    FocusScope.of(context).unfocus();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _HistoryDetailsSheet(service: _service, row: row),
    );
  }

  Future<void> _voidTransaction(PosTransactionRow row) async {
    if (_voidBusy || row.status != 'completed') return;
    final reason = await _askVoidReason(row);
    if (reason == null || !mounted) return;
    final adminName = _service.adminName;
    if (adminName == null) {
      _showMessage('Admin aktif tidak ditemukan. Masuk ulang sebagai admin.');
      return;
    }
    final verified = await showStaffPinDialog(
      context,
      staffName: adminName,
      onVerify: _service.verifyAdminPin,
    );
    if (mounted) {
      FocusScope.of(context).unfocus();
    }
    if (!verified || !mounted) return;
    setState(() => _voidBusy = true);
    try {
      _service.voidTransaction(
        transactionId: row.transactionId,
        reason: reason,
      );
      if (!mounted) return;
      _showMessage('Transaksi ${row.invoiceNumber} berhasil di-void.');
      _loadHistory();
    } on DomainException catch (error) {
      if (!mounted) return;
      _showMessage(error.message);
    } catch (_) {
      if (!mounted) return;
      _showMessage('Void gagal disimpan. Coba lagi.');
    } finally {
      if (mounted) setState(() => _voidBusy = false);
    }
  }

  Future<String?> _askVoidReason(PosTransactionRow row) async {
    var text = 'Salah input';
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Void ${row.invoiceNumber}?'),
        content: TextFormField(
          key: const Key('void-reason-input'),
          initialValue: text,
          autofocus: true,
          maxLength: 120,
          onChanged: (value) => text = value,
          decoration: const InputDecoration(
            labelText: 'Alasan void',
            border: OutlineInputBorder(),
          ),
          onFieldSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(text),
            child: const Text('Lanjut'),
          ),
        ],
      ),
    );
    final trimmed = reason?.trim() ?? '';
    if (mounted) {
      FocusScope.of(context).unfocus();
    }
    if (trimmed.isEmpty) {
      _showMessage('Alasan void wajib diisi.');
      return null;
    }
    return trimmed;
  }

  String _timeLabel(String iso) {
    final parsed = DateTime.tryParse(iso);
    if (parsed == null) return iso;
    final local = parsed.toLocal();
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  @override
  Widget build(BuildContext context) {
    return DismissKeyboard(
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Riwayat Transaksi'),
          actions: [
            IconButton(
              tooltip: 'Muat ulang',
              onPressed: _loadHistory,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(child: _buildBody(context)),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);
    if (_historyError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _historyError!,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ),
      );
    }
    if (_history.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Belum ada transaksi. Transaksi yang selesai akan muncul di sini.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge,
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: () async => _loadHistory(),
      child: RepaintBoundary(
        child: ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: _history.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final row = _history[index];
            final canVoid = row.status == 'completed';
            return Dismissible(
              key: ValueKey('history-swipe-${row.transactionId}'),
              direction: DismissDirection.horizontal,
              // Sengaja `false`: kartu tidak hilang dari daftar, hanya membuka
              // rincian atau dialog void.
              confirmDismiss: (direction) async {
                if (direction == DismissDirection.startToEnd) {
                  await _openDetails(row);
                } else if (canVoid) {
                  await _voidTransaction(row);
                } else {
                  await _openDetails(row);
                }
                return false;
              },
              background: _SwipeHint(
                icon: Icons.receipt_long,
                label: 'Cek Rincian Riwayat',
                alignment: Alignment.centerLeft,
                color: Theme.of(context).colorScheme.primaryContainer,
              ),
              secondaryBackground: _SwipeHint(
                icon: Icons.undo,
                label: canVoid ? 'Void' : 'Cek Rincian Riwayat',
                alignment: Alignment.centerRight,
                color: canVoid
                    ? Theme.of(context).colorScheme.errorContainer
                    : Theme.of(context).colorScheme.primaryContainer,
              ),
              child: Card(
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: row.isVoided
                        ? theme.colorScheme.errorContainer
                        : theme.colorScheme.primaryContainer,
                    child: Icon(row.isVoided ? Icons.undo : Icons.receipt_long),
                  ),
                  title: Text(row.invoiceNumber),
                  subtitle: Text(
                    '${_timeLabel(row.createdAt)} • ${row.itemCount} item • '
                    '${formatRupiah(row.totalAmount)}',
                  ),
                  onTap: () => _openDetails(row),
                  trailing: row.isVoided
                      ? const Chip(
                          label: Text('Void'),
                          visualDensity: VisualDensity.compact,
                        )
                      : TextButton(
                          key: Key('void-${row.transactionId}'),
                          onPressed: _voidBusy
                              ? null
                              : () => _voidTransaction(row),
                          child: const Text('Void'),
                        ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Petunjuk arah geser di belakang kartu.
class _SwipeHint extends StatelessWidget {
  const _SwipeHint({
    required this.icon,
    required this.label,
    required this.alignment,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Alignment alignment;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      margin: const EdgeInsets.symmetric(vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [Icon(icon, size: 20), const SizedBox(width: 8), Text(label)],
      ),
    );
  }
}

/// Rincian satu transaksi.
class _HistoryDetailsSheet extends StatefulWidget {
  const _HistoryDetailsSheet({required this.service, required this.row});

  final PosService service;
  final PosTransactionRow row;

  @override
  State<_HistoryDetailsSheet> createState() => _HistoryDetailsSheetState();
}

class _HistoryDetailsSheetState extends State<_HistoryDetailsSheet> {
  List<PosTransactionItemRow>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    try {
      _items = widget.service.transactionItems(widget.row.transactionId);
    } catch (error) {
      _error = error is PosServiceException
          ? error.message
          : 'Rincian transaksi tidak dapat dibaca.';
    }
  }

  String get _statusLabel => switch (widget.row.status) {
    'completed' => 'Selesai',
    'voided' => 'Void',
    _ => widget.row.status,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final row = widget.row;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Rincian ${row.invoiceNumber}',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              '${_timeLabel(row.createdAt)} • Status: $_statusLabel',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (_error != null)
              Text(
                _error!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              )
            else
              for (final item in _items ?? const <PosTransactionItemRow>[])
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Expanded(child: Text(item.productName)),
                      const SizedBox(width: 8),
                      Text('${item.qty} ${item.unitName}'),
                      const SizedBox(width: 8),
                      Text(formatRupiah(item.lineTotal)),
                    ],
                  ),
                ),
            const Divider(height: 24),
            _AmountRow(label: 'Total', value: formatRupiah(row.totalAmount)),
            _AmountRow(label: 'Dibayar', value: formatRupiah(row.paidAmount)),
            _AmountRow(
              label: 'Kembalian',
              value: formatRupiah(row.changeAmount),
            ),
          ],
        ),
      ),
    );
  }

  String _timeLabel(String iso) {
    final parsed = DateTime.tryParse(iso);
    if (parsed == null) return iso;
    final local = parsed.toLocal();
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }
}

class _AmountRow extends StatelessWidget {
  const _AmountRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
          Text(value, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}
