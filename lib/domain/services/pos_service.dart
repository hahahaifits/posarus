/// Facade kasir untuk `lib/features/pos/`.
///
/// Penjualan tetap lewat `postSale` (idempoten berdasarkan `transactions.id`),
/// void lewat `postVoid`, dan verifikasi PIN lewat `StaffPinService`.
/// `features/` tidak menyentuh `core/db/` maupun menulis stok langsung.
library;

import 'package:sqlite3/sqlite3.dart';

import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import '../queries/pos_queries.dart';
import '../queries/product_queries.dart';
import 'app_bootstrap.dart';
import 'domain_errors.dart';
import 'post_sale.dart';
import 'post_void.dart';
import 'staff_pin_service.dart';

/// Kesalahan kasir dengan pesan ramah untuk UI.
class PosServiceException extends DomainException {
  const PosServiceException(super.message);
}

/// Satu baris checkout dari keranjang.
final class PosCheckoutLine {
  const PosCheckoutLine({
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

/// Layanan baca katalog + tulis penjualan/void untuk layar kasir.
class PosService {
  PosService({
    required this.session,
    this.pinService = const StaffPinService(),
    Clock? clock,
    UuidV7Generator? ids,
  }) : _clock = clock ?? Clock() {
    _ids = ids ?? UuidV7Generator(clock: _clock);
  }

  final AppSession session;
  final StaffPinService pinService;
  final Clock _clock;
  late final UuidV7Generator _ids;

  Database get _db => session.database;

  /// ID idempotensi baru untuk satu draft keranjang.
  String newDraftId() => _ids.nextId();

  /// Cari produk aktif untuk kasir.
  List<ProductCatalogRow> searchProducts(String query, {int limit = 20}) =>
      searchPosCatalog(_db, query: query, limit: limit);

  /// Produk aktif berdasarkan barcode tepat, atau `null`.
  ProductCatalogRow? findByBarcode(String barcode) =>
      findProductByBarcode(_db, barcode);

  /// Gudang default untuk penjualan.
  String? get defaultWarehouseIdValue => defaultWarehouseId(_db);

  /// Nama admin aktif, untuk judul dialog PIN.
  String? get adminName {
    final id = session.adminStaffId;
    if (id == null) return null;
    return staffName(_db, id);
  }

  /// Transaksi terbaru untuk daftar riwayat.
  List<PosTransactionRow> recentTransactions({int limit = 20}) =>
      listPosTransactions(_db, limit: limit);

  /// Item satu transaksi untuk struk.
  List<PosTransactionItemRow> transactionItems(String transactionId) =>
      listPosTransactionItems(_db, transactionId);

  /// Menjalankan penjualan tunai atomik dengan idempotency key [transactionId].
  PostSaleResult checkout({
    required String transactionId,
    required List<PosCheckoutLine> lines,
    required int paidAmount,
    bool rejectIfInsufficientStock = false,
  }) {
    final staffId = session.adminStaffId;
    if (staffId == null) {
      throw const PosServiceException(
        'Admin aktif tidak ditemukan. Masuk ulang sebagai admin.',
      );
    }
    final warehouseId = defaultWarehouseId(_db);
    if (warehouseId == null) {
      throw const PosServiceException(
        'Gudang default tidak ditemukan. Buat gudang terlebih dahulu.',
      );
    }
    return postSale(
      _db,
      PostSaleRequest(
        transactionId: transactionId,
        warehouseId: warehouseId,
        staffId: staffId,
        paymentMethod: 'cash',
        paidAmount: paidAmount,
        lines: [
          for (final line in lines)
            SaleLineInput(
              productId: line.productId,
              productUnitId: line.productUnitId,
              qty: line.qty,
              unitPrice: line.unitPrice,
            ),
        ],
        rejectIfInsufficientStock: rejectIfInsufficientStock,
      ),
      clock: _clock,
      ids: _ids,
    );
  }

  /// Void transaksi oleh admin aktif. PIN diverifikasi terpisah di UI.
  PostVoidResult voidTransaction({
    required String transactionId,
    required String reason,
  }) {
    final approvedBy = session.adminStaffId;
    if (approvedBy == null) {
      throw const PosServiceException(
        'Admin aktif tidak ditemukan. Void butuh persetujuan admin.',
      );
    }
    return postVoid(
      _db,
      PostVoidRequest(
        transactionId: transactionId,
        approvedBy: approvedBy,
        voidReason: reason,
      ),
      clock: _clock,
      ids: _ids,
    );
  }

  /// Memeriksa PIN admin aktif (backoff/lockout ditangani `StaffPinService`).
  Future<StaffPinCheck> verifyAdminPin(String pin) {
    final staffId = session.adminStaffId;
    if (staffId == null) {
      throw const StaffPinDataException(
        'Admin aktif tidak ditemukan. Masuk ulang sebagai admin.',
      );
    }
    return pinService.verifyPin(db: _db, staffId: staffId, pin: pin);
  }
}
