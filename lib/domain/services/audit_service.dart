/// Facade Menu Audit `O&A`: impor paket perangkat, keputusan admin, dan
/// Tutup Buku (ADR `0006` §3-§6).
///
/// `lib/features/` tidak boleh menyentuh `lib/domain/sync/` langsung, jadi
/// layar Audit memakai kelas keputusan di berkas ini. Semua keputusan tetap
/// ditulis oleh `lib/domain/sync/batch_closing.dart` dalam satu transaksi.
library;

import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import '../../core/errors.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import '../queries/audit_queries.dart';
import '../queries/product_queries.dart';
import '../sync/batch_closing.dart';
import '../sync/pairing.dart';
import '../sync/sync_errors.dart';
import '../sync/sync_import.dart';
import 'app_bootstrap.dart';
import 'domain_errors.dart';
import 'session_guard.dart';
import 'staff_roles.dart';

/// Kesalahan Menu Audit dengan pesan ramah untuk UI.
class AuditServiceException extends DomainException {
  const AuditServiceException(super.message);
}

/// Hasil impor satu paket perangkat (versi UI).
final class SyncImportSummary {
  const SyncImportSummary({
    required this.deviceCode,
    required this.deviceId,
    required this.allowedRole,
    required this.eventCount,
    required this.staged,
    required this.quarantined,
    required this.duplicated,
  });

  final String deviceCode;
  final String deviceId;
  final String allowedRole;
  final int eventCount;
  final int staged;
  final int quarantined;
  final int duplicated;

  /// True bila paket tidak menambah baris baru sama sekali.
  bool get isEmpty => staged == 0 && quarantined == 0;
}

/// Keputusan admin atas satu usulan barang baru.
enum AuditProductDecisionKind { confirm, merge, reject }

/// Keputusan admin (versi UI-safe, tanpa impor `domain/sync`).
final class AuditProductDecision {
  const AuditProductDecision.confirm({this.name, this.category})
    : kind = AuditProductDecisionKind.confirm,
      officialProductId = null,
      unitAliases = const {},
      rejectReason = null;

  const AuditProductDecision.merge({
    required this.officialProductId,
    this.unitAliases = const {},
  }) : kind = AuditProductDecisionKind.merge,
       name = null,
       category = null,
       rejectReason = null;

  const AuditProductDecision.reject({required this.rejectReason})
    : kind = AuditProductDecisionKind.reject,
      name = null,
      category = null,
      officialProductId = null,
      unitAliases = const {};

  final AuditProductDecisionKind kind;
  final String? name;
  final String? category;
  final String? officialProductId;

  /// `temp_unit_id` -> `product_units.id` resmi (wajib lengkap untuk merge).
  final Map<String, String> unitAliases;
  final String? rejectReason;

  StagingProductDecision toStagingDecision() => switch (kind) {
    AuditProductDecisionKind.confirm => StagingProductDecision.confirm(
      name: name,
      category: category,
    ),
    AuditProductDecisionKind.merge => StagingProductDecision.merge(
      officialProductId: officialProductId,
      unitAliases: unitAliases,
    ),
    AuditProductDecisionKind.reject => StagingProductDecision.reject(
      rejectReason: rejectReason,
    ),
  };
}

/// Hasil Tutup Buku versi UI.
final class AuditClosingSummary {
  const AuditClosingSummary({
    required this.closingId,
    required this.appliedEvents,
    required this.rejectedEvents,
    required this.quarantinedEvents,
    required this.catalogVersion,
  });

  final String closingId;
  final int appliedEvents;
  final int rejectedEvents;
  final int quarantinedEvents;
  final int catalogVersion;
}

/// Hasil pembuatan undangan pairing (versi UI).
final class DeviceInvitationSummary {
  const DeviceInvitationSummary({
    required this.deviceId,
    required this.deviceCode,
    required this.allowedRole,
    required this.warehouseId,
    required this.deviceLabel,
    required this.createdAt,
    required this.fileBytes,
  });

  final String deviceId;
  final String deviceCode;
  final String allowedRole;
  final String warehouseId;
  final String? deviceLabel;
  final String createdAt;

  /// Berkas `PSRPAIR1` siap diantar ke perangkat `C&W`.
  final Uint8List fileBytes;
}

/// Hasil impor berkas balasan `PSRPAIR2` (versi UI).
final class DeviceConfirmationSummary {
  const DeviceConfirmationSummary({
    required this.deviceId,
    required this.deviceCode,
    required this.allowedRole,
    required this.signPublicKeyHex,
    required this.pairedAt,
    required this.alreadyPaired,
  });

  final String deviceId;
  final String deviceCode;
  final String allowedRole;
  final String signPublicKeyHex;
  final String pairedAt;

  /// True bila berkas yang sama diimpor lebih dari sekali.
  final bool alreadyPaired;
}

/// Facade Menu Audit dan Batch Closing.
class AuditService {
  AuditService({required this.session, this.clock});

  final AppSession session;

  /// Clock tetap untuk tes/UI; `null` berarti jam nyata saat impor.
  final Clock? clock;

  Database get _db => session.database;

  /// Hari kerja terbaru yang punya karantina/batch.
  List<AuditDayRow> days() {
    requireCapability(session, Capability.auditBatchClosing);
    return listAuditDays(_db);
  }

  /// Peristiwa satu hari kerja (termasuk jejak yang sudah diproses).
  List<AuditEventRow> events(String businessDate) {
    requireCapability(session, Capability.auditBatchClosing);
    return listAuditEvents(_db, businessDate: businessDate);
  }

  /// Usulan barang baru yang masih menunggu keputusan.
  List<AuditProductProposalRow> productProposals(String businessDate) {
    requireCapability(session, Capability.auditBatchClosing);
    return listAuditProductProposals(_db, businessDate: businessDate);
  }

