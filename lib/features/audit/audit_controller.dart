/// Pengendali Menu Audit `O&A`: impor paket perangkat, keputusan admin, dan
/// Tutup Buku (ADR `0006` §3-§6).
///
/// Keputusan hanya disimpan di memori sampai admin menekan Tutup Buku; satu
/// kegagalan audit ulang membuat seluruh batch rollback di lapisan domain.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/crypto/pairing_envelope.dart';
import '../../domain/queries/audit_queries.dart';
import '../../domain/queries/product_queries.dart';
import '../../domain/services/audit_service.dart';
import '../../domain/services/domain_errors.dart';

/// Satu hari kerja + keputusan admin yang sedang disusun.
class AuditController extends ChangeNotifier {
  AuditController({required this.service}) {
    load();
  }

  final AuditService service;

  List<AuditDayRow> _days = const [];
  List<AuditEventRow> _events = const [];
  List<AuditProductProposalRow> _proposals = const [];
  List<AuditDeviceRow> _devices = const [];
  String? _selectedDay;
  String? _error;
  bool _busy = false;
  SyncImportSummary? _lastImport;
  AuditClosingSummary? _lastClosing;
  DeviceInvitationSummary? _lastInvitation;
  DeviceConfirmationSummary? _lastConfirmation;
  DeviceRevocationSummary? _lastRevocation;
  DeviceDeletionSummary? _lastDeletion;
  bool _pairingFileImportBlocked = false;

  final Map<String, AuditProductDecision> _decisions = {};
  final Map<String, String> _rejectedEvents = {};
  final Set<String> _releasedQuarantines = {};

  List<AuditDayRow> get days => _days;
  List<AuditEventRow> get events => _events;
  List<AuditProductProposalRow> get proposals => _proposals;
  List<AuditDeviceRow> get devices => _devices;
  String? get selectedDay => _selectedDay;
  String? get error => _error;
  bool get busy => _busy;
  SyncImportSummary? get lastImport => _lastImport;
  AuditClosingSummary? get lastClosing => _lastClosing;
  DeviceInvitationSummary? get lastInvitation => _lastInvitation;
  DeviceConfirmationSummary? get lastConfirmation => _lastConfirmation;
  DeviceRevocationSummary? get lastRevocation => _lastRevocation;
  DeviceDeletionSummary? get lastDeletion => _lastDeletion;

  /// True bila impor paket terakhir ditolak karena berkas pairing
  /// (`PSRPAIR1`/`PSRPAIR2`), bukan paket transaksi `PSREV01`.
  bool get pairingFileImportBlocked => _pairingFileImportBlocked;

  /// Gudang aktif untuk undangan pairing perangkat baru.
  List<AuditWarehouseRow> warehouses() => service.warehouses();

  AuditDayRow? get selectedDayRow {
    for (final day in _days) {
      if (day.businessDate == _selectedDay) {
        return day;
      }
    }
    return null;
  }

  AuditProductDecision? decisionFor(String proposalId) =>
      _decisions[proposalId];

  String? rejectionReasonFor(String eventId) => _rejectedEvents[eventId];

  bool isQuarantineReleased(String eventId) =>
      _releasedQuarantines.contains(eventId);

  /// True bila seluruh usulan barang sudah punya keputusan.
  bool get allProposalsDecided =>
      _proposals.every((proposal) => _decisions.containsKey(proposal.id));

  /// True bila hari kerja ini masih boleh diproses.
  bool get canClose {
    final day = selectedDayRow;
    if (day == null || _busy) {
      return false;
    }
    if (day.closingStatus == 'applied') {
      return false;
    }
    return allProposalsDecided &&
        (day.staged > 0 || day.quarantined > 0 || day.productProposals > 0);
  }

