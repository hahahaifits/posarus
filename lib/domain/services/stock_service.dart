/// Facade stok untuk `lib/features/stock/`.
///
/// Semua perubahan stok wajib lewat `postPurchase` (restok), `postAdjustment`
/// (koreksi), dan `postTransfer` (transfer antar gudang). Facade ini tidak
/// pernah menulis cache stok langsung dan tidak mengekspos SQL ke UI.
library;

import 'package:sqlite3/sqlite3.dart';

import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import '../../core/utils/invoice_gen.dart';
import '../queries/product_queries.dart';
import '../queries/stock_queries.dart';
import 'app_bootstrap.dart';
import 'costing.dart';
import 'domain_errors.dart';
import 'post_adjustment.dart';
import 'post_purchase.dart';
import 'post_transfer.dart';
import 'session_guard.dart';
import 'staff_roles.dart';

/// Kesalahan stok dengan pesan ramah untuk UI.
class StockServiceException extends DomainException {
  const StockServiceException(super.message);
}

/// Hasil transfer; [alreadyRecorded] true berarti retry duplikat dianggap
/// "sudah tercatat", bukan error fatal.
final class StockTransferOutcome {
  const StockTransferOutcome({
    required this.transferId,
    required this.alreadyRecorded,
    required this.itemCount,
  });

  final String transferId;
  final bool alreadyRecorded;
  final int itemCount;
}

/// Satu baris formulir restok (total bayar per baris, bukan harga satuan).
final class StockPurchaseLineInput {
  const StockPurchaseLineInput({
    required this.productId,
    required this.productUnitId,
    required this.qty,
    required this.totalAmount,
    this.note,
  });

  final String productId;
  final String productUnitId;
  final int qty;
  final int totalAmount;

  /// Catatan per baris (opsional); disimpan di `purchase_items.note`.
  final String? note;
}

/// Layanan baca/tulis stok untuk layar stok.
class StockService {
  StockService({required this.session, Clock? clock, UuidV7Generator? ids})
    : _clock = clock ?? Clock() {
    _ids = ids ?? UuidV7Generator(clock: _clock);
  }

  final AppSession session;
  final Clock _clock;
  late final UuidV7Generator _ids;

  Database get _db => session.database;

  /// Offset zona waktu toko dari `settings.store_timezone`.
  StoreOffset get storeOffset => StoreOffset.parse(session.storeTimezone);

  String get _actorId {
    final id = session.effectiveStaffId;
    if (id == null) {
      throw const StockServiceException(
        'Staf yang bertugas tidak ditemukan. Pilih staf lalu coba lagi.',
      );
    }
    return id;
  }

  /// UUIDv7 baru untuk satu draft formulir (restok/koreksi/transfer).
  String newDraftId() => _ids.nextId();

  /// Hari toko saat ini (komponen tanggal mengikuti zona toko).
  DateTime currentStoreDay() {
    final storeTime = storeOffset.toStoreTime(_clock.nowUtc());
    return DateTime(storeTime.year, storeTime.month, storeTime.day);
  }

  /// Awal hari toko [localDay] dalam UTC.
  DateTime storeDayStartUtc(DateTime localDay) => DateTime.utc(
    localDay.year,
    localDay.month,
    localDay.day,
  ).subtract(Duration(minutes: storeOffset.minutes));

  /// Awal hari toko berikutnya (batas eksklusif) dalam UTC.
  DateTime storeDayEndUtcExclusive(DateTime localDay) =>
      storeDayStartUtc(localDay.add(const Duration(days: 1)));

  /// Ringkasan stok global (cache) untuk layar stok.
  List<ProductStockRow> stockRows({bool activeOnly = true}) {
    requireCapability(session, Capability.viewStock);
    return listProductStock(_db, activeOnly: activeOnly);
  }

  /// Produk aktif beserta satuannya untuk formulir restok/transfer.
  List<ProductCatalogRow> sellableProducts() {
    requireCapability(session, Capability.viewStock);
    return listProductCatalog(_db, includeInactive: false);
  }

