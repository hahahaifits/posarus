/// Fungsi murni pembulatan dan nilai persediaan moving average global.
///
/// Semua nilai uang/qty adalah integer 64-bit. Setiap perkalian/penjumlahan
/// diperiksa overflow secara eksplisit (tanpa `assert`).
library;

import 'domain_errors.dart';

/// Batas bawah integer 64-bit bertanda.
const int minInt64 = -9223372036854775808;

/// Batas atas integer 64-bit bertanda.
const int maxInt64 = 9223372036854775807;

/// Penjumlahan dengan deteksi overflow integer 64-bit.
int addInt64(int a, int b) {
  final result = a + b;
  if (b > 0 && result < a) {
    throw const IntegerOverflowException();
  }
  if (b < 0 && result > a) {
    throw const IntegerOverflowException();
  }
  return result;
}

/// Pengurangan dengan deteksi overflow integer 64-bit.
int subtractInt64(int a, int b) {
  final result = a - b;
  if (b > 0 && result > a) {
    throw const IntegerOverflowException();
  }
  if (b < 0 && result < a) {
    throw const IntegerOverflowException();
  }
  return result;
}

/// Negasi dengan deteksi overflow (`-minInt64` tidak dapat diwakili).
int negateInt64(int value) {
  if (value == minInt64) {
    throw const IntegerOverflowException();
  }
  return -value;
}

/// Perkalian dengan deteksi overflow integer 64-bit.
int multiplyInt64(int a, int b) {
  if (a == 0 || b == 0) return 0;
  if (a == minInt64 && b == -1) {
    throw const IntegerOverflowException();
  }
  if (b == minInt64 && a == -1) {
    throw const IntegerOverflowException();
  }
  final result = a * b;
  if (result ~/ b != a) {
    throw const IntegerOverflowException();
  }
  return result;
}

/// Pembulatan setengah ke atas untuk `a / b` dengan `a >= 0`, `b > 0`.
int divRoundHalfUp(int a, int b) {
  if (a < 0 || b <= 0) {
    throw ArgumentError('divRoundHalfUp: a>=0 dan b>0');
  }
  final half = b ~/ 2;
  final sum = addInt64(a, half);
  return sum ~/ b;
}

/// Hasil penerapan pembelian terhadap stok dan nilai persediaan.
final class PurchaseCost {
  const PurchaseCost({
    required this.qty,
    required this.stockValue,
    required this.lastCost,
    required this.costKnown,
  });

  final int qty;
  final int stockValue;
  final int lastCost;
  final int costKnown;
}

/// Hasil penerapan penjualan terhadap stok dan nilai persediaan.
final class SaleCost {
  const SaleCost({
    required this.qty,
    required this.stockValue,
    required this.valueApplied,
    required this.unitCost,
  });

  final int qty;
  final int stockValue;
  final int valueApplied;
  final int unitCost;
}

void _requireValidStock({
  required int qtyStok,
  required int stockValue,
  required int lastCost,
  required int costKnown,
}) {
  if (stockValue < 0) {
    throw const DomainValidationException('stock_value tidak boleh negatif.');
  }
  if (lastCost < 0) {
    throw const DomainValidationException('last_cost tidak boleh negatif.');
  }
  if (costKnown != 0 && costKnown != 1) {
    throw const DomainValidationException('cost_known hanya 0 atau 1.');
  }
  if (costKnown == 0 && stockValue != 0) {
    throw const DomainValidationException(
      'Invarian modal dilanggar: cost_known = 0 wajib stock_value = 0.',
    );
  }
  if (qtyStok <= 0 && stockValue != 0) {
    throw const DomainValidationException(
      'Invarian persediaan dilanggar: qty <= 0 wajib stock_value = 0.',
    );
  }
}

/// Menghitung nilai persediaan setelah pembelian (aturan §4 butir 1-2).
PurchaseCost applyPurchaseCost({
  required int qtyStok,
  required int stockValue,
  required int qtyBeli,
  required int totalBayar,
  required int lastCost,
  required int costKnown,
}) {
  _requireValidStock(
    qtyStok: qtyStok,
    stockValue: stockValue,
    lastCost: lastCost,
    costKnown: costKnown,
  );
  if (qtyBeli <= 0) {
    throw const DomainValidationException('qtyBeli wajib > 0.');
  }
  if (totalBayar < 0) {
    throw const DomainValidationException('totalBayar tidak boleh negatif.');
  }

  final stokAkhir = addInt64(qtyStok, qtyBeli);
  final int added;
  if (qtyStok >= 0) {
    added = totalBayar;
  } else if (stokAkhir <= 0) {
    added = 0;
  } else {
    added = divRoundHalfUp(multiplyInt64(stokAkhir, totalBayar), qtyBeli);
  }

  final newValue = stokAkhir <= 0 ? 0 : addInt64(stockValue, added);
  return PurchaseCost(
    qty: stokAkhir,
    stockValue: newValue,
    lastCost: divRoundHalfUp(totalBayar, qtyBeli),
    costKnown: 1,
  );
}

/// Menghitung nilai persediaan setelah penjualan (aturan §4 butir 3-5).
SaleCost applySaleCost({
  required int qtyStok,
  required int stockValue,
  required int qtyJual,
  required int lastCost,
  required int costKnown,
}) {
  _requireValidStock(
    qtyStok: qtyStok,
    stockValue: stockValue,
    lastCost: lastCost,
    costKnown: costKnown,
  );
  if (qtyJual <= 0) {
    throw const DomainValidationException('qtyJual wajib > 0.');
  }

  final unitCost = costKnown == 1 ? lastCost : 0;
  if (qtyStok <= 0) {
    return SaleCost(
      qty: subtractInt64(qtyStok, qtyJual),
      stockValue: 0,
      valueApplied: 0,
      unitCost: unitCost,
    );
  }

  if (qtyJual < qtyStok) {
    final applied = divRoundHalfUp(multiplyInt64(stockValue, qtyJual), qtyStok);
    return SaleCost(
      qty: subtractInt64(qtyStok, qtyJual),
      stockValue: subtractInt64(stockValue, applied),
      valueApplied: applied,
      unitCost: unitCost,
    );
  }

  return SaleCost(
    qty: subtractInt64(qtyStok, qtyJual),
    stockValue: 0,
    valueApplied: stockValue,
    unitCost: unitCost,
  );
}
