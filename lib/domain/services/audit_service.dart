/// Facade Menu Audit `O&A`: impor paket perangkat, keputusan admin, dan
/// Tutup Buku (ADR `0006` §3-§6).
///
/// `lib/features/` tidak boleh menyentuh `lib/domain/sync/` langsung, jadi
/// layar Audit memakai kelas keputusan di berkas ini. Semua keputusan tetap
/// ditulis oleh `lib/domain/sync/batch_closing.dart` dalam satu transaksi.
library;

import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import '../../core/crypto/device_signing.dart';
import '../../core/crypto/pairing_envelope.dart';
import '../../core/crypto/pin_service.dart';
import '../../core/errors.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import '../../core/utils/invoice_gen.dart';
import '../queries/audit_queries.dart';
import '../queries/product_queries.dart';
import '../sync/batch_closing.dart';
import '../sync/catalog_sync.dart';
import '../sync/pairing.dart';
import '../sync/sync_errors.dart';
import '../sync/sync_import.dart';
import 'app_bootstrap.dart';
import 'domain_errors.dart';
import 'export_file_names.dart';
import 'owner_signing_service.dart';
import 'session_guard.dart';
import 'staff_roles.dart';

/// Kesalahan Menu Audit dengan pesan ramah untuk UI.
class AuditServiceException extends DomainException {
  const AuditServiceException(super.message);
}

/// Berkas pairing dipilih di alur sinkron data (`PSREV01`).
///
/// [alreadyRegistered] true bila `device_id` atau staf di undangan sudah
/// terdaftar di DB Utama; UI memakai ini untuk dialog penjelasan.
class PairingFileImportException extends AuditServiceException {
  const PairingFileImportException(
    super.message, {
    required this.alreadyRegistered,
  });

  final bool alreadyRegistered;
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
    required this.staffNames,
    required this.sessionTimeoutMinutes,
    required this.ownerSignPublicKeyHex,
  });

  final String deviceId;
  final String deviceCode;
  final String allowedRole;
  final String warehouseId;
  final String? deviceLabel;
  final String createdAt;

  /// Berkas `PSRPAIR1` siap diantar ke perangkat `C&W`.
  final Uint8List fileBytes;

  /// Nama staf Kelola Staf yang ikut di undangan (tanpa PIN).
  final List<String> staffNames;

  /// Batas sesi `C&W` yang dibawa undangan (menit).
  final int sessionTimeoutMinutes;

  /// Kunci publik Ed25519 instalasi `O&A` yang dibawa undangan.
  final String? ownerSignPublicKeyHex;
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

/// Hasil pencabutan perangkat (versi UI).
final class DeviceRevocationSummary {
  const DeviceRevocationSummary({
    required this.deviceId,
    required this.deviceCode,
    required this.revokedAt,
  });

  final String deviceId;
  final String deviceCode;
  final String revokedAt;
}

/// Facade Menu Audit dan Batch Closing.
/// Ringkasan hapus permanen satu perangkat dari daftar hidup.
final class DeviceDeletionSummary {
  const DeviceDeletionSummary({
    required this.deviceId,
    required this.deviceCode,
    required this.deletedAt,
  });

  final String deviceId;
  final String deviceCode;
  final String deletedAt;
}

/// Satu hari kerja `applied` yang siap dikirim balik ke perangkat (versi UI).
final class CatalogReturnDaySummary {
  const CatalogReturnDaySummary({
    required this.closingId,
    required this.businessDate,
    required this.appliedAt,
    required this.eventCount,
  });

  final String closingId;
  final String businessDate;
  final String appliedAt;

  /// Jumlah peristiwa perangkat itu yang diterapkan di batch ini.
  final int eventCount;
}

/// Paket katalog balik `O&A -> C&W` (versi UI).
final class CatalogPacketSummary {
  const CatalogPacketSummary({
    required this.deviceCode,
    required this.businessDate,
    required this.eventCount,
    required this.fileBytes,
    required this.fileName,
  });

  /// Kode perangkat tujuan.
  final String deviceCode;

  /// Hari kerja batch yang dikirim.
  final String businessDate;

  /// Jumlah peristiwa perangkat itu yang diterima batch ini.
  final int eventCount;

  /// Amplop `PSREV01` bertanda tangan kunci instalasi `O&A`.
  final Uint8List fileBytes;

  /// Nama berkas saran (`.enc`).
  final String fileName;
}

class AuditService {
  AuditService({
    required this.session,
    this.clock,
    this.pinService = const PinService(),
    OwnerSigningService? ownerSigning,
    this.appVersion = kAppVersion,
  }) : ownerSigning = ownerSigning ?? OwnerSigningService();