  /// Perangkat terpasang untuk menampilkan sumber paket.
  List<AuditDeviceRow> devices() {
    requireCapability(session, Capability.auditBatchClosing);
    return listAuditDevices(_db);
  }

  /// Gudang aktif untuk undangan pairing perangkat baru.
  List<AuditWarehouseRow> warehouses() {
    requireCapability(session, Capability.auditBatchClosing);
    return listActiveWarehouses(_db);
  }

  /// Membuat berkas undangan `PSRPAIR1` + baris `paired_devices` baru.
  ///
  /// Berkasi biner dikembalikan agar UI menyimpannya lewat dialog berkas;
  /// kunci privat tidak pernah dibuat atau disimpan di aplikasi `O&A`.
  DeviceInvitationSummary createDeviceInvitation({
    required String deviceCode,
    required String allowedRole,
    required String warehouseId,
    String? deviceLabel,
  }) {
    requireCapability(session, Capability.auditBatchClosing);
    try {
      final file = createPairingInvitation(
        _db,
        deviceCode: deviceCode,
        allowedRole: allowedRole,
        warehouseId: warehouseId,
        deviceLabel: deviceLabel,
        clock: clock,
      );
      final invitation = file.invitation;
      invitation.pairingSecret.fillRange(0, invitation.pairingSecret.length, 0);
      return DeviceInvitationSummary(
        deviceId: invitation.deviceId,
        deviceCode: invitation.deviceCode,
        allowedRole: invitation.allowedRole,
        warehouseId: invitation.warehouseId,
        deviceLabel: invitation.deviceLabel,
        createdAt: invitation.createdAt,
        fileBytes: file.fileBytes,
      );
    } on SyncException catch (error) {
      throw AuditServiceException(error.message);
    }
  }

  /// Mengimpor berkas balasan `PSRPAIR2` dan menyimpan kunci publik.
  Future<DeviceConfirmationSummary> importDeviceConfirmation(
    Uint8List fileBytes,
  ) async {
    requireCapability(session, Capability.auditBatchClosing);
    try {
      final result = await importPairingConfirmation(
        _db,
        fileBytes,
        clock: clock,
      );
      return DeviceConfirmationSummary(
        deviceId: result.deviceId,
        deviceCode: result.deviceCode,
        allowedRole: result.allowedRole,
        signPublicKeyHex: result.signPublicKeyHex,
        pairedAt: result.pairedAt,
        alreadyPaired: result.alreadyPaired,
      );
    } on SyncException catch (error) {
      throw AuditServiceException(error.message);
    } on CoreException catch (error) {
      throw AuditServiceException(error.message);
    }
  }

  /// Produk resmi aktif untuk pilihan "Gabungkan ke barang resmi".
  List<ProductCatalogRow> officialProducts() {
    requireCapability(session, Capability.auditBatchClosing);
    return listProductCatalog(_db, includeInactive: false);
  }

  /// Mengimpor berkas paket `PSREV01` (bentuk biner hasil seal perangkat).
  Future<SyncImportSummary> importPacket(Uint8List envelopeBytes) async {
    requireCapability(session, Capability.auditBatchClosing);
    try {
      final result = await importSyncEnvelope(
        _db,
        envelopeBytes,
        clock: clock,
      );
      return SyncImportSummary(
        deviceCode: result.deviceCode,
        deviceId: result.deviceId,
        allowedRole: result.allowedRole,
        eventCount: result.eventCount,
        staged: result.staged,
        quarantined: result.quarantined,
        duplicated: result.duplicated,
      );
    } on SyncException catch (error) {
      throw AuditServiceException(error.message);
    } on CoreException catch (error) {
      // Amplop rusak berasal dari `lib/core/crypto/` (magic/header/signature).
      throw AuditServiceException(error.message);
    }
  }

  /// Menjalankan Tutup Buku satu hari kerja, atomik di lapisan sync.
  AuditClosingSummary closeBatch({
    required String businessDate,
    Map<String, AuditProductDecision> productDecisions = const {},
    Map<String, String> rejectedEvents = const {},
    List<String> releasedQuarantines = const [],
  }) {
    requireCapability(session, Capability.auditBatchClosing);
    final approvedBy = session.effectiveStaffId;
    if (approvedBy == null) {
      throw const DomainAuthorizationException(
        'Staf penyetuju tidak ditemukan. Masuk kembali sebagai Pemilik/Admin.',
      );
    }
    final closingId = _closingIdFor(businessDate, approvedBy: approvedBy);
    try {
      final result = runBatchClosing(
        _db,
        BatchClosingRequest(
          closingId: closingId,
          businessDate: businessDate,
          approvedBy: approvedBy,
          productDecisions: {
            for (final entry in productDecisions.entries)
              entry.key: entry.value.toStagingDecision(),
          },
          rejectedEvents: rejectedEvents,
          releasedQuarantines: releasedQuarantines,
        ),
      );
      return AuditClosingSummary(
        closingId: result.closingId,
        appliedEvents: result.appliedEvents,
        rejectedEvents: result.rejectedEvents,
        quarantinedEvents: result.quarantinedEvents,
        catalogVersion: result.catalogVersion,
      );
    } on SyncException catch (error) {
      throw AuditServiceException(error.message);
    }
  }

  /// Batch `open` tanggal kerja ini (dipakai ulang), atau batch baru.
  String _closingIdFor(String businessDate, {required String approvedBy}) {
    final open = _db.select(
      'SELECT id FROM batch_closings WHERE business_date = ? AND status = ? '
      'ORDER BY created_at LIMIT 1',
      [businessDate, 'open'],
    );
    if (open.isNotEmpty) {
      return open.first['id'] as String;
    }
    return UuidV7Generator().nextId();
  }
}