  /// Memuat ulang hari kerja; hari terbaru dipilih bila belum ada pilihan.
  void load({String? keepDay}) {
    _pairingFileImportBlocked = false;
    try {
      _days = service.days();
      final wanted = keepDay ?? _selectedDay;
      _selectedDay = _days.isEmpty
          ? null
          : _days.any((day) => day.businessDate == wanted)
                ? wanted
                : _days.first.businessDate;
      _error = null;
      _loadDay();
    } on DomainException catch (error) {
      _error = error.message;
    } catch (_) {
      _error = 'Menu Audit tidak dapat dibaca. Coba lagi.';
    }
    notifyListeners();
  }

  /// Memilih satu hari kerja lalu memuat peristiwa + usulannya.
  void selectDay(String businessDate) {
    _selectedDay = businessDate;
    _rejectedEvents.clear();
    _releasedQuarantines.clear();
    _lastClosing = null;
    load(keepDay: businessDate);
  }

  void _loadDay() {
    _devices = service.devices();
    final day = _selectedDay;
    if (day == null) {
      _events = const [];
      _proposals = const [];
      return;
    }
    _events = service.events(day);
    _proposals = service.productProposals(day);
    for (final proposal in _proposals) {
      _decisions.putIfAbsent(
        proposal.id,
        () => AuditProductDecision.confirm(
          name: proposal.name,
          category: proposal.category,
        ),
      );
    }
  }

  /// Produk resmi aktif untuk dialog "Gabungkan".
  List<ProductCatalogRow> officialProducts() => service.officialProducts();

  /// Konfirmasi usulan (nama/kategori boleh dikoreksi admin).
  void confirmProposal(
    String proposalId, {
    required String name,
    String? category,
  }) {
    _decisions[proposalId] = AuditProductDecision.confirm(
      name: name,
      category: category,
    );
    notifyListeners();
  }

  /// Gabungkan usulan ke produk resmi; semua satuan wajib dipetakan.
  void mergeProposal(
    String proposalId, {
    required String officialProductId,
    required Map<String, String> unitAliases,
  }) {
    _decisions[proposalId] = AuditProductDecision.merge(
      officialProductId: officialProductId,
      unitAliases: unitAliases,
    );
    notifyListeners();
  }

  /// Tolak usulan; alasan wajib dan tidak pernah dihapus.
  void rejectProposal(String proposalId, {required String reason}) {
    _decisions[proposalId] = AuditProductDecision.reject(rejectReason: reason);
    notifyListeners();
  }

  /// Tolak satu peristiwa dari batch (baris tetap ada + alasan).
  void rejectEvent(String eventId, {required String reason}) {
    _rejectedEvents[eventId] = reason;
    notifyListeners();
  }

  /// Batalkan penolakan peristiwa sehingga ikut batch lagi.
  void clearEventRejection(String eventId) {
    _rejectedEvents.remove(eventId);
    notifyListeners();
  }

  /// Setujui peristiwa karantina untuk ikut batch.
  void releaseQuarantine(String eventId) {
    _releasedQuarantines.add(eventId);
    notifyListeners();
  }

  /// Kembalikan peristiwa karantina ke luar batch.
  void unreleaseQuarantine(String eventId) {
    _releasedQuarantines.remove(eventId);
    notifyListeners();
  }

