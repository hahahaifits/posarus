/// Penjualan: dokumen + item + mutasi `sale` + cache, dalam satu transaksi.
library;

import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../../core/db/database.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import '../../core/utils/invoice_gen.dart';
import 'costing.dart';
import 'domain_errors.dart';
import 'service_support.dart';

/// Satu baris permintaan penjualan (qty dalam satuan [productUnitId]).
final class SaleLineInput {
  const SaleLineInput({
    required this.productId,
    required this.productUnitId,
    required this.qty,
    required this.unitPrice,
  });

  final String productId;
  final String productUnitId;
  final int qty;
  final int unitPrice;
}

/// Permintaan penjualan. [transactionId] adalah idempotency key buatan pemanggil.
final class PostSaleRequest {
  const PostSaleRequest({
    required this.transactionId,
    required this.warehouseId,
    required this.staffId,
    required this.paymentMethod,
    required this.paidAmount,
    required this.lines,
    this.customerId,
    this.invoiceNumber,
    this.rejectIfInsufficientStock = false,
  });

  final String transactionId;
  final String warehouseId;
  final String staffId;
  final String paymentMethod;
  final int paidAmount;
  final List<SaleLineInput> lines;
  final String? customerId;
  final String? invoiceNumber;
  final bool rejectIfInsufficientStock;
}

/// Hasil penjualan.
final class PostSaleResult {
  const PostSaleResult({
    required this.transactionId,
    required this.invoiceNumber,
    required this.totalAmount,
    required this.paidAmount,
    required this.changeAmount,
    required this.stockShortage,
    required this.reusedExisting,
  });

  final String transactionId;
  final String invoiceNumber;
  final int totalAmount;
  final int paidAmount;
  final int changeAmount;
  final bool stockShortage;
  final bool reusedExisting;
}

const Set<String> _paymentMethods = {'cash', 'qris', 'transfer'};

final class _ResolvedSaleLine {
  const _ResolvedSaleLine({
    required this.productId,
    required this.productUnitId,
    required this.qty,
    required this.conversionFactor,
    required this.qtyBase,
    required this.unitPrice,
    required this.lineTotal,
  });

  final String productId;
  final String productUnitId;
  final int qty;
  final int conversionFactor;
  final int qtyBase;
  final int unitPrice;
  final int lineTotal;
}

final class _SaleExpectation {
  const _SaleExpectation({required this.total, required this.lines});

  final int total;
  final List<_ResolvedSaleLine> lines;
}

/// Menjalankan penjualan atomik dengan idempotensi berbasis `transactions.id`.
PostSaleResult postSale(
  Database db,
  PostSaleRequest request, {
  Clock? clock,
  UuidV7Generator? ids,
}) => db.inTransaction(
  () => postSaleInTransaction(db, request, clock: clock, ids: ids),
);

