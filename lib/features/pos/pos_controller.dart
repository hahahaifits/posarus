/// State keranjang kasir + idempotensi satu UUIDv7 per draft.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import '../../domain/queries/product_queries.dart';
import '../../domain/services/costing.dart';
import '../../domain/services/pos_service.dart';
import '../../domain/services/post_sale.dart';
import '../products/money_format.dart';

/// Batas maksimum qty satu baris keranjang (input langsung maupun tombol +).
const int kPosMaxLineQty = 999999;

/// Stok satuan dasar yang dibaca sekali saat produk masuk keranjang.
final class PosProductStock {
  const PosProductStock({required this.stockQty, required this.baseUnitName});

  /// `products.stock_qty` dalam satuan dasar.
  final int stockQty;

  /// Nama satuan dasar, untuk label kekurangan stok yang jelas.
  final String baseUnitName;
}

/// Ringkasan stok satu baris keranjang (dihitung dari state, tanpa query).
final class PosLineStock {
  const PosLineStock({
    required this.displayStock,
    required this.requestedBase,
    required this.stockQty,
    required this.baseUnitName,
  });

  /// `stockQty ~/ conversionFactor` dalam satuan baris.
  final int displayStock;

  /// Total kebutuhan semua baris produk yang sama dalam satuan dasar.
  final int requestedBase;

  /// Stok satuan dasar saat produk masuk keranjang.
  final int stockQty;

  /// Nama satuan dasar produk.
  final String baseUnitName;

  /// True bila kebutuhan gabungan melebihi stok (tetap boleh dibayar).
  bool get isShort => requestedBase > stockQty;

  /// Kekurangan dalam satuan dasar; `0` bila stok cukup.
  int get shortageBase => isShort ? requestedBase - stockQty : 0;

  /// Teks kecil di bawah nama/satuan baris keranjang.
  String get label {
    if (!isShort) {
      return 'stok $displayStock';
    }
    return baseUnitName.isEmpty
        ? 'stok kurang $shortageBase'
        : 'stok kurang $shortageBase $baseUnitName';
  }
}

/// Satu baris keranjang.
final class PosCartLine {
  const PosCartLine({
    required this.productId,
    required this.productName,
    required this.productUnitId,
    required this.unitName,
    required this.conversionFactor,
    required this.qty,
    required this.unitPrice,
  });

  final String productId;
  final String productName;
  final String productUnitId;
  final String unitName;
  final int conversionFactor;
  final int qty;
  final int unitPrice;

  int get lineTotal => multiplyInt64(qty, unitPrice);

  PosCartLine copyWith({int? qty, int? unitPrice}) => PosCartLine(
    productId: productId,
    productName: productName,
    productUnitId: productUnitId,
    unitName: unitName,
    conversionFactor: conversionFactor,
    qty: qty ?? this.qty,
    unitPrice: unitPrice ?? this.unitPrice,
  );
}