  /// Membaca berkas paket dari [path] lalu mengimpornya.
  Future<void> importPacketFile(String path) async {
    if (_busy) {
      return;
    }
    _busy = true;
    _error = null;
    _pairingFileImportBlocked = false;
    notifyListeners();
    try {
      final bytes = await File(path).readAsBytes();
      _lastImport = await service.importPacket(Uint8List.fromList(bytes));
      _days = service.days();
      _selectedDay = _dayWithEvents();
      _loadDay();
    } on PairingFileImportException catch (error) {
      _pairingFileImportBlocked = true;
      _error = error.message;
    } on AuditServiceException catch (error) {
      _error = error.message;
    } on FileSystemException {
      _error = 'Berkas paket tidak dapat dibaca.';
    } catch (_) {
      _error = 'Paket perangkat tidak dapat diimpor.';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Staf aktif Kelola Staf (id + nama) untuk undangan peran [allowedRole].
  List<PairingStaffMember> pairingStaff(String allowedRole) =>
      service.pairingStaff(allowedRole: allowedRole);

  /// Nama staf aktif Kelola Staf untuk pratinjau undangan peran [allowedRole].
  List<String> pairingStaffNames(String allowedRole) => [
    for (final member in pairingStaff(allowedRole)) member.name,
  ];

  /// Batas sesi `C&W` (menit) yang akan dibawa undangan.
  int cwSessionTimeoutMinutes() => service.cwSessionTimeoutMinutes();

  /// Membuat undangan `PSRPAIR1` untuk perangkat baru.
  Future<DeviceInvitationSummary?> createInvitation({
    required String deviceCode,
    required String allowedRole,
    required String warehouseId,
    required String pairingPin,
    String? staffId,
    String? deviceLabel,
  }) async {
    if (_busy) {
      return null;
    }
    _busy = true;
    _error = null;
    _pairingFileImportBlocked = false;
    _lastInvitation = null;
    _lastConfirmation = null;
    notifyListeners();
    try {
      final invitation = await service.createDeviceInvitation(
        deviceCode: deviceCode,
        allowedRole: allowedRole,
        warehouseId: warehouseId,
        pairingPin: pairingPin,
        staffId: staffId,
        deviceLabel: deviceLabel,
      );
      _lastInvitation = invitation;
      _devices = service.devices();
      return invitation;
    } on DomainException catch (error) {
      _error = error.message;
    } catch (_) {
      _error = 'Undangan perangkat tidak dapat dibuat. Coba lagi.';
    } finally {
      _busy = false;
      notifyListeners();
    }
    return null;
  }

  /// Mengekspor ulang undangan perangkat yang belum punya kunci publik.
  Future<DeviceInvitationSummary?> exportInvitation({
    required String deviceId,
    required String pairingPin,
    String? staffId,
  }) async {
    if (_busy) {
      return null;
    }
    _busy = true;
    _error = null;
    _pairingFileImportBlocked = false;
    _lastInvitation = null;
    _lastConfirmation = null;
    notifyListeners();
    try {
      final invitation = await service.exportDeviceInvitation(
        deviceId: deviceId,
        pairingPin: pairingPin,
        staffId: staffId,
      );
      _lastInvitation = invitation;
      _devices = service.devices();
      return invitation;
    } on DomainException catch (error) {
      _error = error.message;
    } catch (_) {
      _error = 'Undangan perangkat tidak dapat diekspor ulang. Coba lagi.';
    } finally {
      _busy = false;
      notifyListeners();
    }
    return null;
  }

  /// Hari kerja `applied` yang bisa dikirim balik ke perangkat [deviceId].
  List<CatalogReturnDaySummary> catalogReturnDays(String deviceId) =>
      service.catalogReturnDays(deviceId);

  /// Menyegel paket katalog balik untuk perangkat dari satu batch `applied`.
  ///
  /// Pengguna menyimpan berkasnya lewat dialog berkas; antrean perangkat baru
  /// dipangkas saat paket ini diterapkan di `C&W`.
  Future<CatalogPacketSummary?> exportCatalogPacket({
    required String closingId,
    required String deviceId,
  }) async {
    if (_busy) {
      return null;
    }
    _busy = true;
    _error = null;
    _pairingFileImportBlocked = false;
    notifyListeners();
    try {
      return await service.exportCatalogPacket(
        closingId: closingId,
        deviceId: deviceId,
      );
    } on DomainException catch (error) {
      _error = error.message;
    } catch (_) {
      _error = 'Paket katalog tidak dapat dibuat. Coba lagi.';
    } finally {
      _busy = false;
      notifyListeners();
    }
    return null;
  }

  /// Menyegel katalog terkini untuk perangkat yang belum punya batch `applied`.
  ///
  /// Dipakai saat perangkat `C&W` baru dipasangkan dan belum bisa menjual
  /// karena katalognya kosong. Tidak memangkas antrean perangkat.
  Future<CatalogPacketSummary?> exportBootstrapCatalogPacket({
    required String deviceId,
  }) async {
    if (_busy) {
      return null;
    }
    _busy = true;
    _error = null;
    _pairingFileImportBlocked = false;
    notifyListeners();
    try {
      return await service.exportBootstrapCatalogPacket(deviceId: deviceId);
    } on DomainException catch (error) {
      _error = error.message;
    } catch (_) {
      _error = 'Katalog terkini tidak dapat dibuat. Coba lagi.';
    } finally {
      _busy = false;
      notifyListeners();
    }
    return null;
  }

  /// Mengimpor berkas balasan `PSRPAIR2` lalu memperbarui daftar perangkat.
  Future<DeviceConfirmationSummary?> importConfirmation(Uint8List bytes) async {
    if (_busy) {
      return null;
    }
    _busy = true;
    _error = null;
    _lastInvitation = null;
    _lastConfirmation = null;
    notifyListeners();
    try {
      final confirmation = await service.importDeviceConfirmation(bytes);
      _lastConfirmation = confirmation;
      _devices = service.devices();
      return confirmation;
    } on DomainException catch (error) {
      _error = error.message;
    } catch (_) {
      _error = 'Balasan perangkat tidak dapat diimpor. Coba lagi.';
    } finally {
      _busy = false;
      notifyListeners();
    }
    return null;
  }

  /// Mencabut perangkat/undangan (`revoked_at`) lalu memuat ulang daftar.
  ///
  /// Berkas pairing tidak disentuh: pencabutan hanya menolak paket berikutnya.
  Future<DeviceRevocationSummary?> revokeDevice(String deviceId) async {
    if (_busy) {
      return null;
    }
    _busy = true;
    _error = null;
    _lastInvitation = null;
    _lastConfirmation = null;
    _lastRevocation = null;
    _lastDeletion = null;
    notifyListeners();
    try {
      final revoked = service.revokeDevice(deviceId);
      _lastRevocation = revoked;
      _devices = service.devices();
      return revoked;
    } on DomainException catch (error) {
      _error = error.message;
    } catch (_) {
      _error = 'Perangkat tidak dapat diputuskan. Coba lagi.';
    } finally {
      _busy = false;
      notifyListeners();
    }
    return null;
  }

  /// Menghapus perangkat dari daftar hidup (setelah dicabut) dan memuat ulang.
  Future<DeviceDeletionSummary?> deleteDevice(String deviceId) async {
    if (_busy) {
      return null;
    }
    _busy = true;
    _error = null;
    _lastInvitation = null;
    _lastConfirmation = null;
    _lastRevocation = null;
    _lastDeletion = null;
    notifyListeners();
    try {
      final deleted = service.deleteDevice(deviceId);
      _lastDeletion = deleted;
      _devices = service.devices();
      return deleted;
    } on DomainException catch (error) {
      _error = error.message;
    } catch (_) {
      _error = 'Perangkat tidak dapat dihapus. Coba lagi.';
    } finally {
      _busy = false;
      notifyListeners();
    }
    return null;
  }

  /// Hari kerja yang memuat peristiwa baru impor (atau tetap hari terpilih).
  String? _dayWithEvents() {
    for (final day in _days) {
      if (day.hasPendingWork) {
        return day.businessDate;
      }
    }
    return _selectedDay;
  }

  /// Menjalankan Tutup Buku untuk hari kerja terpilih.
  Future<void> closeBatch() async {
    final day = _selectedDay;
    if (day == null || _busy) {
      return;
    }
    _busy = true;
    _error = null;
    _lastClosing = null;
    notifyListeners();
    try {
      _lastClosing = service.closeBatch(
        businessDate: day,
        productDecisions: Map<String, AuditProductDecision>.from(_decisions),
        rejectedEvents: Map<String, String>.from(_rejectedEvents),
        releasedQuarantines: _releasedQuarantines.toList(),
      );
      _rejectedEvents.clear();
      _releasedQuarantines.clear();
      _days = service.days();
      _loadDay();
    } on DomainException catch (error) {
      _error = error.message;
    } catch (_) {
      _error = 'Tutup Buku gagal dan seluruh batch dibatalkan. Coba lagi.';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }
}
