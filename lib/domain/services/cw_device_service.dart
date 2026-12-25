/// Facade perangkat `C&W`: identitas pairing, impor undangan, dan sesi staf
/// lokal per berkas temp (ADR `0006` §2/§10).
///
/// `lib/features/` tidak boleh menyentuh `lib/domain/sync/` maupun
/// `lib/core/db/`, jadi layar `C&W` memakai kelas di berkas ini. Semua
/// penulisan tetap dilakukan lapisan domain.
library;

import 'dart:typed_data';

import '../../core/crypto/device_signing.dart';
import '../../core/crypto/hex_codec.dart';
import '../../core/crypto/signing_key_store.dart';
import '../../core/db/temp/temp_database.dart';
import '../../core/errors.dart';
import '../../core/utils/clock.dart';
import '../services/cw_local_staff_service.dart';
import '../services/cw_temp_db_service.dart';
import '../services/domain_errors.dart';
import '../services/export_file_names.dart';
import '../sync/catalog_sync.dart' as catalog_sync;
import '../sync/cw_pairing.dart';
import '../sync/sync_errors.dart';
import '../sync/sync_export.dart';

/// Kesalahan perangkat `C&W` dengan pesan ramah untuk UI.
class CwDeviceServiceException extends DomainException {
  const CwDeviceServiceException(super.message);
}

/// Identitas perangkat setelah pairing (versi UI).
final class CwDeviceSummary {
  const CwDeviceSummary({
    required this.deviceId,
    required this.deviceCode,
    required this.warehouseId,
    required this.allowedRole,
    required this.signPublicKeyHex,
    required this.pairedAt,
  });

  final String deviceId;
  final String deviceCode;
  final String warehouseId;
  final String allowedRole;
  final String signPublicKeyHex;
  final String pairedAt;

  /// True bila berkas temp belum punya identitas perangkat.
  bool get isPaired => signPublicKeyHex.isNotEmpty;
}

/// Hasil pairing satu berkas temp (versi UI).
final class CwPairingSummary {
  const CwPairingSummary({
    required this.device,
    required this.responseBytes,
  });

  final CwDeviceSummary device;

  /// Berkas `PSRPAIR2` siap diantar ke Menu Audit `O&A`.
  final Uint8List responseBytes;
}

/// Satu amplop `PSREV01` siap diantar ke `O&A` (versi UI).
final class CwPendingPacket {
  const CwPendingPacket({
    required this.bytes,
    required this.deviceCode,
    required this.businessDate,
    required this.eventCount,
    required this.laterPendingCount,
    required this.fileName,
  });

  /// Amplop `PSREV01` (magic + header + ciphertext + tanda tangan).
  final Uint8List bytes;

  /// Kode perangkat 4 karakter dari berkas balasan pairing.
  final String deviceCode;

  /// Hari kerja yang disegel (`YYYY-MM-DD`).
  final String businessDate;

  /// Jumlah peristiwa di dalam amplop ini.
  final int eventCount;

  /// Jumlah peristiwa pada hari kerja **setelah** [businessDate].
  ///
  /// Antrean hari yang baru dikirim tetap ada sampai katalog balik `O&A`
  /// diterapkan, jadi angka ini tidak menghitung hari kerja yang sama.
  final int laterPendingCount;

  /// Nama berkas saran; selalu berakhiran [kSyncPacketFileExtension].
  final String fileName;
}

/// Ekstensi berkas paket data `C&W` (`PSREV01`).
///
/// Sengaja `.enc` karena dialog impor `O&A` di Windows hanya menerima `.enc`.
/// Jenis berkas tetap ditentukan header amplop di dalamnya, bukan ekstensi.
const String kSyncPacketFileExtension = '.enc';

/// Paket katalog balik yang sudah diterapkan ke berkas temp (versi UI).
final class CwCatalogSummary {
  const CwCatalogSummary({
    required this.businessDate,
    required this.eventCount,
    required this.catalogVersion,
    required this.productCount,
    required this.purgedEvents,
  });

  /// Hari kerja batch yang dikirim `O&A`.
  final String businessDate;

  /// Jumlah peristiwa di header amplop katalog.
  final int eventCount;

  /// `catalog_version` setelah paket diterapkan.
  final int catalogVersion;

  /// Jumlah produk resmi yang diperbarui/ditambahkan.
  final int productCount;

