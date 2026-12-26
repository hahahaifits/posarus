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
import 'session_guard.dart';
import 'staff_pin_service.dart';
import 'staff_roles.dart';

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
  List<ProductCatalogRow> searchProducts(String query, {int limit = 20}) {
    requireCapability(session, Capability.sell);
    return searchPosCatalog(_db, query: query, limit: limit);
  }

  /// Produk aktif berdasarkan barcode tepat, atau `null`.
  ProductCatalogRow? findByBarcode(String barcode) {
    requireCapability(session, Capability.sell);
    return findProductByBarcode(_db, barcode);
  }

  /// Gudang default untuk penjualan.
  String? get defaultWarehouseIdValue {
    requireCapability(session, Capability.sell);
    return defaultWarehouseId(_db);
  }

  /// Nama staf pemegang sesi yang berwenang menyetujui void.
  ///
  /// Dialog PIN harus menampilkan nama owner/admin pemegang kata sandi sesi,
  /// bukan nama kasir yang sedang bertugas.
  String? get adminName {
    final id = session.adminStaffId;
    if (id == null) return null;
    return staffName(_db, id);
  }

  /// Transaksi terbaru untuk daftar riwayat.
  List<PosTransactionRow> recentTransactions({
    int limit = 50,
    int offset = 0,
  }) {
    requireCapability(session, Capability.sell);
    return listPosTransactions(_db, limit: limit, offset: offset);
  }

  /// Jumlah seluruh transaksi untuk paginasi riwayat.
  int transactionCount() {
    requireCapability(session, Capability.sell);
    return countPosTransactions(_db);
  }

  /// Item satu transaksi untuk struk.
  List<PosTransactionItemRow> transactionItems(String transactionId) {
    requireCapability(session, Capability.sell);
    return listPosTransactionItems(_db, transactionId);
  }

  /// Menjalankan penjualan atomik dengan idempotency key [transactionId].
  ///
  /// [paymentMethod] mengikuti domain `postSale`: `cash`, `qris`, `transfer`.
  PostSaleResult checkout({
    required String transactionId,
    required List<PosCheckoutLine> lines,
    required int paidAmount,
    String paymentMethod = 'cash',
    bool rejectIfInsufficientStock = false,
  }) {
    requireCapability(session, Capability.sell);
    final staffId = session.effectiveStaffId;
    if (staffId == null) {
      throw const PosServiceException(
        'Staf yang bertugas tidak ditemukan. Pilih staf lalu coba lagi.',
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
        paymentMethod: paymentMethod,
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

  /// Void transaksi disetujui owner/admin pemegang sesi. PIN diverifikasi
  /// terpisah di UI.
  PostVoidResult voidTransaction({
    required String transactionId,
    required String reason,
  }) {
    final approvedBy = _requireApprover();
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

  /// Memeriksa PIN staf pemegang sesi yang berwenang menyetujui void.
  ///
  /// Kasir boleh meminta void ([Capability.requestVoid]), tetapi PIN yang
  /// diperiksa adalah PIN owner/admin pemegang sesi yang punya
  /// [Capability.approveVoid].
  Future<StaffPinCheck> verifyAdminPin(String pin) {
    final staffId = _requireApprover();
    return pinService.verifyPin(db: _db, staffId: staffId, pin: pin);
  }

  /// ID owner/admin pemegang sesi yang boleh menyetujui void.
  String _requireApprover() {
    requireCapability(session, Capability.requestVoid);
    final approverId = session.adminStaffId;
    requireStaffCapability(session, approverId, Capability.approveVoid);
    return approverId!;
  }
}