  final AppSession session;

  /// Clock tetap untuk tes/UI; `null` berarti jam nyata saat impor.
  final Clock? clock;

  /// Pembuat verifier PIN pairing; tes memakai varian cepat.
  final PinService pinService;

  /// Identitas tanda tangan instalasi `O&A` (dapat diinjeksi di tes).
  final OwnerSigningService ownerSigning;

  /// Versi aplikasi yang dicatat di paket katalog balik.
  final String appVersion;

  Database get _db => session.database;

  /// Nama berkas undangan `<kode>-undangan-Posarus.pair`.
  static String invitationFileName(String deviceCode) =>
      invitationExportFileName(deviceCode);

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

  /// Staf aktif Kelola Staf untuk peran perangkat yang akan diundang.
  ///
  /// UI memakainya sebagai pratinjau "staf yang ikut" sebelum undangan dibuat.
  List<PairingStaffMember> pairingStaff({required String allowedRole}) {
    requireCapability(session, Capability.auditBatchClosing);
    try {
      return listPairingStaff(_db, role: allowedRole);
    } on SyncException catch (error) {
      throw AuditServiceException(error.message);
    }
  }

  /// Batas sesi `C&W` (menit) dari Pengaturan, baku 15.
  int cwSessionTimeoutMinutes() {
    requireCapability(session, Capability.auditBatchClosing);
    try {
      return readCwSessionTimeoutMinutes(_db);
    } on SyncException catch (error) {
      throw AuditServiceException(error.message);
    }
  }

  /// Membuat berkas undangan `PSRPAIR1` + baris `paired_devices` baru.
  ///
  /// [pairingPin] adalah PIN sekali pakai untuk mengimpor berkas di perangkat
  /// `C&W`; ia **berbeda** dari PIN pribadi login staf. Berkas biner
  /// dikembalikan agar UI menyimpannya lewat dialog berkas; kunci privat tidak
  /// pernah dibuat atau disimpan di aplikasi `O&A`.
  Future<DeviceInvitationSummary> createDeviceInvitation({
    required String deviceCode,
    required String allowedRole,
    required String warehouseId,
    required String pairingPin,
    String? staffId,
    String? deviceLabel,
  }) async {
    requireCapability(session, Capability.auditBatchClosing);
    final OwnerSigningIdentity owner;
    try {
      owner = await ownerSigning.ensureIdentity();
    } on CoreException catch (error) {
      throw AuditServiceException(error.message);
    }
    try {
      final file = await createPairingInvitation(
        _db,
        deviceCode: deviceCode,
        allowedRole: allowedRole,
        warehouseId: warehouseId,
        pairingPin: pairingPin,
        staffId: staffId,
        deviceLabel: deviceLabel,
        ownerSignPublicKeyHex: owner.publicKeyHex,
        clock: clock,
        pinService: pinService,
      );
      return _summaryFrom(file);
    } on SyncException catch (error) {
      throw AuditServiceException(error.message);
    } on CoreException catch (error) {
      throw AuditServiceException(error.message);
    }
  }

  /// Mengekspor ulang undangan perangkat yang belum memasang kunci publik.
  ///
  /// Daftar staf dibaca ulang dari Kelola Staf dan PIN pairing ditetapkan baru,
  /// sehingga undangan sama dengan staf resmi terbaru.
  Future<DeviceInvitationSummary> exportDeviceInvitation({
    required String deviceId,
    required String pairingPin,
    String? staffId,
  }) async {
    requireCapability(session, Capability.auditBatchClosing);
    final OwnerSigningIdentity owner;
    try {
      owner = await ownerSigning.ensureIdentity();
    } on CoreException catch (error) {
      throw AuditServiceException(error.message);
    }
    try {
      final file = await exportPairingInvitation(
        _db,
        deviceId: deviceId,
        pairingPin: pairingPin,
        staffId: staffId,
        ownerSignPublicKeyHex: owner.publicKeyHex,
        clock: clock,
        pinService: pinService,
      );
      return _summaryFrom(file);
    } on SyncException catch (error) {
      throw AuditServiceException(error.message);
    } on CoreException catch (error) {
      throw AuditServiceException(error.message);
    }
  }

  /// Mencabut perangkat/undangan dari DB Utama (`revoked_at`).
  ///
  /// Baris tetap disimpan sebagai riwayat dan tidak bisa dihidupkan lagi;
  /// pasang ulang memakai kode perangkat baru.
  DeviceRevocationSummary revokeDevice(String deviceId) {
    requireCapability(session, Capability.auditBatchClosing);
    try {
      final result = revokePairingDevice(
        _db,
        deviceId: deviceId,
        clock: clock,
      );
      return DeviceRevocationSummary(
        deviceId: result.deviceId,
        deviceCode: result.deviceCode,
        revokedAt: result.revokedAt,
      );
    } on SyncException catch (error) {
      throw AuditServiceException(error.message);
    } on CoreException catch (error) {
      throw AuditServiceException(error.message);
    }
  }