  /// Jumlah antrean lokal yang dipangkas karena sudah diterima `O&A`.
  final int purgedEvents;
}

/// Layanan perangkat `C&W` untuk berkas temp aktif.
class CwDeviceService {
  CwDeviceService({
    required this.temp,
    required this.signingStore,
    required this.appVersion,
    this.staffService = const CwLocalStaffService(),
    this.clock,
  });

  /// Berkas temp aktif (kasir atau Gudang).
  final CwTempDb temp;

  /// Penyimpanan seed tanda tangan perangkat (Keystore/secure storage).
  final DeviceSigningKeyStore signingStore;

  /// Versi aplikasi yang dicatat di berkas balasan pairing.
  final String appVersion;

  /// Layanan staf lokal; tes boleh memakai varian PIN cepat.
  final CwLocalStaffService staffService;

  /// Jam tetap untuk tes.
  final Clock? clock;

  /// Staf lokal berkas temp (tanpa PIN).
  List<CwLocalStaff> staff() => staffService.listStaff(temp.database);

  /// Kebijakan sesi perangkat (menit).
  CwSessionPolicy sessionPolicy() =>
      staffService.readSessionPolicy(temp.database);

  /// Versi katalog temp yang terakhir diterima dari `O&A`.
  String catalogVersion() =>
      readTemporarySetting(temp.database, 'catalog_version') ?? '0';

  /// True bila undangan pairing membawa kunci publik instalasi `O&A`.
  ///
  /// Tanpa kunci itu paket katalog balik tidak bisa diverifikasi; perangkat
  /// harus dipasangkan ulang dengan undangan dari versi `O&A` baru.
  bool get canImportCatalog =>
      readCwOwnerSignPublicKeyHex(temp.database) != null;

  /// Identitas perangkat; `null` bila berkas temp belum dipasangkan.
  CwDeviceSummary? device() {
    final identity = readCwDeviceIdentity(temp.database);
    if (identity == null) {
      return null;
    }
    return CwDeviceSummary(
      deviceId: identity.deviceId,
      deviceCode: identity.deviceCode,
      warehouseId: identity.warehouseId,
      allowedRole: identity.allowedRole,
      signPublicKeyHex: identity.signPublicKeyHex,
      pairedAt: identity.pairedAt,
    );
  }

  /// Membuang identitas pairing yang kunci tanda tangannya sudah hilang.
  ///
  /// Seed tanda tangan tersimpan sekali per perangkat. Bila seed dihapus (mis.
  /// pemutusan pairing peran lain pada versi lama) berkas temp yang masih
  /// mengaku terpasang akan menandatangani amplop dengan kunci baru dan
  /// ditolak `O&A`. Kembali ke layar pasang lebih jujur; staf dan data lokal
  /// tidak dihapus.
  Future<bool> dropStalePairing() async {
    if (readCwDeviceIdentity(temp.database) == null) {
      return false;
    }
    final seed = await signingStore.readSeedHex();
    if (seed != null) {
      return false;
    }
    clearCwPairingIdentity(temp.database);
    return true;
  }

  /// Nama berkas undangan yang disarankan saat disimpan pengguna.
  static String invitationFileName(String deviceCode) =>
      invitationExportFileName(deviceCode);

  /// Nama berkas balasan yang disarankan saat disimpan pengguna.
  static String responseFileName(String deviceCode) =>
      responseExportFileName(deviceCode);

  /// Nama berkas paket data yang disarankan saat disimpan pengguna.
  static String packetFileName(String deviceCode, String businessDate) =>
      packetExportFileName(deviceCode, businessDate);

  /// Jumlah peristiwa menunggu dikirim (semua hari kerja).
  int pendingCount() =>
      temp.database
              .select('SELECT COUNT(*) AS c FROM pending_events')
              .first['c']
          as int;

  /// Hari kerja paling lama yang masih punya peristiwa menunggu dikirim.
  String? oldestPendingBusinessDate() {
    final rows = temp.database.select(
      'SELECT business_date FROM pending_events '
      'ORDER BY business_date, created_at, event_id LIMIT 1',
    );
    if (rows.isEmpty) {
      return null;
    }
    return rows.first['business_date'] as String;
  }