/// Inti [postSale] tanpa membuka transaksi baru.
///
/// Wajib dipanggil di dalam transaksi milik pemanggil (mis. replay Batch
/// Closing) agar seluruh batch commit/rollback bersama. Melempar
/// [StateError] bila dipanggil di luar transaksi supaya tidak ada tulisan
/// setengah jadi.
PostSaleResult postSaleInTransaction(
  Database db,
  PostSaleRequest request, {
  Clock? clock,
  UuidV7Generator? ids,
}) {
  if (db.autocommit) {
    throw StateError(
      'postSaleInTransaction wajib dipanggil di dalam transaksi.',
    );
  }
  if (!isUuidV7(request.transactionId)) {
    throw const DomainValidationException('transactionId harus UUIDv7.');
  }
  final effectiveClock = clock ?? Clock();
  final createdAt = formatUtcIso8601(effectiveClock.nowUtc());
  final idGen = ids ?? UuidV7Generator(clock: effectiveClock);

  if (request.lines.isEmpty) {
    throw const DomainValidationException(
      'Penjualan wajib punya minimal 1 item.',
    );
  }
  if (!_paymentMethods.contains(request.paymentMethod)) {
    throw const DomainValidationException('payment_method tidak dikenal.');
  }
  final customerId = _normalizeOptional(request.customerId);
  final explicitInvoice = _normalizeOptional(request.invoiceNumber);

  final existing = db.select('SELECT * FROM transactions WHERE id = ?', [
    request.transactionId,
  ]);
  if (existing.isNotEmpty) {
    final row = existing.first;
    if (!_sameSalePayload(
      db,
      row,
      request,
      customerId: customerId,
      explicitInvoice: explicitInvoice,
    )) {
      throw const IdempotencyConflictException();
    }
    return PostSaleResult(
      transactionId: row['id'] as String,
      invoiceNumber: row['invoice_number'] as String,
      totalAmount: row['total_amount'] as int,
      paidAmount: row['paid_amount'] as int,
      changeAmount: row['change_amount'] as int,
      stockShortage: _readStoredStockShortage(db, request.transactionId),
      reusedExisting: true,
    );
  }

  final expectation = _resolveSale(db, request.lines);
  if (request.paidAmount < 0) {
    throw const DomainValidationException('paidAmount tidak boleh negatif.');
  }
  if (request.paidAmount < expectation.total) {
    throw const DomainValidationException(
      'paidAmount lebih kecil dari total_amount.',
    );
  }
  final changeAmount = subtractInt64(request.paidAmount, expectation.total);
  final invoiceNumber =
      explicitInvoice ??
      _nextInvoiceNumber(db, effectiveClock.nowUtc(), idGen);
  if (explicitInvoice != null) {
    _syncInvoiceSequence(db, explicitInvoice, effectiveClock.nowUtc(), idGen);
  }

  try {
    db.execute(
      'INSERT INTO transactions (id, invoice_number, warehouse_id, customer_id, '
      'staff_id, status, payment_method, total_amount, paid_amount, '
      'change_amount, approved_by, voided_at, void_reason, created_at, '
      'updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        request.transactionId,
        invoiceNumber,
        request.warehouseId,
        customerId,
        request.staffId,
        'completed',
        request.paymentMethod,
        expectation.total,
        request.paidAmount,
        changeAmount,
        null,
        null,
        null,
        createdAt,
        createdAt,
      ],
    );
  } on SqliteException catch (error) {
    if (_isInvoiceUniqueViolation(error)) {
      throw const InvoiceConflictException();
    }
    rethrow;
  }

  var stockShortage = false;
  for (final line in expectation.lines) {
    final product = readProduct(db, line.productId);
    if (product.isActive != 1) {
      throw const DomainValidationException('Produk tidak aktif.');
    }
    final warehouseQty = _warehouseQuantity(
      db,
      productId: line.productId,
      warehouseId: request.warehouseId,
    );
    if (request.rejectIfInsufficientStock && warehouseQty < line.qtyBase) {
      throw const InsufficientStockException();
    }
    final projectedWarehouseQty = subtractInt64(warehouseQty, line.qtyBase);
    final cost = applySaleCost(
      qtyStok: product.stockQty,
      stockValue: product.stockValue,
      qtyJual: line.qtyBase,
      lastCost: product.lastCost,
      costKnown: product.costKnown,
    );

    db.execute(
      'INSERT INTO transaction_items (id, transaction_id, product_id, '
      'product_unit_id, qty, conversion_factor, qty_base, unit_price, '
      'line_total, value_applied, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        idGen.nextId(),
        request.transactionId,
        line.productId,
        line.productUnitId,
        line.qty,
        line.conversionFactor,
        line.qtyBase,
        line.unitPrice,
        line.lineTotal,
        cost.valueApplied,
        createdAt,
      ],
    );
    insertMovement(
      db,
      ids: idGen,
      productId: line.productId,
      warehouseId: request.warehouseId,
      movementType: 'sale',
      qtyDelta: negateInt64(line.qtyBase),
      valueDelta: negateInt64(cost.valueApplied),
      refType: 'transaction',
      refId: request.transactionId,
      createdBy: request.staffId,
      createdAt: createdAt,
    );
    updateProductCache(
      db,
      productId: line.productId,
      stockQty: cost.qty,
      stockValue: cost.stockValue,
      costKnown: product.costKnown,
      lastCost: product.lastCost,
      updatedAt: createdAt,
    );
    if (projectedWarehouseQty < 0) stockShortage = true;
  }

  insertAuditLog(
    db,
    ids: idGen,
    eventType: 'sale',
    entityType: 'transaction',
    entityId: request.transactionId,
    actorId: request.staffId,
    approvedBy: null,
    details: canonicalJson({
      'invoice_number': invoiceNumber,
      'total_amount': expectation.total,
      'payment_method': request.paymentMethod,
      'stock_shortage': stockShortage,
    }),
    createdAt: createdAt,
  );

  return PostSaleResult(
    transactionId: request.transactionId,
    invoiceNumber: invoiceNumber,
    totalAmount: expectation.total,
    paidAmount: request.paidAmount,
    changeAmount: changeAmount,
    stockShortage: stockShortage,
    reusedExisting: false,
  );
}