  /// Menghapus perangkat dari daftar hidup (soft delete, satu arah).
  ///
  /// Hanya untuk perangkat yang sudah dicabut atau undangan yang belum pernah
  /// dipasangkan. Baris tetap disimpan sebagai riwayat paket/audit.
  DeviceDeletionSummary deleteDevice(String deviceId) {
    requireCapability(session, Capability.auditBatchClosing);
    try {
      final result = deletePairingDevice(
        _db,
        deviceId: deviceId,
        clock: clock,
      );
      return DeviceDeletionSummary(
        deviceId: result.deviceId,
        deviceCode: result.deviceCode,
        deletedAt: result.deletedAt,
      );
    } on SyncException catch (error) {
      throw AuditServiceException(error.message);
    } on CoreException catch (error) {
      throw AuditServiceException(error.message);
    }
  }

  /// Hari kerja `applied` yang bisa dikirim balik ke perangkat [deviceId].
  List<CatalogReturnDaySummary> catalogReturnDays(String deviceId) {
    requireCapability(session, Capability.auditBatchClosing);
    try {
      return [
        for (final day in listCatalogReturnDays(_db, deviceId: deviceId))
          CatalogReturnDaySummary(
            closingId: day.closingId,
            businessDate: day.businessDate,
            appliedAt: day.appliedAt,
            eventCount: day.eventCount,
          ),
      ];
    } on SyncException catch (error) {
      throw AuditServiceException(error.message);
    }
  }

  /// Menyegel paket katalog balik bertanda tangan kunci instalasi `O&A`.
  ///
  /// Amplop dienkripsi dengan `pairing_secret` perangkat tujuan (kunci yang
  /// sama seperti paket `C&W -> O&A`), tetapi tanda tangan berasal dari
  /// identitas instalasi `O&A` yang kunci publiknya sudah dibawa undangan.
  Future<CatalogPacketSummary> exportCatalogPacket({
    required String closingId,
    required String deviceId,
  }) async {
    requireCapability(session, Capability.auditBatchClosing);
    final DeviceSigningKey key;
    try {
      key = await ownerSigning.ensureKey();
    } on CoreException catch (error) {
      throw AuditServiceException(error.message);
    }
    try {
      final packet = await sealCatalogPacketForDevice(
        _db,
        closingId: closingId,
        deviceId: deviceId,
        ownerKey: key,
        appVersion: appVersion,
        clock: clock,
      );
      return CatalogPacketSummary(
        deviceCode: packet.deviceCode,
        businessDate: packet.businessDate,
        eventCount: packet.eventCount,
        fileBytes: packet.bytes,
        fileName: catalogExportFileName(packet.deviceCode, packet.businessDate),
      );
    } on SyncException catch (error) {
      throw AuditServiceException(error.message);
    } on CoreException catch (error) {
      throw AuditServiceException(error.message);
    } finally {
      key.destroy();
    }
  }

  /// Menyegel katalog terkini tanpa menunggu Tutup Buku.
  ///
  /// Dipakai perangkat `C&W` yang baru dipasangkan: belum ada peristiwa dari
  /// perangkat itu, jadi [exportCatalogPacket] tidak punya batch untuk dikirim.
  /// Snapshot berisi katalog resmi saat ini dengan `sent_events` kosong sehingga
  /// antrean perangkat tidak berubah. Setelah Tutup Buku berikutnya, paket
  /// katalog hari kerja tetap dikirim lewat [exportCatalogPacket].
  Future<CatalogPacketSummary> exportBootstrapCatalogPacket({
    required String deviceId,
  }) async {
    requireCapability(session, Capability.auditBatchClosing);
    final DeviceSigningKey key;
    try {
      key = await ownerSigning.ensureKey();
    } on CoreException catch (error) {
      throw AuditServiceException(error.message);
    }
    try {
      final packet = await sealBootstrapCatalogPacketForDevice(
        _db,
        deviceId: deviceId,
        ownerKey: key,
        appVersion: appVersion,
        businessDate: _todayBusinessDate(),
        clock: clock,
      );
      return CatalogPacketSummary(
        deviceCode: packet.deviceCode,
        businessDate: packet.businessDate,
        eventCount: packet.eventCount,
        fileBytes: packet.bytes,
        fileName: catalogExportFileName(packet.deviceCode, packet.businessDate),
      );
    } on SyncException catch (error) {
      throw AuditServiceException(error.message);
    } on CoreException catch (error) {
      throw AuditServiceException(error.message);
    } finally {
      key.destroy();
    }
  }