  /// Menyegel antrean satu hari kerja menjadi amplop `PSREV01`.
  ///
  /// [businessDate] `null` berarti hari kerja tertua yang masih menunggu, supaya
  /// tidak ada hari kerja yang terlewat ketika pengguna baru mengirim
  /// keesokan harinya. Antrean berkas temp **tidak** dipangkas di sini;
  /// pemangkasan terjadi saat katalog balik dari `O&A` diterapkan.
  Future<CwPendingPacket> sealPendingPacket({String? businessDate}) async {
    final identity = readCwDeviceIdentity(temp.database);
    final secretHex = readCwPairingSecretHex(temp.database);
    if (identity == null || secretHex == null) {
      throw const CwDeviceServiceException(
        'Berkas ini belum dipasangkan. Impor undangan dari O&A dulu.',
      );
    }
    final targetDate = businessDate ?? oldestPendingBusinessDate();
    if (targetDate == null) {
      throw const CwDeviceServiceException(
        'Belum ada transaksi yang menunggu dikirim.',
      );
    }
    final DeviceSigningKey key;
    try {
      final loaded = await readDeviceSigningKey(signingStore);
      if (loaded == null) {
        throw const CwDeviceServiceException(
          'Kunci perangkat tidak ada di penyimpanan aman perangkat ini. '
          'Pasangkan ulang lewat undangan O&A.',
        );
      }
      key = loaded;
    } on DeviceSigningStoreException catch (error) {
      throw CwDeviceServiceException(error.message);
    }
    final List<int> pairingSecret;
    try {
      pairingSecret = hexToBytes(secretHex);
    } on FormatException {
      key.destroy();
      throw const CwDeviceServiceException(
        'Kunci pairing perangkat rusak. Pasangkan ulang lewat undangan O&A.',
      );
    }
    try {
      final packet = await sealPendingDevicePacket(
        temp.database,
        deviceKey: key,
        pairingSecret: pairingSecret,
        appVersion: appVersion,
        businessDate: targetDate,
        clock: clock,
      );
      final later =
          temp.database.select(
                'SELECT COUNT(*) AS c FROM pending_events WHERE business_date > ?',
                [packet.businessDate],
              ).first['c']
              as int;
      return CwPendingPacket(
        bytes: packet.bytes,
        deviceCode: packet.deviceCode,
        businessDate: packet.businessDate,
        eventCount: packet.eventCount,
        laterPendingCount: later,
        fileName: packetFileName(packet.deviceCode, packet.businessDate),
      );
    } on SyncException catch (error) {
      throw CwDeviceServiceException(error.message);
    } on CoreException catch (error) {
      throw CwDeviceServiceException(error.message);
    } finally {
      key.destroy();
      pairingSecret.fillRange(0, pairingSecret.length, 0);
    }
  }

  /// Menerapkan paket katalog balik `O&A -> C&W` ke berkas temp.
  ///
  /// Verifikasi tanda tangan memakai kunci publik `O&A` yang dibawa undangan
  /// pairing; amplop dienkripsi dengan `pairing_secret` perangkat ini. Antrean
  /// lokal yang sudah diterima `O&A` dipangkas setelah `sent_events` tercatat.
  Future<CwCatalogSummary> importCatalogPacket(Uint8List envelopeBytes) async {
    final identity = readCwDeviceIdentity(temp.database);
    final secretHex = readCwPairingSecretHex(temp.database);
    final ownerKeyHex = readCwOwnerSignPublicKeyHex(temp.database);
    if (identity == null || secretHex == null) {
      throw const CwDeviceServiceException(
        'Berkas ini belum dipasangkan. Impor undangan dari O&A dulu.',
      );
    }
    if (ownerKeyHex == null) {
      throw const CwDeviceServiceException(
        'Undangan perangkat ini belum memuat kunci tanda tangan O&A. '
        'Pasangkan ulang dengan undangan baru dari Menu Audit O&A.',
      );
    }
    final Uint8List ownerKey;
    final Uint8List pairingSecret;
    try {
      ownerKey = hexToBytes(ownerKeyHex);
      pairingSecret = hexToBytes(secretHex);
    } on FormatException {
      throw const CwDeviceServiceException(
        'Kunci perangkat rusak. Pasangkan ulang lewat undangan O&A.',
      );
    }
    try {
      final applied = await catalog_sync.importCatalogPacket(
        temp.database,
        envelopeBytes,
        ownerSignPublicKey: ownerKey,
        pairingSecret: pairingSecret,
        deviceId: identity.deviceId,
        clock: clock,
      );
      return CwCatalogSummary(
        businessDate: applied.businessDate,
        eventCount: applied.eventCount,
        catalogVersion: applied.catalogVersion,
        productCount: applied.productCount,
        purgedEvents: applied.purgedEvents,
      );
    } on SyncException catch (error) {
      throw CwDeviceServiceException(error.message);
    } on CoreException catch (error) {
      throw CwDeviceServiceException(error.message);
    } finally {
      ownerKey.fillRange(0, ownerKey.length, 0);
      pairingSecret.fillRange(0, pairingSecret.length, 0);
    }
  }

