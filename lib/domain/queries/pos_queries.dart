/// Query baca transaksi penjualan untuk layar kasir dan riwayat void.
///
/// Read-only. `lib/features/` memakainya lewat `domain/services/pos_service.dart`.
library;

import 'package:sqlite3/sqlite3.dart';

import 'query_support.dart';

/// Ringkasan transaksi untuk daftar riwayat.
final class PosTransactionRow {
  const PosTransactionRow({
    required this.transactionId,
    required this.invoiceNumber,
    required this.status,
    required this.paymentMethod,
    required this.totalAmount,
    required this.paidAmount,
    required this.changeAmount,
    required this.itemCount,
    required this.createdAt,
  });

  final String transactionId;
  final String invoiceNumber;
  final String status;
  final String paymentMethod;
  final int totalAmount;
  final int paidAmount;
  final int changeAmount;
  final int itemCount;
  final String createdAt;

  bool get isVoided => status == 'voided';
}

/// Satu baris item transaksi beserta nama produk/satuan.
final class PosTransactionItemRow {
  const PosTransactionItemRow({
    required this.productName,
    required this.unitName,
    required this.qty,
    required this.unitPrice,
    required this.lineTotal,
  });

  final String productName;
  final String unitName;
  final int qty;
  final int unitPrice;
  final int lineTotal;
}

/// Daftar transaksi terbaru, opsional dibatasi sejak [sinceUtc].
///
/// Urutan selalu terbaru ke terlama. Riwayat menampilkan 50 baris per halaman
/// lewat [limit] + [offset].
List<PosTransactionRow> listPosTransactions(
  Database db, {
  String? sinceUtc,
  int limit = 50,
  int offset = 0,
}) {
  if (limit <= 0) {
    throw ArgumentError('limit wajib > 0');
  }
  if (offset < 0) {
    throw ArgumentError('offset wajib >= 0');
  }
  final where = sinceUtc == null ? '' : 'WHERE t.created_at >= ? ';
  final arguments = <Object?>[?sinceUtc, limit, offset];
  final rows = selectQuery(
    db,
    'SELECT t.id, t.invoice_number, t.status, t.payment_method, '
    't.total_amount, t.paid_amount, t.change_amount, t.created_at, '
    '(SELECT COUNT(*) FROM transaction_items ti '
    ' WHERE ti.transaction_id = t.id) AS item_count '
    'FROM transactions t $where'
    'ORDER BY t.created_at DESC, t.id DESC LIMIT ? OFFSET ?',
    arguments,
  );
  return [
    for (final row in rows)
      PosTransactionRow(
        transactionId: row['id'] as String,
        invoiceNumber: row['invoice_number'] as String,
        status: row['status'] as String,
        paymentMethod: row['payment_method'] as String,
        totalAmount: row['total_amount'] as int,
        paidAmount: row['paid_amount'] as int,
        changeAmount: row['change_amount'] as int,
        itemCount: row['item_count'] as int,
        createdAt: row['created_at'] as String,
      ),
  ];
}

/// Jumlah seluruh transaksi, opsional dibatasi sejak [sinceUtc].
int countPosTransactions(Database db, {String? sinceUtc}) {
  final where = sinceUtc == null ? '' : 'WHERE created_at >= ? ';
  final rows = selectQuery(
    db,
    'SELECT COUNT(*) AS total FROM transactions $where',
    [?sinceUtc],
  );
  return (rows.first['total'] as int?) ?? 0;
}

/// Item satu transaksi untuk struk.
List<PosTransactionItemRow> listPosTransactionItems(
  Database db,
  String transactionId,
) {
  final rows = selectQuery(
    db,
    'SELECT p.name AS product_name, u.name AS unit_name, ti.qty, '
    'ti.unit_price, ti.line_total '
    'FROM transaction_items ti '
    'JOIN products p ON p.id = ti.product_id '
    'JOIN product_units u ON u.id = ti.product_unit_id '
    'WHERE ti.transaction_id = ? '
    'ORDER BY ti.created_at, ti.id',
    [transactionId],
  );
  return [
    for (final row in rows)
      PosTransactionItemRow(
        productName: row['product_name'] as String,
        unitName: row['unit_name'] as String,
        qty: row['qty'] as int,
        unitPrice: row['unit_price'] as int,
        lineTotal: row['line_total'] as int,
      ),
  ];
}