/// Satu baris struk (snapshot setelah penjualan berhasil).
final class PosReceiptLine {
  const PosReceiptLine({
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

/// Ringkasan struk untuk dialog setelah pembayaran.
final class PosReceipt {
  const PosReceipt({
    required this.transactionId,
    required this.invoiceNumber,
    required this.lines,
    required this.totalAmount,
    required this.paidAmount,
    required this.changeAmount,
    required this.stockShortage,
  });

  final String transactionId;
  final String invoiceNumber;
  final List<PosReceiptLine> lines;
  final int totalAmount;
  final int paidAmount;
  final int changeAmount;
  final bool stockShortage;
}

/// Pengendali layar kasir.
class PosController extends ChangeNotifier {
  PosController({required this.service, Clock? clock, UuidV7Generator? ids})
    : _clock = clock ?? Clock() {
    _ids = ids ?? UuidV7Generator(clock: _clock);
    _draftId = _ids.nextId();
  }

  final PosService service;
  final Clock _clock;
  late final UuidV7Generator _ids;
  final List<PosCartLine> _lines = [];
  final Map<String, PosProductStock> _stockByProduct = {};
  late String _draftId;
  bool _busy = false;
  PosReceipt? _receipt;

  List<PosCartLine> get lines => List.unmodifiable(_lines);

  String get draftId => _draftId;

  bool get isBusy => _busy;

  PosReceipt? get receipt => _receipt;

  /// Stok satuan dasar yang tersimpan saat produk masuk keranjang.
  ///
  /// Dibaca sekali dari `ProductCatalogRow.stockQty`; pemanggilan berulang pada
  /// setiap rebuild hanya membaca map ini, bukan DB.
  PosProductStock? stockSnapshot(String productId) =>
      _stockByProduct[productId];

  /// Total kebutuhan semua baris produk [productId] dalam satuan dasar.
  int requestedBaseFor(String productId) {
    var total = 0;
    for (final line in _lines) {
      if (line.productId != productId) continue;
      total = addInt64(total, multiplyInt64(line.qty, line.conversionFactor));
    }
    return total;
  }

  /// Ringkasan stok untuk satu baris keranjang.
  PosLineStock stockFor(PosCartLine line) {
    final snapshot = _stockByProduct[line.productId];
    final stockQty = snapshot?.stockQty ?? 0;
    final factor = line.conversionFactor;
    return PosLineStock(
      displayStock: factor > 0 ? stockQty ~/ factor : 0,
      requestedBase: requestedBaseFor(line.productId),
      stockQty: stockQty,
      baseUnitName: snapshot?.baseUnitName ?? '',
    );
  }

  int get total {
    var total = 0;
    for (final line in _lines) {
      total = addInt64(total, line.lineTotal);
    }
    return total;
  }

  int get itemCount {
    var count = 0;
    for (final line in _lines) {
      count += line.qty;
    }
    return count;
  }

  /// Menambah produk ke keranjang.
  ///
  /// Mengembalikan pesan penolakan bila produk belum layak dijual: harga jual
  /// satuan masih kosong atau stok belum pernah masuk lewat Stok & Gudang.
  /// `null` berarti baris berhasil ditambahkan.
  String? addProduct(
    ProductCatalogRow product,
    ProductUnitRow unit, {
    int qty = 1,
  }) {
    if (_busy || qty <= 0) return null;
    if (unit.sellPrice <= 0) {
      return 'Harga jual ${product.name} (${unit.name}) belum diisi. '
          'Lengkapi dulu di menu Produk.';
    }
    if (!product.hasStockEntry) {
      return 'Stok ${product.name} belum pernah masuk. Catat restok dulu di '
          'Stok & Gudang.';
    }
    // Stok dibaca sekali saat produk masuk keranjang; rebuild berikutnya hanya
    // membaca map ini sehingga tidak ada query berulang per frame.
    _stockByProduct.putIfAbsent(
      product.id,
      () => PosProductStock(
        stockQty: product.stockQty,
        baseUnitName: product.baseUnit?.name ?? unit.name,
      ),
    );
    final index = _lines.indexWhere(
      (line) => line.productId == product.id && line.productUnitId == unit.id,
    );
    if (index >= 0) {
      final nextQty = _clampQty(_lines[index].qty + qty);
      _lines[index] = _lines[index].copyWith(qty: nextQty);
    } else {
      _lines.add(
        PosCartLine(
          productId: product.id,
          productName: product.name,
          productUnitId: unit.id,
          unitName: unit.name,
          conversionFactor: unit.conversionFactor,
          qty: _clampQty(qty),
          unitPrice: unit.sellPrice,
        ),
      );
    }
    _invalidateDraft();
    notifyListeners();
    return null;
  }

  void setQty(int index, int qty) {
    if (_busy || index < 0 || index >= _lines.length) return;
    if (qty <= 0) {
      removeAt(index);
      return;
    }
    _lines[index] = _lines[index].copyWith(qty: _clampQty(qty));
    _invalidateDraft();
    notifyListeners();
  }

  void setUnitPrice(int index, int unitPrice) {
    if (_busy || index < 0 || index >= _lines.length || unitPrice < 0) {
      return;
    }
    _lines[index] = _lines[index].copyWith(unitPrice: unitPrice);
    _invalidateDraft();
    notifyListeners();
  }

  void removeAt(int index) {
    if (_busy || index < 0 || index >= _lines.length) return;
    _lines.removeAt(index);
    _invalidateDraft();
    notifyListeners();
  }

  void clearCart() {
    if (_busy) return;
    _lines.clear();
    _stockByProduct.clear();
    _invalidateDraft();
    notifyListeners();
  }

  /// Menjalankan checkout. Draft id dipertahankan bila percobaan gagal agar
  /// retry dengan payload identik aman (idempoten).
  Future<PostSaleResult> checkout({
    required int paidAmount,
    required bool rejectIfInsufficientStock,
    String paymentMethod = 'cash',
  }) async {
    if (_busy) {
      throw const PosServiceException('Pembayaran sedang diproses.');
    }
    if (_lines.isEmpty) {
      throw const PosServiceException('Keranjang masih kosong.');
    }
    final totalAmount = total;
    if (paidAmount < totalAmount) {
      throw PosServiceException(
        'Uang dibayar kurang dari total ${formatRupiah(totalAmount)}.',
      );
    }
    final snapshot = List<PosCartLine>.of(_lines);
    _busy = true;
    notifyListeners();
    try {
      final result = await Future<PostSaleResult>.sync(
        () => service.checkout(
          transactionId: _draftId,
          lines: [
            for (final line in snapshot)
              PosCheckoutLine(
                productId: line.productId,
                productUnitId: line.productUnitId,
                qty: line.qty,
                unitPrice: line.unitPrice,
              ),
          ],
          paidAmount: paidAmount,
          paymentMethod: paymentMethod,
          rejectIfInsufficientStock: rejectIfInsufficientStock,
        ),
      );
      _receipt = PosReceipt(
        transactionId: result.transactionId,
        invoiceNumber: result.invoiceNumber,
        lines: [
          for (final line in snapshot)
            PosReceiptLine(
              productName: line.productName,
              unitName: line.unitName,
              qty: line.qty,
              unitPrice: line.unitPrice,
              lineTotal: line.lineTotal,
            ),
        ],
        totalAmount: result.totalAmount,
        paidAmount: result.paidAmount,
        changeAmount: result.changeAmount,
        stockShortage: result.stockShortage,
      );
      _lines.clear();
      _stockByProduct.clear();
      _draftId = _ids.nextId();
      return result;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  void dismissReceipt() {
    _receipt = null;
    notifyListeners();
  }

  void _invalidateDraft() {
    _draftId = _ids.nextId();
  }
}

int _clampQty(int qty) => qty > kPosMaxLineQty ? kPosMaxLineQty : qty;