  /// Semua gudang aktif.
  List<WarehouseRow> activeWarehouses() {
    requireCapability(session, Capability.viewStock);
    return listWarehouses(_db);
  }

  /// True bila toko punya minimal dua gudang aktif (syarat transfer).
  bool get hasMultipleWarehouses {
    requireCapability(session, Capability.viewStock);
    return listWarehouses(_db).length >= 2;
  }

  /// Qty per (produk, gudang) dari buku besar.
  List<WarehouseStockRow> warehouseStock() {
    requireCapability(session, Capability.viewStock);
    return listWarehouseStock(_db);
  }

  /// Total nilai modal persediaan (global).
  int inventoryValue() {
    requireCapability(session, Capability.viewStock);
    return totalStockValue(_db);
  }

  /// Produk stok habis/minus.
  List<ProductStockRow> outOfStock() {
    requireCapability(session, Capability.viewStock);
    return listOutOfStockProducts(_db);
  }

  /// Produk yang modalnya belum diketahui.
  List<ProductStockRow> unknownCost() {
    requireCapability(session, Capability.viewStock);
    return listUnknownCostProducts(_db);
  }

  /// Riwayat mutasi stok. [fromUtc]/[toUtc] sudah dalam UTC ISO-8601.
  List<StockMovementRow> movements({
    String? productId,
    String? fromUtc,
    String? toUtc,
    int limit = 200,
  }) {
    requireCapability(session, Capability.viewStock);
    return listStockMovements(
      _db,
      productId: productId,
      fromUtc: fromUtc,
      toUtc: toUtc,
      limit: limit,
    );
  }

  /// Daftar nama pemasok aktif untuk saran formulir restok.
  List<String> supplierNames() {
    requireCapability(session, Capability.viewStock);
    final rows = _db.select(
      'SELECT name FROM suppliers WHERE is_active = 1 ORDER BY name',
    );
    return [for (final row in rows) row['name'] as String];
  }

  /// Restok satu baris demi kompatibilitas; lihat [purchaseBatch].
  ///
  /// Harga per unit dihitung dengan `divRoundHalfUp` agar tetap integer; total
  /// yang tercatat = `unitCost * qty`. Idempoten berdasarkan [purchaseRefId].
  PostPurchaseResult purchase({
    required String purchaseRefId,
    required String supplierName,
    required String productId,
    required String productUnitId,
    required String warehouseId,
    required int qty,
    required int totalAmount,
  }) => purchaseBatch(
    purchaseRefId: purchaseRefId,
    supplierName: supplierName,
    warehouseId: warehouseId,
    lines: [
      StockPurchaseLineInput(
        productId: productId,
        productUnitId: productUnitId,
        qty: qty,
        totalAmount: totalAmount,
      ),
    ],
  );

  /// Restok berbatch: satu pemasok, banyak baris, satu dokumen pembelian.
  ///
  /// Total bayar per baris dibagi ke qty dengan `divRoundHalfUp` agar modal per
  /// satuan tetap integer; total yang tercatat = `unitCost * qty`.
  PostPurchaseResult purchaseBatch({
    required String purchaseRefId,
    required String supplierName,
    required String warehouseId,
    required List<StockPurchaseLineInput> lines,
    String? note,
  }) {
    requireCapability(session, Capability.manageStock);
    if (lines.isEmpty) {
      throw const StockServiceException('Pembelian wajib punya minimal 1 item.');
    }
    if (supplierName.trim().isEmpty) {
      throw const StockServiceException('Nama pemasok wajib diisi.');
    }
    final resolved = <PurchaseLineInput>[];
    for (final line in lines) {
      if (line.qty <= 0) {
        throw const StockServiceException('Jumlah beli wajib lebih dari 0.');
      }
      if (line.totalAmount < 0) {
        throw const StockServiceException('Total bayar tidak boleh negatif.');
      }
      resolved.add(
        PurchaseLineInput(
          productId: line.productId,
          productUnitId: line.productUnitId,
          qty: line.qty,
          unitCost: divRoundHalfUp(line.totalAmount, line.qty),
          note: line.note,
        ),
      );
    }
    return postPurchase(
      _db,
      PostPurchaseRequest(
        purchaseRefId: purchaseRefId,
        warehouseId: warehouseId,
        staffId: _actorId,
        supplierName: supplierName.trim(),
        note: note,
        lines: resolved,
      ),
      clock: _clock,
      ids: _ids,
    );
  }