bool _sameSalePayload(
  Database db,
  Row row,
  PostSaleRequest request, {
  required String? customerId,
  required String? explicitInvoice,
}) {
  if ((row['warehouse_id'] as String) != request.warehouseId) return false;
  if ((row['staff_id'] as String) != request.staffId) return false;
  if ((row['payment_method'] as String) != request.paymentMethod) return false;
  if ((row['customer_id'] as String?) != customerId) return false;
  if (explicitInvoice != null &&
      explicitInvoice != (row['invoice_number'] as String)) {
    return false;
  }

  final int total;
  final List<String> expectedKeys;
  try {
    var runningTotal = 0;
    final keys = <String>[];
    for (final line in request.lines) {
      if (line.qty <= 0 || line.unitPrice < 0) return false;
      final lineTotal = multiplyInt64(line.qty, line.unitPrice);
      runningTotal = addInt64(runningTotal, lineTotal);
      keys.add(
        canonicalJson({
          'product_id': line.productId,
          'product_unit_id': line.productUnitId,
          'qty': line.qty,
          'unit_price': line.unitPrice,
          'line_total': lineTotal,
        }),
      );
    }
    total = runningTotal;
    keys.sort();
    expectedKeys = keys;
  } on IntegerOverflowException {
    return false;
  }

  if ((row['total_amount'] as int) != total) return false;
  if ((row['paid_amount'] as int) != request.paidAmount) return false;
  if ((row['change_amount'] as int) != request.paidAmount - total) {
    return false;
  }

  final stored = db.select(
    'SELECT product_id, product_unit_id, qty, unit_price, line_total '
    'FROM transaction_items WHERE transaction_id = ?',
    [request.transactionId],
  );
  final storedKeys = [
    for (final item in stored)
      canonicalJson({
        'product_id': item['product_id'],
        'product_unit_id': item['product_unit_id'],
        'qty': item['qty'],
        'unit_price': item['unit_price'],
        'line_total': item['line_total'],
      }),
  ]..sort();
  if (storedKeys.length != expectedKeys.length) return false;
  for (var index = 0; index < storedKeys.length; index++) {
    if (storedKeys[index] != expectedKeys[index]) return false;
  }
  return true;
}

int _warehouseQuantity(
  Database db, {
  required String productId,
  required String warehouseId,
}) {
  final rows = db.select(
    'SELECT COALESCE(SUM(qty_delta), 0) AS qty FROM stock_movements '
    'WHERE product_id = ? AND warehouse_id = ?',
    [productId, warehouseId],
  );
  return rows.first['qty'] as int;
}

bool _readStoredStockShortage(Database db, String transactionId) {
  final rows = db.select(
    "SELECT details FROM audit_log WHERE event_type = 'sale' "
    "AND entity_type = 'transaction' AND entity_id = ? "
    'ORDER BY created_at LIMIT 1',
    [transactionId],
  );
  if (rows.isEmpty) return false;
  final details = rows.first['details'];
  if (details is! String) return false;
  final Object? decoded;
  try {
    decoded = jsonDecode(details);
  } on FormatException {
    return false;
  }
  if (decoded is Map && decoded['stock_shortage'] is bool) {
    return decoded['stock_shortage'] as bool;
  }
  return false;
}