  /// Mengimpor berkas undangan `PSRPAIR1`, menyimpan seed, dan menulis
  /// berkas balasan `PSRPAIR2`.
  ///
  /// Kegagalan bentuk berkas/peran ditolak **sebelum** seed atau pengaturan
  /// lokal ditulis.
  Future<CwPairingSummary> pair(
    Uint8List invitationBytes, {
    required String pairingPin,
  }) async {
    try {
      final result = await pairCwDevice(
        db: temp.database,
        invitationBytes: invitationBytes,
        pairingPin: pairingPin,
        store: signingStore,
        appVersion: appVersion,
        clock: clock,
        pinService: staffService.pinService,
      );
      final identity = result.identity;
      return CwPairingSummary(
        device: CwDeviceSummary(
          deviceId: identity.deviceId,
          deviceCode: identity.deviceCode,
          warehouseId: identity.warehouseId,
          allowedRole: identity.allowedRole,
          signPublicKeyHex: identity.signPublicKeyHex,
          pairedAt: identity.pairedAt,
        ),
        responseBytes: result.responseBytes,
      );
    } on SyncException catch (error) {
      throw CwDeviceServiceException(error.message);
    } on CoreException catch (error) {
      throw CwDeviceServiceException(error.message);
    } on CwLocalStaffException catch (error) {
      throw CwDeviceServiceException(error.message);
    } on CwTempDbException catch (error) {
      throw CwDeviceServiceException(error.message);
    }
  }

  /// Mengekspor ulang berkas balasan `PSRPAIR2`, dijaga PIN pairing.
  Future<Uint8List> exportResponse({required String pairingPin}) async {
    try {
      return await exportCwPairingResponse(
        db: temp.database,
        store: signingStore,
        appVersion: appVersion,
        pairingPin: pairingPin,
        clock: clock,
        pinService: staffService.pinService,
      );
    } on SyncException catch (error) {
      throw CwDeviceServiceException(error.message);
    } on CoreException catch (error) {
      throw CwDeviceServiceException(error.message);
    }
  }

  /// Memverifikasi PIN staf lokal pada berkas temp aktif.
  Future<CwPinCheck> verifyPin({
    required String staffId,
    required String pin,
  }) async {
    try {
      return await staffService.verifyPin(
        db: temp.database,
        staffId: staffId,
        pin: pin,
        nowUtc: clock?.nowUtc(),
      );
    } on CwLocalStaffException catch (error) {
      throw CwDeviceServiceException(error.message);
    }
  }

  /// Menghapus satu staf lokal beserta PIN-nya dari berkas temp ini.
  ///
  /// Tidak menyentuh Kelola Staf `O&A`; staf resmi bisa kembali lewat undangan
  /// berikutnya. Dipakai layar "Sinkronisasi Perangkat" setelah konfirmasi
  /// kredensial perangkat.
  Future<String> deleteStaff({required String staffId}) async {
    try {
      return staffService.deleteStaff(db: temp.database, staffId: staffId);
    } on CwLocalStaffException catch (error) {
      throw CwDeviceServiceException(error.message);
    }
  }

  /// Membuat PIN pribadi staf roster undangan ("buat PIN pribadi").
  Future<void> setPersonalPin({
    required String staffId,
    required String pin,
  }) async {
    try {
      await staffService.setPersonalPin(
        db: temp.database,
        staffId: staffId,
        pin: pin,
        nowUtc: clock?.nowUtc(),
      );
    } on CwLocalStaffException catch (error) {
      throw CwDeviceServiceException(error.message);
    } on DomainValidationException catch (error) {
      throw CwDeviceServiceException(error.message);
    }
  }
}