  /// Tanggal kerja hari ini menurut zona waktu toko (`settings.store_timezone`).
  String _todayBusinessDate() {
    final offset = StoreOffset.parse(session.storeTimezone);
    final local = offset.toStoreTime((clock ?? Clock()).nowUtc());
    String two(int value) => value.toString().padLeft(2, '0');
    return '${local.year.toString().padLeft(4, '0')}-${two(local.month)}-'
        '${two(local.day)}';
  }

  DeviceInvitationSummary _summaryFrom(PairingInvitationFile file) {
    final invitation = file.invitation;
    final staffNames = [
      for (final member in invitation.staff) member.name,
    ];
    final timeout = invitation.sessionTimeoutMinutes;
    invitation.pairingSecret.fillRange(0, invitation.pairingSecret.length, 0);
    return DeviceInvitationSummary(
      deviceId: invitation.deviceId,
      deviceCode: invitation.deviceCode,
      allowedRole: invitation.allowedRole,
      warehouseId: invitation.warehouseId,
      deviceLabel: invitation.deviceLabel,
      createdAt: invitation.createdAt,
      fileBytes: file.fileBytes,
      staffNames: staffNames,
      sessionTimeoutMinutes: timeout,
      ownerSignPublicKeyHex: invitation.ownerSignPublicKeyHex,
    );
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
    _rejectPairingFileInSyncImport(envelopeBytes);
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

  /// Menolak berkas pairing yang keliru dipilih di alur sinkron data.
  ///
  /// `PSRPAIR1`/`PSRPAIR2` bukan amplop `PSREV01`. Pesan menyebut perangkat
  /// atau staf yang sudah terdaftar supaya Admin langsung tahu berkas itu
  /// milik perangkat yang sudah dipasangkan dan tidak boleh dipakai untuk sync.
  void _rejectPairingFileInSyncImport(Uint8List bytes) {
    if (bytes.length < kPairingInvitationMagic.length) {
      return;
    }
    final magic = String.fromCharCodes(
      bytes.sublist(0, kPairingInvitationMagic.length),
    );
    if (magic != kPairingInvitationMagic && magic != kPairingResponseMagic) {
      return;
    }
    Map<String, Object?>? body;
    try {
      body = readPairingFileBody(bytes);
    } on CoreException {
      body = null;
    }
    if (body == null) {
      throw const PairingFileImportException(
        'Berkas ini berkas pairing, bukan paket data transaksi. Antar berkas '
        'undangan/balasan lewat alur Perangkat, bukan Sinkronisasi Data.',
        alreadyRegistered: false,
      );
    }
    final deviceId = body['device_id'];
    final deviceCode = body['device_code'];
    final registeredDevices = <Row>[];
    if (deviceId is String && deviceId.isNotEmpty) {
      registeredDevices.addAll(
        _db.select(
          'SELECT device_code FROM paired_devices WHERE id = ?',
          [deviceId],
        ),
      );
    }
    final staffIds = <String>[];
    final staff = body['staff'];
    if (staff is List) {
      for (final item in staff) {
        if (item is Map) {
          final id = item['id'];
          if (id is String && id.isNotEmpty) {
            staffIds.add(id);
          }
        }
      }
    }
    final registeredStaff = <String>[];
    for (final id in staffIds) {
      final rows = _db.select(
        'SELECT name FROM staff_users WHERE id = ?',
        [id],
      );
      if (rows.isNotEmpty) {
        registeredStaff.add(rows.first['name'] as String);
      }
    }
    final registered =
        registeredDevices.isNotEmpty || registeredStaff.isNotEmpty;
    final parts = <String>[];
    if (registeredDevices.isNotEmpty) {
      final code = deviceCode is String && deviceCode.isNotEmpty
          ? deviceCode
          : deviceId;
      parts.add('perangkat $code sudah terdaftar');
    }
    if (registeredStaff.isNotEmpty) {
      parts.add('staf ${registeredStaff.join(', ')} sudah terdaftar');
    }
    final detail = parts.isEmpty ? '' : ' ${parts.join(' dan ')}.';
    throw PairingFileImportException(
      'Berkas ini paket undangan pairing, bukan paket data transaksi.$detail '
      'Undangan hanya diimpor di aplikasi C&W lewat alur Perangkat, bukan '
      'Sinkronisasi Data.',
      alreadyRegistered: registered,
    );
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
