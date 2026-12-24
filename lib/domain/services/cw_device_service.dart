/// Facade perangkat `C&W`: identitas pairing, impor undangan, dan sesi staf
/// lokal per berkas temp (ADR `0006` §2/§10).
///
/// `lib/features/` tidak boleh menyentuh `lib/domain/sync/` maupun
/// `lib/core/db/`, jadi layar `C&W` memakai kelas di berkas ini. Semua
/// penulisan tetap dilakukan lapisan domain.
library;

import 'dart:typed_data';

import '../../core/crypto/signing_key_store.dart';
import '../../core/db/temp/temp_database.dart';
import '../../core/errors.dart';
import '../../core/utils/clock.dart';
import '../services/cw_local_staff_service.dart';
import '../services/cw_temp_db_service.dart';
import '../services/domain_errors.dart';
import '../sync/cw_pairing.dart';
import '../sync/sync_errors.dart';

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
      'posarus-undangan-$deviceCode.pair';

  /// Nama berkas balasan yang disarankan saat disimpan pengguna.
  static String responseFileName(String deviceCode) =>
      'posarus-balasan-$deviceCode.pair';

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
