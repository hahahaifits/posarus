/// Pengendali draft formulir stok: satu UUIDv7 per draft + kunci anti
/// double-submit.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import '../../domain/services/domain_errors.dart';
import '../../domain/services/post_adjustment.dart';
import '../../domain/services/post_purchase.dart';
import '../../domain/services/stock_service.dart';

/// Dasar pengendali draft: ID idempoten dipertahankan saat gagal dan diganti
/// setelah sukses atau saat payload berubah.
abstract class StockDraftController extends ChangeNotifier {
  StockDraftController({
    required this.service,
    required this.busyMessage,
    Clock? clock,
    UuidV7Generator? ids,
  }) : _clock = clock ?? Clock() {
    _ids = ids ?? UuidV7Generator(clock: _clock);
    _draftId = _ids.nextId();
  }

  final StockService service;
  final String busyMessage;
  final Clock _clock;
  late final UuidV7Generator _ids;
  late String _draftId;
  bool _busy = false;

  /// Idempotency key draft saat ini.
  String get draftId => _draftId;

  /// True selama penyimpanan berlangsung.
  bool get isBusy => _busy;

  /// Dipanggil UI setiap isian berubah agar retry memakai UUIDv7 baru.
  void markPayloadChanged() {
    if (_busy) return;
    _draftId = _ids.nextId();
    notifyListeners();
  }

  /// Menjalankan aksi tulis dengan kunci tombol selama proses.
  @protected
  Future<T> runDraftAction<T>(T Function(String draftId) action) async {
    if (_busy) {
      throw StockServiceException(busyMessage);
    }
    _busy = true;
    notifyListeners();
    try {
      final result = await Future<T>.sync(() => action(_draftId));
      _draftId = _ids.nextId();
      return result;
    } on IdempotencyConflictException {
      // Payload berubah untuk kunci yang sama: mulai draft baru.
      _draftId = _ids.nextId();
      rethrow;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }
}

/// Pengendali formulir restok (`postPurchase`).
class StockPurchaseController extends StockDraftController {
  StockPurchaseController({required super.service, super.clock, super.ids})
    : super(busyMessage: 'Restok sedang disimpan. Tunggu sebentar.');

  /// Menyimpan restok satu baris; draft id dipertahankan bila gagal.
  Future<PostPurchaseResult> submit({
    required String supplierName,
    required String productId,
    required String productUnitId,
    required String warehouseId,
    required int qty,
    required int totalAmount,
  }) => submitBatch(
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

  /// Menyimpan satu batch restok (satu pemasok, banyak baris).
  Future<PostPurchaseResult> submitBatch({
    required String supplierName,
    required String warehouseId,
    required List<StockPurchaseLineInput> lines,
    String? note,
  }) => runDraftAction(
    (draftId) => service.purchaseBatch(
      purchaseRefId: draftId,
      supplierName: supplierName,
      warehouseId: warehouseId,
      lines: lines,
      note: note,
    ),
  );
}

/// Pengendali formulir koreksi stok (`postAdjustment`).
class StockAdjustmentController extends StockDraftController {
  StockAdjustmentController({required super.service, super.clock, super.ids})
    : super(busyMessage: 'Koreksi stok sedang disimpan. Tunggu sebentar.');

  /// [add] true menambah stok, false mengurangi stok.
  Future<PostAdjustmentResult> submit({
    required String productId,
    required String warehouseId,
    required bool add,
    required int qty,
    required String reason,
    int? unitCost,
  }) {
    if (qty <= 0) {
      throw const StockServiceException('Jumlah koreksi wajib lebih dari 0.');
    }
    return runDraftAction(
      (draftId) => service.adjust(
        adjustmentRefId: draftId,
        productId: productId,
        warehouseId: warehouseId,
        qtyDelta: add ? qty : -qty,
        reason: reason,
        unitCost: add ? unitCost : null,
      ),
    );
  }
}

/// Pengendali formulir transfer antar gudang (`postTransfer`).
class StockTransferController extends StockDraftController {
  StockTransferController({required super.service, super.clock, super.ids})
    : super(busyMessage: 'Transfer sedang disimpan. Tunggu sebentar.');

  Future<StockTransferOutcome> submit({
    required String fromWarehouseId,
    required String toWarehouseId,
    required String productId,
    required String productUnitId,
    required int qty,
  }) => runDraftAction(
    (draftId) => service.transfer(
      transferId: draftId,
      fromWarehouseId: fromWarehouseId,
      toWarehouseId: toWarehouseId,
      productId: productId,
      productUnitId: productUnitId,
      qty: qty,
    ),
  );
}