  /// Koreksi stok: [qtyDelta] != 0 (positif menambah, negatif mengurangi).
  ///
  /// [unitCost] hanya boleh diisi saat menambah stok. [reason] wajib.
  PostAdjustmentResult adjust({
    required String adjustmentRefId,
    required String productId,
    required String warehouseId,
    required int qtyDelta,
    required String reason,
    int? unitCost,
  }) {
    requireCapability(session, Capability.manageStock);
    final note = reason.trim();
    if (note.isEmpty) {
      throw const StockServiceException('Alasan koreksi wajib diisi.');
    }
    if (qtyDelta == 0) {
      throw const StockServiceException(
        'Jumlah koreksi wajib lebih dari 0 (pilih tambah atau kurang).',
      );
    }
    if (qtyDelta < 0 && unitCost != null) {
      throw const StockServiceException(
        'Modal per unit hanya untuk koreksi yang menambah stok.',
      );
    }
    if (unitCost != null && unitCost < 0) {
      throw const StockServiceException('Modal per unit tidak boleh negatif.');
    }
    return postAdjustment(
      _db,
      PostAdjustmentRequest(
        adjustmentRefId: adjustmentRefId,
        warehouseId: warehouseId,
        productId: productId,
        qtyDelta: qtyDelta,
        createdBy: _actorId,
        unitCost: unitCost,
        note: note,
      ),
      clock: _clock,
      ids: _ids,
    );
  }

  /// Transfer antar gudang, langsung diselesaikan (`completed`).
  ///
  /// Retry dengan [transferId] yang sudah ada dikembalikan sebagai
  /// [StockTransferOutcome.alreadyRecorded] = true ("sudah tercatat").
  StockTransferOutcome transfer({
    required String transferId,
    required String fromWarehouseId,
    required String toWarehouseId,
    required String productId,
    required String productUnitId,
    required int qty,
  }) {
    requireCapability(session, Capability.manageStock);
    if (fromWarehouseId == toWarehouseId) {
      throw const StockServiceException(
        'Gudang asal dan tujuan wajib berbeda.',
      );
    }
    if (qty <= 0) {
      throw const StockServiceException('Jumlah transfer wajib lebih dari 0.');
    }
    if (transferExists(_db, transferId)) {
      return StockTransferOutcome(
        transferId: transferId,
        alreadyRecorded: true,
        itemCount: 0,
      );
    }
    try {
      final result = postTransfer(
        _db,
        PostTransferRequest(
          transferId: transferId,
          fromWarehouseId: fromWarehouseId,
          toWarehouseId: toWarehouseId,
          createdBy: _actorId,
          lines: [
            TransferLineInput(
              productId: productId,
              productUnitId: productUnitId,
              qty: qty,
            ),
          ],
          complete: true,
        ),
        clock: _clock,
        ids: _ids,
      );
      return StockTransferOutcome(
        transferId: result.transferId,
        alreadyRecorded: false,
        itemCount: result.itemCount,
      );
    } on DomainValidationException catch (error) {
      // Balapan dua request dengan ID sama: perlakukan sebagai "sudah tercatat".
      if (error.message == 'Transfer sudah ada.') {
        return StockTransferOutcome(
          transferId: transferId,
          alreadyRecorded: true,
          itemCount: 0,
        );
      }
      rethrow;
    }
  }
}