_SaleExpectation _resolveSale(Database db, List<SaleLineInput> lines) {
  var total = 0;
  final resolved = <_ResolvedSaleLine>[];
  for (final line in lines) {
    if (line.qty <= 0) {
      throw const DomainValidationException('qty penjualan wajib > 0.');
    }
    if (line.unitPrice < 0) {
      throw const DomainValidationException('unit_price tidak boleh negatif.');
    }
    final conversionFactor = readConversionFactor(
      db,
      productUnitId: line.productUnitId,
      productId: line.productId,
    );
    final qtyBase = multiplyInt64(line.qty, conversionFactor);
    final lineTotal = multiplyInt64(line.qty, line.unitPrice);
    total = addInt64(total, lineTotal);
    resolved.add(
      _ResolvedSaleLine(
        productId: line.productId,
        productUnitId: line.productUnitId,
        qty: line.qty,
        conversionFactor: conversionFactor,
        qtyBase: qtyBase,
        unitPrice: line.unitPrice,
        lineTotal: lineTotal,
      ),
    );
  }
  return _SaleExpectation(total: total, lines: resolved);
}

String _nextInvoiceNumber(Database db, DateTime nowUtc, UuidV7Generator ids) {
  final deviceCode = readSetting(db, 'device_code');
  if (deviceCode == null || deviceCode.trim().isEmpty) {
    throw const DomainValidationException('settings.device_code wajib diisi.');
  }
  final timezone = readSetting(db, 'store_timezone');
  if (timezone == null || timezone.trim().isEmpty) {
    throw const DomainValidationException(
      'settings.store_timezone wajib diisi.',
    );
  }
  final storeOffset = StoreOffset.parse(timezone);
  final normalizedCode = deviceCode.trim();
  var sequence = addInt64(_readInvoiceSequence(db), 1);

  String candidate(int value) => formatInvoiceNumber(
    deviceCode: normalizedCode,
    utc: nowUtc,
    storeOffset: storeOffset,
    sequence: value,
  );

  while (db.select(
    'SELECT 1 FROM transactions WHERE invoice_number = ? LIMIT 1',
    [candidate(sequence)],
  ).isNotEmpty) {
    sequence = addInt64(sequence, 1);
  }

  final invoice = candidate(sequence);
  upsertSetting(
    db,
    ids: ids,
    key: 'last_invoice_seq',
    value: '$sequence',
    updatedAt: formatUtcIso8601(nowUtc),
  );
  return invoice;
}

/// Menaikkan counter urutan bila invoice eksplisit memakai format allocator.
void _syncInvoiceSequence(
  Database db,
  String explicitInvoice,
  DateTime nowUtc,
  UuidV7Generator ids,
) {
  final deviceCode = readSetting(db, 'device_code')?.trim();
  if (deviceCode == null || deviceCode.isEmpty) return;
  final pattern = RegExp('^${RegExp.escape(deviceCode)}-(\\d{6})-(\\d+)\$');
  final match = pattern.firstMatch(explicitInvoice);
  if (match == null) return;
  final digits = match.group(2)!;
  final sequence = int.tryParse(digits);
  if (sequence == null || sequence < 1) return;
  if (digits != sequence.toString().padLeft(4, '0')) return;
  final lastSequence = _readInvoiceSequence(db);
  if (sequence <= lastSequence) return;
  upsertSetting(
    db,
    ids: ids,
    key: 'last_invoice_seq',
    value: '$sequence',
    updatedAt: formatUtcIso8601(nowUtc),
  );
}

int _readInvoiceSequence(Database db) {
  final lastSequence = int.tryParse(readSetting(db, 'last_invoice_seq') ?? '0');
  if (lastSequence == null || lastSequence < 0) {
    throw const DomainValidationException(
      'settings.last_invoice_seq tidak valid.',
    );
  }
  return lastSequence;
}

bool _isInvoiceUniqueViolation(SqliteException error) {
  final message = error.message.toLowerCase();
  return message.contains('unique constraint failed') &&
      message.contains('transactions.invoice_number');
}

String? _normalizeOptional(String? value) {
  final normalized = value?.trim();
  if (normalized == null || normalized.isEmpty) return null;
  return normalized;
}
