/// Model baca peristiwa karantina yang siap replay (ADR `0006` §5).
library;

/// Satu baris item `staging_event_lines` yang sudah dibaca.
final class StagedLine {
  const StagedLine({
    required this.lineNo,
    required this.conversionFactor,
    required this.qty,
    required this.unitPrice,
    required this.lineTotal,
    this.productId,
    this.tempProductId,
    this.unitId,
    this.tempUnitId,
    this.unitName,
    this.note,
  });

  final int lineNo;
  final int conversionFactor;
  final int qty;
  final int unitPrice;
  final int lineTotal;
  final String? productId;
  final String? tempProductId;
  final String? unitId;
  final String? tempUnitId;
  final String? unitName;
  final String? note;
}

/// Header `staging_events` beserta baris itemnya.
final class StagedEvent {
  const StagedEvent({
    required this.eventId,
    required this.deviceId,
    required this.eventType,
    required this.businessDate,
    required this.createdAt,
    required this.warehouseId,
    required this.lines,
    this.counterpartyWarehouseId,
    this.staffId,
    this.invoiceNumber,
    this.paymentMethod,
    this.totalAmount,
    this.paidAmount,
    this.changeAmount,
    this.totalBayar,
    this.supplierName,
    this.voidRefId,
    this.reason,
    this.status,
    this.replaySeq,
  });

  final String eventId;
  final String deviceId;
  final String eventType;
  final String businessDate;
  final String createdAt;
  final String warehouseId;
  final List<StagedLine> lines;
  final String? counterpartyWarehouseId;
  final String? staffId;
  final String? invoiceNumber;
  final String? paymentMethod;
  final int? totalAmount;
  final int? paidAmount;
  final int? changeAmount;
  final int? totalBayar;
  final String? supplierName;
  final String? voidRefId;
  final String? reason;
  final String? status;
  final int? replaySeq;

  /// Total nota yang benar-benar dibayar untuk seluruh baris (purchase).
  int get notaTotal => totalBayar ?? 0;
}
