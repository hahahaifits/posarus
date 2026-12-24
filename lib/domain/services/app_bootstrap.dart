/// Facade tipis untuk bootstrap toko, sesi database, dan kunci admin.
///
/// `lib/features/` wajib memakai facade ini (atau `domain/backup`/`queries`)
/// dan **tidak boleh** mengimpor `lib/core/db/` secara langsung.
///
/// Facade ini tidak mencetak kata sandi, PIN, recovery key, atau DEK. DEK hanya
/// hidup di memori lewat [AppSession] dan dibersihkan saat [AppSession.lock].
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

// `meta` bukan paket baru: ia dependensi transitif Flutter SDK yang sudah
// ter-resolve di lockfile. Diimpor langsung agar lapisan domain tetap Dart
// murni (tidak mengimpor `package:flutter/*`).
// ignore: depend_on_referenced_packages
import 'package:meta/meta.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../core/crypto/auth_meta.dart';
import '../../core/crypto/device_key_vault.dart';
import '../../core/crypto/kdf.dart';
import '../../core/crypto/pin_service.dart';
import '../../core/crypto/recovery_key.dart';
import '../../core/db/database.dart';
import '../../core/db/migrations/migrator.dart';
import '../../core/utils/clock.dart';
import '../../core/utils/id_gen.dart';
import '../../core/utils/invoice_gen.dart';
import 'diagnostic_log_service.dart';
import 'fast_unlock_offer_store.dart';
import 'flutter_secure_storage_device_key_vault.dart';
import 'receipt_template.dart';
import 'staff_roles.dart';

/// Versi aplikasi yang ditampilkan di Pengaturan dan ditulis ke manifest
/// cadangan/diagnostik. Ubah bersama `version:` di `pubspec.yaml`.
const String kAppVersion = '1.1.1';

/// Nama file metadata kunci.
const String kAuthMetaFileName = 'auth_meta.json';

/// Nama file database terenkripsi.
const String kDatabaseFileName = 'posarus.db';

/// Zona waktu bawaan (WIB).
const String kDefaultStoreTimezone = '+07:00';

/// Nama gudang bawaan.
const String kDefaultWarehouseName = 'Gudang Utama';

/// Kesalahan bootstrap dengan pesan yang aman ditampilkan ke pengguna.
class BootstrapException implements Exception {
  const BootstrapException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Kata sandi/recovery key salah.
class BootstrapAuthException extends BootstrapException {
  const BootstrapAuthException(super.message);
}

/// Prompt biometrik/kunci layar dibatalkan pengguna.
///
/// Bukan kegagalan keamanan: entri vault tidak dihapus dan UI tidak perlu
/// menampilkan galat. Pengguna tetap bisa mengetik kata sandi admin.
class FastUnlockCancelledException extends BootstrapAuthException {
  const FastUnlockCancelledException(super.message);
}

/// Buka Cepat tidak tersedia di perangkat Android ini.
///
/// Pesan sudah ramah dan tidak memuat detail mentah; [unavailableCode] hanya
/// berisi nilai allowlist [DeviceVaultUnavailableCode] agar UI dapat
/// menampilkan baris `Kode: <kode>` bila perlu.
class FastUnlockUnavailableException extends BootstrapAuthException {
  const FastUnlockUnavailableException(super.message, {this.unavailableCode});

  final String? unavailableCode;
}

/// Pesan Indonesia sederhana untuk kode alasan [DeviceVaultUnavailableCode].
///
/// `platform` tetap memakai teks lama ("hanya tersedia di Android"); kode lain
/// (mis. `no_device_lock`, `no_enrollment`, `keystore_invalidated`) memakai
/// penjelasan sesuai penyebab sebenarnya, bukan teks Android-only.
String fastUnlockUnavailableMessage(String? rawCode) {
  final code = DeviceVaultUnavailableCode.normalized(rawCode);
  switch (code) {
    case DeviceVaultUnavailableCode.platform:
      return 'Buka Cepat hanya tersedia di Android. Perangkat ini tetap '
          'memakai kata sandi admin.';
    case DeviceVaultUnavailableCode.noDeviceLock:
      return 'Buka Cepat belum bisa dipakai: perangkat ini belum punya kunci '
          'layar (PIN, pola, atau kata sandi). Masuk dengan kata sandi admin, '
          'lalu pasang kunci layar lebih dulu.';
    case DeviceVaultUnavailableCode.noEnrollment:
      return 'Buka Cepat belum siap: belum ada sidik jari atau wajah yang '
          'terdaftar. Masuk dengan kata sandi admin, lalu daftarkan biometrik '
          'di pengaturan keamanan Android.';
    case DeviceVaultUnavailableCode.permission:
      return 'Izin biometrik ditolak sistem Android, jadi Buka Cepat tidak '
          'bisa dipakai. Masuk dengan kata sandi admin.';
    case DeviceVaultUnavailableCode.pluginMissing:
      return 'Layanan biometrik Android tidak tersedia di perangkat ini. '
          'Masuk dengan kata sandi admin.';
    case DeviceVaultUnavailableCode.noHardware:
      return 'Perangkat ini tidak punya sensor biometrik, jadi Buka Cepat '
          'tidak bisa dipakai. Masuk dengan kata sandi admin.';
    case DeviceVaultUnavailableCode.hwUnavailable:
      return 'Sensor biometrik sedang tidak bisa dipakai. Masuk dengan kata '
          'sandi admin, lalu coba Buka Cepat lagi nanti.';
    case DeviceVaultUnavailableCode.keystoreInvalidated:
      return 'Kunci Buka Cepat sudah tidak berlaku (misalnya setelah sidik '
          'jari baru didaftarkan). Masuk dengan kata sandi admin untuk '
          'menyiapkannya lagi.';
    default:
      return 'Buka Cepat tidak bisa dipakai di perangkat ini. Masuk dengan '
          'kata sandi admin untuk membuka data.';
  }
}

/// Urutan/status setup tidak sesuai.
class BootstrapStateException extends BootstrapException {
  const BootstrapStateException(super.message);
}

/// Data kunci atau database tidak dapat dibaca.
class BootstrapDataException extends BootstrapException {
  const BootstrapDataException(super.message);
}

/// Status eksperimen "Buka Cepat" (slot harian di Keystore perangkat).
final class DeviceVaultStatus {
  const DeviceVaultStatus({
    required this.supported,
    required this.optedIn,
    required this.hasEntry,
    this.entryInvalid = false,
    this.unavailableCode,
  });

  /// Platform ini punya secure storage yang didukung (saat ini Android).
  final bool supported;

  /// Pengguna sudah memilih Buka Cepat secara eksplisit.
  final bool optedIn;

  /// Ada entri DEK tersimpan untuk instalasi ini.
  final bool hasEntry;

  /// Entri vault sudah diketahui rusak/tidak cocok sehingga tidak boleh
  /// ditawarkan pada sesi login ini.
  final bool entryInvalid;

  /// Kode alasan aman (allowlist [DeviceVaultUnavailableCode]) bila
  /// [supported] false; null bila Buka Cepat tersedia.
  ///
  /// Non-rahasia: boleh ditampilkan sebagai baris `Kode: <kode>` agar
  /// penyebab langsung terbaca di perangkat tanpa menebak.
  final String? unavailableCode;

  /// True bila tombol Buka Cepat boleh ditampilkan.
  bool get canFastUnlock => supported && optedIn && hasEntry && !entryInvalid;

  /// Platform tanpa dukungan (Windows/desktop/host tes).
  const DeviceVaultStatus.unavailable({this.unavailableCode})
    : supported = false,
      optedIn = false,
      hasEntry = false,
      entryInvalid = false;
}

/// Hasil satu kali buka cepat lewat vault perangkat.
final class FastUnlockOutcome {
  const FastUnlockOutcome({required this.session, required this.durationMs});

  /// Sesi database yang sudah terbuka tanpa PBKDF2 600k.
  final AppSession session;

  /// Durasi buka (Stopwatch) untuk dibandingkan dengan jalur password.
  final int durationMs;
}

/// Lokasi berkas data toko. Bisa diinjeksi dari tes.
final class AppDataPaths {
  const AppDataPaths({required this.directory});

  /// Folder data toko.
  final Directory directory;

  /// Path `auth_meta.json`.
  String get authMetaPath => _join(directory, kAuthMetaFileName);

  /// Path database terenkripsi.
  String get databasePath => _join(directory, kDatabaseFileName);

  /// Path sidecar WAL.
  String get databaseWalPath => '$databasePath-wal';

  /// Path sidecar SHM.
  String get databaseShmPath => '$databasePath-shm';

  /// Folder cadangan `.enc` bawaan aplikasi.
  Directory get backupDirectory =>
      Directory('${directory.path}${Platform.pathSeparator}backups');

  /// Path folder cadangan `.enc` bawaan aplikasi.
  String get backupDirectoryPath => backupDirectory.path;

  /// Menyiapkan folder data bila belum ada.
  Future<void> ensureDirectory() async {
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
  }
}

String _join(Directory directory, String name) =>
    '${directory.path}${Platform.pathSeparator}$name';

/// Permintaan pembuatan toko baru.
final class SetupRequest {
  const SetupRequest({
    required this.storeName,
    required this.storeTimezone,
    required this.adminPassword,
    this.adminPin,
    this.kdfIterations = kPbkdf2DefaultIterations,
  });

  /// Nama toko/warung.
  final String storeName;

  /// Zona waktu toko (mis. `+07:00`).
  final String storeTimezone;

  /// Kata sandi admin untuk membuka database.
  final String adminPassword;

  /// PIN admin opsional (4-6 digit) untuk otorisasi void di fitur berikutnya.
  final String? adminPin;

  /// Jumlah iterasi KDF; tes boleh memakai nilai kecil.
  final int kdfIterations;
}

/// Hasil setup toko. [session] sudah membuka database dan DEK di memori.
final class SetupResult {
  const SetupResult({
    required this.storeName,
    required this.storeTimezone,
    required this.recoveryKey,
    required this.warehouseId,
    required this.adminStaffId,
    required this.session,
  });

  final String storeName;
  final String storeTimezone;
  final String recoveryKey;
  final String warehouseId;
  final String adminStaffId;
  final AppSession session;
}

/// Sesi aplikasi yang memegang DEK di memori dan koneksi database.
final class AppSession {
  AppSession._(
    this._database,
    this._dek, {
    required this.storeName,
    required this.storeTimezone,
    required this.adminStaffId,
    this.landingStaffId,
    this.receiptTemplate = const ReceiptTemplate(),
    this.receiptIdentity = const StoreReceiptIdentity(),
    this._activeStaffId,
    this._activeStaffName,
    this._activeStaffRole,
  });

  final Database _database;
  final Uint8List _dek;

  /// Nama toko dari `settings`.
  String storeName;

  /// Zona waktu toko dari `settings`.
  String storeTimezone;

  /// ID staf admin (owner/admin) pemegang sesi, bila ada.
  final String? adminStaffId;

  /// Staf yang dipakai untuk langsung masuk ke beranda setelah kata sandi
  /// admin benar: **Admin** diprioritaskan, lalu **Pemilik**.
  ///
  /// Terpisah dari [adminStaffId] (yang memprioritaskan Pemilik untuk jejak
  /// persetujuan) supaya login harian mendarat di beranda Admin.
  final String? landingStaffId;

  /// Template struk dari `settings` (warna aksen, judul, urutan baris).
  ReceiptTemplate receiptTemplate;

  /// Identitas toko untuk struk (alamat, HP, email, tautan, catatan kaki).
  StoreReceiptIdentity receiptIdentity;

  String? _activeStaffId;
  String? _activeStaffName;
  StaffRole? _activeStaffRole;

  bool _open = true;

  /// True bila sesi masih terbuka.
  bool get isOpen => _open;

  /// ID staf yang sedang bertugas, atau `null` bila belum dipilih.
  String? get activeStaffId => _activeStaffId;

  /// Nama staf yang sedang bertugas, atau `null`.
  String? get activeStaffName => _activeStaffName;

  /// Peran staf yang sedang bertugas, atau `null` (deny by default).
  StaffRole? get activeStaffRole => _activeStaffRole;

  /// Aktor penulisan: staf aktif, atau admin pemegang sesi sebagai fallback.
  ///
  /// Fallback hanya untuk jejak audit lama; operasi yang dijaga tetap wajib
  /// memakai [activeStaffRole] lebih dulu.
  String? get effectiveStaffId => _activeStaffId ?? adminStaffId;

  /// Menetapkan staf yang sedang bertugas setelah identitasnya terverifikasi.
  ///
  /// Nama/peran dibaca ulang dari database agar tidak bisa dipalsukan UI.
  /// Staf nonaktif atau token peran tak dikenal ditolak.
  void activateStaff({required String staffId}) {
    if (!_open) {
      throw const BootstrapStateException(
        'Sesi sudah dikunci. Masuk kembali untuk melanjutkan.',
      );
    }
    final rows = _database.select(
      'SELECT name, role, is_active FROM staff_users '
      'WHERE id = ? AND deleted_at IS NULL',
      [staffId],
    );
    if (rows.isEmpty || (rows.first['is_active'] as int) != 1) {
      throw const BootstrapStateException(
        'Staf tidak ditemukan atau sudah dinonaktifkan.',
      );
    }
    final row = rows.first;
    final role = StaffRole.tryParse(row['role'] as String?);
    if (role == null) {
      throw const BootstrapStateException(
        'Peran staf tidak dikenali. Perbarui aplikasi lalu coba lagi.',
      );
    }
    _activeStaffId = staffId;
    _activeStaffName = row['name'] as String;
    _activeStaffRole = role;
  }

  /// Mengosongkan staf aktif (mis. saat kembali ke pemilih staf).
  void clearActiveStaff() {
    _activeStaffId = null;
    _activeStaffName = null;
    _activeStaffRole = null;
  }

  /// Memperbarui profil toko di sesi setelah `settings` disimpan.
  ///
  /// Hanya dipanggil oleh facade domain (bukan UI) agar tampilan langsung ikut
  /// berubah tanpa membuka ulang database.
  void updateStoreProfile({
    required String storeName,
    required String storeTimezone,
  }) {
    this.storeName = storeName;
    this.storeTimezone = storeTimezone;
  }

  /// Memperbarui tampilan struk di sesi setelah `settings` disimpan.
  ///
  /// Hanya dipanggil facade domain, supaya struk berikutnya langsung memakai
  /// warna/judul/urutan baris yang baru tanpa membuka ulang database.
  void updateReceiptSettings({
    ReceiptTemplate? template,
    StoreReceiptIdentity? identity,
  }) {
    if (template != null) {
      receiptTemplate = template;
    }
    if (identity != null) {
      receiptIdentity = identity;
    }
  }

  /// Menjalankan [action] dengan DEK hex selama sesi terbuka.
  ///
  /// DEK tidak keluar dari lapisan domain: UI tidak boleh menerima atau
  /// menyimpan nilai ini. String hex bersifat immutable sehingga tidak dapat
  /// di-zeroize; buffer asli tetap dibersihkan oleh [lock].
  ///
  /// Ditandai `@internal`: hanya lapisan domain yang boleh memanggil; UI wajib
  /// lewat facade seperti `StoreBackupService`.
  ///
  /// `invalid_internal_annotation` diabaikan: seluruh kode proyek berada di
  /// `lib/` (tanpa `lib/src/`), jadi pustaka ini memang bagian API publik paket.
  // ignore: invalid_internal_annotation
  @internal
  T withDekHex<T>(T Function(String dekHex) action) {
    if (!_open) {
      throw const BootstrapStateException(
        'Sesi sudah dikunci. Masuk kembali untuk melanjutkan.',
      );
    }
    return action(_toHex(_dek));
  }

  /// Koneksi database aktif.
  Database get database {
    if (!_open) {
      throw const BootstrapStateException(
        'Sesi sudah dikunci. Masuk kembali untuk melanjutkan.',
      );
    }
    return _database;
  }

  /// Menutup database dan membersihkan DEK dari memori.
  void lock() {
    if (!_open) {
      return;
    }
    try {
      _database.close();
    } finally {
      _dek.fillRange(0, _dek.length, 0);
      clearActiveStaff();
      _open = false;
    }
  }
}

/// Layanan bootstrap toko dan sesi.
class AppBootstrap {
  const AppBootstrap({
    this.diagnostics,
    this.deviceVault,
    this.authMetaService,
  });

  /// Log diagnostik untuk timing KDF login; bila null dibuat dari folder data.
  final DiagnosticLogService? diagnostics;

  /// Vault perangkat yang dapat diinjeksi; null memakai implementasi platform.
  final DeviceKeyVault? deviceVault;

  /// Layanan `auth_meta` yang dapat diinjeksi untuk tes tanpa PBKDF2.
  final AuthMetaService? authMetaService;

  DeviceKeyVault get _vault =>
      deviceVault ?? FlutterSecureStorageDeviceKeyVault();

  AuthMetaService get _authMeta => authMetaService ?? const AuthMetaService();

  /// True bila `auth_meta.json` sudah ada (toko sudah diinisialisasi).
  Future<bool> hasAuthMeta(AppDataPaths paths) =>
      File(paths.authMetaPath).exists();

  /// Membaca status eksperimen "Buka Cepat" tanpa membuka data rahasia.
  Future<DeviceVaultStatus> deviceVaultStatus() async {
    final vault = _vault;
    try {
      final probe = await vault.probe();
      if (!probe.available) {
        return DeviceVaultStatus.unavailable(
          unavailableCode: DeviceVaultUnavailableCode.normalized(
            probe.unavailableCode,
          ),
        );
      }
      final optedIn = await vault.isOptedIn();
      if (!optedIn) {
        // Tanpa opt-in, namespace biometrik tidak boleh disentuh sama sekali:
        // `hasEntry()` menjalankan `initialize()` plugin (termasuk relokasi
        // kunci namespace) yang bisa memunculkan `BiometricPrompt` liar pada
        // alur Lewati/Keluar/Kunci maupun setelah restore.
        return const DeviceVaultStatus(
          supported: true,
          optedIn: false,
          hasEntry: false,
        );
      }
      return DeviceVaultStatus(
        supported: true,
        optedIn: true,
        hasEntry: await vault.hasEntry(),
      );
    } on DeviceVaultUnavailableException catch (error) {
      // Mis. `containsKey` gagal karena kunci Keystore sudah tidak berlaku:
      // kode alasan tetap diteruskan, bukan ditelan jadi "hanya di Android".
      return DeviceVaultStatus.unavailable(
        unavailableCode: DeviceVaultUnavailableCode.normalized(
          error.unavailableCode,
        ),
      );
    } on Object {
      // Vault yang gagal diperiksa dianggap tidak tersedia; alur password tetap.
      return const DeviceVaultStatus.unavailable(
        unavailableCode: DeviceVaultUnavailableCode.unknown,
      );
    }
  }

  /// Menyalakan/mematikan opt-in Buka Cepat secara eksplisit.
  ///
  /// Mematikan opt-in langsung menghapus entri DEK. Menyalakan opt-in belum
  /// menyimpan apa pun sampai login kata sandi admin berikutnya berhasil.
  Future<void> setDeviceVaultEnabled({required bool enabled}) async {
    final vault = _vault;
    try {
      if (!await vault.isSupported()) {
        if (!enabled) {
          return;
        }
        final probe = await vault.probe();
        throw FastUnlockUnavailableException(
          fastUnlockUnavailableMessage(probe.unavailableCode),
          unavailableCode: probe.unavailableCode,
        );
      }
      if (enabled) {
        await vault.setOptedIn(true);
      } else {
        try {
          await vault.setOptedIn(false);
        } finally {
          // Mematikan Buka Cepat wajib menghapus entri DEK lama dari Keystore.
          await vault.clear();
        }
      }
    } on BootstrapException {
      rethrow;
    } on Object {
      throw const BootstrapStateException(
        'Pengaturan Buka Cepat gagal disimpan di perangkat ini. Coba lagi '
        'atau tetap masuk dengan kata sandi admin.',
      );
    }
  }

  /// Menyimpan DEK sesi yang sedang terbuka ke vault bila opt-in aktif.
  ///
  /// Dipakai setelah pengguna menyalakan Buka Cepat dari Pengaturan atau
  /// tawaran, agar tombol biometrik langsung siap pada pembukaan berikutnya.
  Future<void> rememberSessionInDeviceVault({
    required AppDataPaths paths,
    required AppSession session,
  }) async {
    if (!session.isOpen) {
      return;
    }
    await _rememberDekInVault(paths, session._dek);
  }

  /// Mengatur ulang Buka Cepat: mematikan opt-in, menghapus entri Keystore,
  /// dan mengosongkan state tawaran agar alur penawaran bisa dimulai lagi.
  Future<void> resetDeviceVault({required AppDataPaths paths}) async {
    final vault = _vault;
    try {
      if (await vault.isSupported()) {
        try {
          await vault.setOptedIn(false);
        } finally {
          await vault.clear();
        }
      }
    } on Object {
      // Pembersihan tetap dilanjutkan; entri yang gagal dihapus tidak dipakai
      // karena opt-in sudah dimatikan.
    }
    await FastUnlockOfferCoordinator(vault: vault).reset(paths.directory);
  }

  /// Mengambil penawaran Buka Cepat yang layak ditampilkan (maksimal 2x).
  Future<FastUnlockOffer?> takeFastUnlockOffer({
    required AppDataPaths paths,
    required bool atSetup,
  }) async {
    try {
      return await FastUnlockOfferCoordinator(vault: _vault)
          .take(directory: paths.directory, atSetup: atSetup);
    } on Object {
      // Kegagalan memeriksa vault tidak boleh menahan setup/login.
      return null;
    }
  }

  /// Menyimpan pilihan pengguna atas penawaran Buka Cepat.
  ///
  /// Bila diaktifkan dan [session] masih terbuka, DEK sesi langsung disimpan
  /// agar Buka Cepat siap dipakai pada pembukaan berikutnya.
  Future<void> recordFastUnlockOfferChoice({
    required AppDataPaths paths,
    required FastUnlockOffer offer,
    required bool enabled,
    AppSession? session,
  }) async {
    final vault = _vault;
    if (enabled) {
      if (session == null || !session.isOpen) {
        throw const BootstrapStateException(
          'Sesi admin sudah tertutup. Masuk lagi dengan kata sandi admin.',
        );
      }
      // Simpan DEK lebih dulu: prompt biometrik hanya muncul di sini, sekali.
      // Bila pengguna membatalkan prompt, state tawaran belum dicatat sehingga
      // halaman tawaran dapat mencoba lagi atau memilih Lewati.
      await _storeDekOrThrow(paths, session._dek, enableOptIn: true);
    }
    try {
      await FastUnlockOfferCoordinator(vault: vault).recordChoice(
        directory: paths.directory,
        offer: offer,
        enabled: enabled,
      );
    } on Object {
      throw const BootstrapStateException(
        'Pilihan Buka Cepat gagal disimpan. Anda tetap bisa masuk dengan '
        'kata sandi admin.',
      );
    }
  }

  /// Menyalakan/mematikan Buka Cepat dengan konfirmasi kata sandi admin.
  ///
  /// Kata sandi diverifikasi di lapisan domain lewat `unwrapDek` (PBKDF2).
  /// Saat menyalakan, DEK hasil verifikasi langsung disimpan ke vault pada
  /// operasi yang sama lalu buffer sementara di-zero, sehingga login
  /// berikutnya sudah bisa memakai Buka Cepat tanpa satu kali login tambahan.
  /// DEK tidak pernah keluar dari domain.
  Future<void> setFastUnlockWithPassword({
    required AppDataPaths paths,
    required String password,
    required bool enabled,
  }) async {
    if (password.isEmpty) {
      throw const BootstrapAuthException('Isi kata sandi admin dulu.');
    }
    final vault = _vault;
    final meta = await _loadMeta(paths);
    Uint8List dek;
    try {
      dek = await _authMeta.unwrapDek(
        meta: meta,
        slot: kSlotAdmin,
        secret: password,
      );
    } on AuthenticationFailedException {
      throw const BootstrapAuthException(
        'Kata sandi admin salah. Coba lagi dengan hati-hati.',
      );
    } on AuthMetaException {
      throw const BootstrapDataException(
        'Data kunci toko tidak terbaca. Jangan hapus berkas aplikasi.',
      );
    }
    try {
      if (!enabled) {
        try {
          await vault.setOptedIn(false);
        } finally {
          await vault.clear();
        }
        return;
      }
      final probe = await vault.probe();
      if (!probe.available) {
        throw FastUnlockUnavailableException(
          fastUnlockUnavailableMessage(probe.unavailableCode),
          unavailableCode: probe.unavailableCode,
        );
      }
      await _storeDekOrThrow(paths, dek, enableOptIn: true);
    } finally {
      dek.fillRange(0, dek.length, 0);
    }
  }

  /// Menyimpan [dek] ke vault berbiometrik (satu prompt) + opt-in.
  ///
  /// Pembatalan prompt diteruskan sebagai [FastUnlockCancelledException] tanpa
  /// mengubah opt-in/entri lama; kegagalan lain membersihkan entri setengah
  /// jadi lalu menjadi [FastUnlockUnavailableException] /
  /// [BootstrapStateException] yang aman.
  Future<void> _storeDekOrThrow(
    AppDataPaths paths,
    Uint8List dek, {
    required bool enableOptIn,
  }) async {
    final vault = _vault;
    final probe = await vault.probe();
    if (!probe.available) {
      throw FastUnlockUnavailableException(
        fastUnlockUnavailableMessage(probe.unavailableCode),
        unavailableCode: probe.unavailableCode,
      );
    }
    final String binding;
    try {
      binding = await deviceVaultBindingForAuthMeta(paths.authMetaPath);
    } on Object {
      throw const BootstrapDataException(
        'Data kunci toko tidak dapat dibaca. Jangan hapus berkas aplikasi.',
      );
    }
    try {
      await vault.store(binding: binding, dek: dek);
    } on DeviceVaultCancelledException {
      throw const FastUnlockCancelledException(
        'Permintaan biometrik dibatalkan. Buka Cepat belum diaktifkan.',
      );
    } on Object {
      await _clearVaultBestEffort();
      throw const BootstrapStateException(
        'Kunci Buka Cepat gagal disimpan di perangkat ini. Coba lagi atau '
        'tetap pakai kata sandi admin.',
      );
    }
    if (enableOptIn) {
      try {
        await vault.setOptedIn(true);
      } on Object {
        await _clearVaultBestEffort();
        throw const BootstrapStateException(
          'Status Buka Cepat gagal disimpan di perangkat ini. Coba lagi.',
        );
      }
    }
  }

  /// Membuka sesi harian lewat vault perangkat **tanpa** PBKDF2 600k.
  ///
  /// Tidak pernah fallback diam-diam ke SQLite biasa: bila entri rusak,
  /// fingerprint tidak cocok, atau database gagal dibuka, entri vault dihapus
  /// dan pengguna diarahkan kembali ke login kata sandi admin.
  Future<FastUnlockOutcome> unlockWithDeviceVault({
    required AppDataPaths paths,
  }) async {
    final stopwatch = Stopwatch()..start();
    final vault = _vault;
    Uint8List? dek;
    DeviceVaultRecord? record;
    var schemaVersion = currentSchemaVersion;
    try {
      final probe = await vault.probe();
      if (!probe.available) {
        final code = DeviceVaultUnavailableCode.normalized(
          probe.unavailableCode,
        );
        // Alasan selain `platform` berarti perangkat Android ini memang tidak
        // siap (kunci layar/biometrik/Keystore). Entri lama dihapus dan UI
        // menampilkan pesan sesuai penyebab + kode aman, bukan teks
        // "hanya tersedia di Android".
        if (code != DeviceVaultUnavailableCode.platform) {
          await _clearVaultBestEffort();
        }
        throw FastUnlockUnavailableException(
          fastUnlockUnavailableMessage(code),
          unavailableCode: code,
        );
      }
      if (!await vault.isOptedIn()) {
        throw const _DeviceVaultUnavailable(
          'Buka Cepat belum diaktifkan. Masuk dengan kata sandi admin.',
        );
      }
      record = await vault.read();
      if (record == null) {
        throw const _DeviceVaultUnavailable(
          'Buka Cepat belum siap di perangkat ini. Masuk dengan kata sandi '
          'admin untuk menyiapkannya lagi.',
        );
      }
      final binding = await deviceVaultBindingForAuthMeta(paths.authMetaPath);
      if (record.binding != binding) {
        throw const _DeviceVaultUnavailable(
          'Kunci harian tidak cocok dengan data toko ini. Masuk dengan kata '
          'sandi admin.',
        );
      }
      dek = record.dek;
      final session = _openSessionWithDek(paths, dek);
      schemaVersion = session.database.userVersion;
      // Kepemilikan buffer DEK berpindah ke sesi; jangan di-zero di sini.
      dek = null;
      record = null;
      final durationMs = stopwatch.elapsedMilliseconds;
      await _recordVaultTiming(
        paths: paths,
        schemaVersion: schemaVersion,
        durationMs: durationMs,
      );
      return FastUnlockOutcome(session: session, durationMs: durationMs);
    } on DeviceVaultCancelledException {
      // Pengguna menutup/batal prompt biometrik: bukan kerusakan vault.
      await _recordVaultTiming(
        paths: paths,
        schemaVersion: schemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
      );
      throw const FastUnlockCancelledException(
        'Permintaan biometrik dibatalkan. Anda tetap bisa masuk dengan kata '
        'sandi admin atau mencoba lagi.',
      );
    } on FastUnlockUnavailableException {
      await _recordVaultTiming(
        paths: paths,
        schemaVersion: schemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.authFailed,
      );
      rethrow;
    } on _DeviceVaultUnavailable catch (error) {
      await _clearVaultBestEffort();
      await _recordVaultTiming(
        paths: paths,
        schemaVersion: schemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.authFailed,
      );
      throw BootstrapAuthException(error.message);
    } on Object {
      await _clearVaultBestEffort();
      await _recordVaultTiming(
        paths: paths,
        schemaVersion: schemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.authFailed,
      );
      throw const BootstrapAuthException(
        'Buka Cepat tidak bisa dipakai di perangkat ini. Masuk dengan kata '
        'sandi admin untuk membuka data.',
      );
    } finally {
      if (dek != null) {
        dek.fillRange(0, dek.length, 0);
      }
      record?.dispose();
    }
  }

  /// Membuat toko baru: DEK, `auth_meta.json`, database, gudang, settings.
  Future<SetupResult> createStore({
    required AppDataPaths paths,
    required SetupRequest request,
  }) async {
    final storeName = request.storeName.trim();
    if (storeName.isEmpty) {
      throw const BootstrapStateException('Nama toko tidak boleh kosong.');
    }
    if (storeName.length > 80) {
      throw const BootstrapStateException('Nama toko terlalu panjang.');
    }
    if (request.adminPassword.length < 8) {
      throw const BootstrapStateException(
        'Kata sandi admin minimal 8 karakter.',
      );
    }
    if (request.kdfIterations < 1) {
      throw const BootstrapStateException('Jumlah iterasi kunci tidak valid.');
    }
    final adminPin = request.adminPin?.trim();
    if (adminPin != null && adminPin.isNotEmpty) {
      if (!const PinService().isValidPinFormat(adminPin)) {
        throw const BootstrapStateException('PIN admin harus 4-6 angka.');
      }
    }

    final storeTimezone = _canonicalTimezone(request.storeTimezone);
    await paths.ensureDirectory();
    if (await File(paths.authMetaPath).exists()) {
      throw const BootstrapStateException(
        'Toko sudah pernah dibuat. Muat ulang aplikasi.',
      );
    }
    // Setup toko baru: entri Buka Cepat dari instalasi/toko lama tidak boleh
    // dipakai lagi meskipun folder data sempat dikosongkan. Opt-in lama juga
    // wajib dimatikan; bila tertinggal menyala, login kata sandi berikutnya
    // akan menulis ulang DEK ke vault dan memunculkan prompt biometrik tanpa
    // pernah diminta pengguna (bug uji fisik 22 Des 2026).
    await _resetVaultForNewStore(paths);

    PinRecord? adminPinRecord;
    if (adminPin != null && adminPin.isNotEmpty) {
      adminPinRecord = await const PinService().createPin(adminPin);
    }

    final dek = _randomBytes(kDerivedKeyLengthBytes);
    final recoveryKey = generateRecoveryKey();
    final normalizedRecoveryKey = normalizeRecoveryKey(recoveryKey);
    final meta = await _authMeta.create(
      adminPassword: request.adminPassword,
      recoveryKey: normalizedRecoveryKey,
      dek: dek,
      iterations: request.kdfIterations,
    );

    final clock = Clock();
    final ids = UuidV7Generator(clock: clock);
    final now = clock.nowIso8601();
    var savedAuthMeta = false;
    Database? db;
    try {
      final opened = openDb(paths.databasePath, dekHex: _toHex(dek));
      db = opened;
      migrate(opened);
      final seeded = opened.inTransaction(
        () => _seedStore(
          db: opened,
          ids: ids,
          now: now,
          storeName: storeName,
          storeTimezone: storeTimezone,
          adminPinRecord: adminPinRecord,
        ),
      );
      await saveAuthMetaAtomically(paths.authMetaPath, meta);
      savedAuthMeta = true;
      final session = AppSession._(
        db,
        dek,
        storeName: storeName,
        storeTimezone: storeTimezone,
        adminStaffId: seeded.adminStaffId,
        activeStaffId: seeded.adminStaffId,
        activeStaffName: 'Pemilik',
        activeStaffRole: StaffRole.owner,
      );
      return SetupResult(
        storeName: storeName,
        storeTimezone: storeTimezone,
        recoveryKey: recoveryKey,
        warehouseId: seeded.warehouseId,
        adminStaffId: seeded.adminStaffId,
        session: session,
      );
    } catch (error) {
      if (db != null) {
        try {
          db.close();
        } catch (_) {
          // Koneksi mungkin sudah tertutup oleh openDb/migrasi.
        }
      }
      dek.fillRange(0, dek.length, 0);
      if (!savedAuthMeta) {
        await _deleteStoreFiles(paths);
      }
      if (error is BootstrapException) {
        rethrow;
      }
      throw const BootstrapDataException(
        'Toko gagal dibuat. Periksa ruang penyimpanan lalu coba lagi.',
      );
    }
  }

  /// Membuka sesi dengan kata sandi admin.
  ///
  /// Durasi PBKDF2 pada login selalu dicatat sebagai `kdf_pwd_timing` di log
  /// diagnostik allowlist, baik berhasil maupun gagal, agar performa KDF di
  /// perangkat nyata dapat dipantau tanpa membuka data rahasia.
  Future<AppSession> unlockWithPassword({
    required AppDataPaths paths,
    required String password,
  }) async {
    final stopwatch = Stopwatch()..start();
    try {
      final session = await _unlock(
        paths: paths,
        slot: kSlotAdmin,
        secret: password,
        rememberInDeviceVault: true,
      );
      await _recordPasswordTiming(
        paths: paths,
        schemaVersion: session.database.userVersion,
        durationMs: stopwatch.elapsedMilliseconds,
      );
      return session;
    } on BootstrapAuthException {
      await _recordPasswordTiming(
        paths: paths,
        schemaVersion: currentSchemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.authFailed,
      );
      rethrow;
    } on BootstrapDataException {
      await _recordPasswordTiming(
        paths: paths,
        schemaVersion: currentSchemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.ioFailed,
      );
      rethrow;
    } on Object {
      await _recordPasswordTiming(
        paths: paths,
        schemaVersion: currentSchemaVersion,
        durationMs: stopwatch.elapsedMilliseconds,
        errorCode: DiagnosticErrorCode.unknown,
      );
      rethrow;
    }
  }

  /// Membuka sesi dengan recovery key.
  Future<AppSession> unlockWithRecoveryKey({
    required AppDataPaths paths,
    required String recoveryKey,
  }) => _unlock(paths: paths, slot: kSlotRecovery, secret: recoveryKey);

  /// Memverifikasi kata sandi admin tanpa membuka sesi atau mengubah data.
  ///
  /// Dipakai alur yang wajib memastikan kata sandi lebih dulu sebelum melakukan
  /// derivasi PBKDF2 lain (mis. mengganti PIN admin). DEK hasil unwrap hanya
  /// dipakai untuk membuktikan kata sandi lalu langsung di-zero; tidak pernah
  /// dikembalikan ke pemanggil.
  Future<void> verifyAdminPassword({
    required AppDataPaths paths,
    required String password,
  }) async {
    if (password.isEmpty) {
      throw const BootstrapAuthException('Isi kata sandi admin dulu.');
    }
    final meta = await _loadMeta(paths);
    Uint8List dek;
    try {
      dek = await _authMeta.unwrapDek(
        meta: meta,
        slot: kSlotAdmin,
        secret: password,
      );
    } on AuthenticationFailedException {
      throw const BootstrapAuthException(
        'Kata sandi admin salah. Coba lagi dengan hati-hati.',
      );
    } on AuthMetaException {
      throw const BootstrapDataException(
        'Data kunci toko tidak terbaca. Jangan hapus berkas aplikasi.',
      );
    }
    dek.fillRange(0, dek.length, 0);
  }

  /// Mengganti kata sandi admin tanpa mengenkripsi ulang database.
  Future<void> changeAdminPassword({
    required AppDataPaths paths,
    required String oldPassword,
    required String newPassword,
  }) async {
    _validateNewPassword(newPassword);
    final meta = await _loadMeta(paths);
    try {
      final changed = await _authMeta.changePassword(
        meta: meta,
        oldPassword: oldPassword,
        newPassword: newPassword,
      );
      await saveAuthMetaAtomically(paths.authMetaPath, changed);
      // Password berubah -> fingerprint auth_meta berubah. Hapus entri lama agar
      // Buka Cepat tidak pernah memakai kunci yang sudah basi.
      await _clearVaultBestEffort();
    } on AuthenticationFailedException {
      throw const BootstrapAuthException(
        'Kata sandi lama salah. Coba lagi dengan hati-hati.',
      );
    } on AuthMetaException {
      throw const BootstrapDataException(
        'Data kunci toko tidak terbaca. Jangan hapus berkas aplikasi.',
      );
    }
  }

  /// Mengatur ulang kata sandi admin dengan recovery key.
  ///
  /// DEK tetap sama: hanya slot `admin` dan `recovery` dibungkus ulang, database
  /// tidak dienkripsi ulang.
  Future<void> resetAdminPasswordWithRecoveryKey({
    required AppDataPaths paths,
    required String recoveryKey,
    required String newPassword,
  }) async {
    _validateNewPassword(newPassword);
    final normalized = normalizeRecoveryKey(recoveryKey);
    final meta = await _loadMeta(paths);
    final service = _authMeta;
    Uint8List dek;
    try {
      dek = await service.unwrapDek(
        meta: meta,
        slot: kSlotRecovery,
        secret: normalized,
      );
    } on AuthenticationFailedException {
      throw const BootstrapAuthException(
        'Kunci pemulihan salah. Periksa kembali catatan Anda.',
      );
    }
    try {
      final rewrapped = await service.create(
        adminPassword: newPassword,
        recoveryKey: normalized,
        dek: dek,
        iterations: meta.kdfParams.iterations,
      );
      await saveAuthMetaAtomically(paths.authMetaPath, rewrapped);
      // Reset/setup ulang kredensial: entri Buka Cepat lama tidak boleh hidup.
      await _clearVaultBestEffort();
    } on AuthMetaException {
      throw const BootstrapDataException(
        'Data kunci toko tidak terbaca. Jangan hapus berkas aplikasi.',
      );
    } finally {
      dek.fillRange(0, dek.length, 0);
    }
  }

  Future<AppSession> _unlock({
    required AppDataPaths paths,
    required String slot,
    required String secret,
    bool rememberInDeviceVault = false,
  }) async {
    if (secret.isEmpty) {
      throw const BootstrapAuthException(
        'Isi kata sandi atau kunci pemulihan terlebih dahulu.',
      );
    }
    var effectiveSecret = secret;
    if (slot == kSlotRecovery) {
      try {
        effectiveSecret = normalizeRecoveryKey(secret);
      } on RecoveryKeyFormatException {
        throw const BootstrapAuthException(
          'Kunci pemulihan harus 25 karakter, boleh dengan tanda hubung.',
        );
      }
    }
    final meta = await _loadMeta(paths);
    final service = _authMeta;
    Uint8List dek;
    try {
      dek = await service.unwrapDek(
        meta: meta,
        slot: slot,
        secret: effectiveSecret,
      );
    } on AuthenticationFailedException {
      throw BootstrapAuthException(
        slot == kSlotRecovery
            ? 'Kunci pemulihan salah. Periksa kembali catatan Anda.'
            : 'Kata sandi salah. Coba lagi dengan hati-hati.',
      );
    } on AuthMetaException {
      throw const BootstrapDataException(
        'Data kunci toko tidak terbaca. Jangan hapus berkas aplikasi.',
      );
    }

    try {
      final session = _openSessionWithDek(paths, dek);
      if (rememberInDeviceVault && slot == kSlotAdmin) {
        await _rememberDekInVault(paths, dek);
      }
      return session;
    } catch (error) {
      dek.fillRange(0, dek.length, 0);
      if (error is BootstrapException) {
        rethrow;
      }
      throw const BootstrapDataException(
        'Database toko tidak dapat dibuka. Coba lagi atau pulihkan dari backup.',
      );
    }
  }

  /// Membuka DB dengan [dek] yang sudah dipercaya (tanpa PBKDF2) dan
  /// memverifikasi SQLCipher lewat `openDb`.
  AppSession _openSessionWithDek(AppDataPaths paths, Uint8List dek) {
    Database? db;
    try {
      db = openDb(paths.databasePath, dekHex: _toHex(dek));
      migrate(db);
      final storeName = _readSetting(db, 'store_name') ?? 'Toko';
      final storeTimezone =
          _readSetting(db, 'store_timezone') ?? kDefaultStoreTimezone;
      final receiptTemplate = ReceiptTemplate.fromValues(
        accentColor: _readSetting(db, kSettingReceiptAccent),
        title: _readSetting(db, kSettingReceiptTitle),
        headerFields: _readSetting(db, kSettingReceiptHeaderFields),
        metaOrder: _readSetting(db, kSettingReceiptMetaOrder),
        footerFields: _readSetting(db, kSettingReceiptFooterFields),
      );
      final receiptIdentity = StoreReceiptIdentity(
        address: _readSetting(db, 'store_address') ?? '',
        phone: _readSetting(db, 'store_phone') ?? '',
        email: _readSetting(db, 'store_email') ?? '',
        link: _readSetting(db, 'store_link') ?? '',
        footer: _readSetting(db, 'receipt_footer') ?? '',
      );
      final adminStaffId = _readAdminStaffId(db);
      final landingStaffId = _readLandingStaffId(db);
      // Satu staf aktif langsung dipilih otomatis; dua atau lebih dibiarkan
      // null sampai pengguna memilih staf (deny by default).
      final activeStaff = _readSingleActiveStaff(db);
      return AppSession._(
        db,
        dek,
        storeName: storeName,
        storeTimezone: storeTimezone,
        adminStaffId: adminStaffId,
        landingStaffId: landingStaffId,
        receiptTemplate: receiptTemplate,
        receiptIdentity: receiptIdentity,
        activeStaffId: activeStaff?.id,
        activeStaffName: activeStaff?.name,
        activeStaffRole: activeStaff?.role,
      );
    } catch (error) {
      if (db != null) {
        try {
          db.close();
        } catch (_) {
          // Sudah tertutup; pemanggil tetap membersihkan DEK.
        }
      }
      if (error is BootstrapException) {
        rethrow;
      }
      throw const BootstrapDataException(
        'Database toko tidak dapat dibuka. Coba lagi atau pulihkan dari backup.',
      );
    }
  }

  /// Menyimpan/memperbarui DEK di vault perangkat setelah login password admin.
  ///
  /// Kegagalan vault tidak boleh menggagalkan login kata sandi yang sah.
  Future<void> _rememberDekInVault(AppDataPaths paths, Uint8List dek) async {
    final vault = _vault;
    try {
      if (!await vault.isSupported() || !await vault.isOptedIn()) {
        return;
      }
      final binding = await deviceVaultBindingForAuthMeta(paths.authMetaPath);
      // Login kata sandi biasa tidak boleh menulis ulang entri (dan memunculkan
      // prompt) bila entri lama masih terikat ke `auth_meta.json` yang sama.
      // Penulisan hanya perlu saat entri belum ada, fingerprint berbeda (ganti
      // kata sandi/restore/setup baru), atau fingerprint tidak terbaca.
      final hasEntry = await vault.hasEntry();
      if (hasEntry) {
        final storedBinding = await vault.storedBinding();
        if (storedBinding == binding) {
          return;
        }
      }
      await vault.store(binding: binding, dek: dek);
    } on Object catch (error) {
      if (error is DeviceVaultCancelledException) {
        // Prompt dibatalkan: entri lama (bila ada) tetap sah.
        return;
      }
      // Entri setengah jadi tidak boleh dipakai pada percobaan berikutnya.
      await _clearVaultBestEffort();
    }
  }

  /// Membersihkan jejak Buka Cepat saat toko baru dibuat, tanpa prompt.
  ///
  /// Opt-in lama dimatikan lebih dulu (namespace metadata non-biometrik), baru
  /// entri DEK dihapus. `clear()` adapter hanya menyentuh namespace biometrik
  /// bila penanda presence ada, dan `containsKey`/`delete` tidak mendekripsi
  /// nilai, sehingga tahap "Menyiapkan Toko"/PIN tidak pernah memunculkan
  /// `BiometricPrompt`.
  Future<void> _resetVaultForNewStore(AppDataPaths paths) async {
    final vault = _vault;
    try {
      if (await vault.isSupported()) {
        try {
          await vault.setOptedIn(false);
        } finally {
          await vault.clear();
        }
      }
    } on Object {
      // Instalasi baru tanpa vault yang sehat tetap boleh melanjutkan setup.
    }
    try {
      await FastUnlockOfferCoordinator(vault: vault).reset(paths.directory);
    } on Object {
      // State tawaran bukan rahasia dan tidak boleh menahan setup.
    }
  }

  /// Menghapus entri DEK (best effort) tanpa menyentuh status opt-in.
  ///
  /// Adapter memakai opsi biometrik penuh yang sama dengan operasi normal
  /// (plugin menyimpan konfigurasi namespace dari operasi pertama), tetapi
  /// `containsKey`/`delete` tidak mendekripsi nilai sehingga operasi ini tidak
  /// pernah memunculkan prompt biometrik meskipun entri sudah tidak ada.
  Future<void> _clearVaultBestEffort() async {
    try {
      await _vault.clear();
    } on Object {
      // Pembersihan gagal tidak boleh menutupi alur utama (login/password).
    }
  }

  Future<void> _recordVaultTiming({
    required AppDataPaths paths,
    required int schemaVersion,
    required int durationMs,
    DiagnosticErrorCode? errorCode,
  }) async {
    try {
      await (diagnostics ?? DiagnosticLogService(directory: paths.directory))
          .record(
            eventCode: 'vault_unlock_timing',
            schemaVersion: schemaVersion,
            durationMs: durationMs,
            errorCode: errorCode,
          );
    } on Object {
      // Kegagalan log tidak boleh menggagalkan buka cepat.
    }
  }

  Future<void> _recordPasswordTiming({
    required AppDataPaths paths,
    required int schemaVersion,
    required int durationMs,
    DiagnosticErrorCode? errorCode,
  }) async {
    try {
      await (diagnostics ?? DiagnosticLogService(directory: paths.directory))
          .record(
            eventCode: 'kdf_pwd_timing',
            schemaVersion: schemaVersion,
            durationMs: durationMs,
            errorCode: errorCode,
          );
    } on Object {
      // Kegagalan log tidak boleh menggagalkan login.
    }
  }

  Future<AuthMeta> _loadMeta(AppDataPaths paths) async {
    try {
      return await loadAuthMeta(paths.authMetaPath);
    } on AuthMetaException {
      throw const BootstrapDataException(
        'Data kunci toko tidak terbaca. Jangan hapus berkas aplikasi.',
      );
    }
  }

  _SeedResult _seedStore({
    required Database db,
    required UuidV7Generator ids,
    required String now,
    required String storeName,
    required String storeTimezone,
    required PinRecord? adminPinRecord,
  }) {
    final warehouseId = ids.nextId();
    final adminStaffId = ids.nextId();
    db.execute(
      'INSERT INTO warehouses (id, name, is_default, is_active, created_at, '
      'updated_at) VALUES (?, ?, 1, 1, ?, ?)',
      [warehouseId, kDefaultWarehouseName, now, now],
    );
    _writeSetting(db, ids: ids, now: now, key: 'store_name', value: storeName);
    _writeSetting(
      db,
      ids: ids,
      now: now,
      key: 'store_timezone',
      value: storeTimezone,
    );
    _writeSetting(
      db,
      ids: ids,
      now: now,
      key: 'device_code',
      value: _newDeviceCode(ids),
    );
    _writeSetting(db, ids: ids, now: now, key: 'last_invoice_seq', value: '0');

    final pinSalt = adminPinRecord == null
        ? ''
        : base64Encode(adminPinRecord.salt);
    final pinHash = adminPinRecord == null
        ? ''
        : base64Encode(adminPinRecord.hash);
    db.execute(
      'INSERT INTO staff_users (id, name, role, pin_hash, pin_salt, '
      'failed_attempts, locked_until, is_active, created_at, updated_at) '
      "VALUES (?, 'Pemilik', 'owner', ?, ?, 0, NULL, 1, ?, ?)",
      [adminStaffId, pinHash, pinSalt, now, now],
    );
    db.execute(
      'INSERT INTO audit_log (id, event_type, entity_type, entity_id, '
      'actor_id, approved_by, details, created_at) '
      "VALUES (?, 'setup', 'store', ?, ?, NULL, ?, ?)",
      [ids.nextId(), warehouseId, adminStaffId, storeName, now],
    );
    if (adminPinRecord != null) {
      adminPinRecord.hash.fillRange(0, adminPinRecord.hash.length, 0);
    }
    return _SeedResult(warehouseId: warehouseId, adminStaffId: adminStaffId);
  }

  void _writeSetting(
    Database db, {
    required UuidV7Generator ids,
    required String now,
    required String key,
    required String value,
  }) {
    db.execute(
      'INSERT INTO settings (id, "key", value, updated_at) '
      'VALUES (?, ?, ?, ?) '
      'ON CONFLICT("key") DO UPDATE SET value = ?, updated_at = ?',
      [ids.nextId(), key, value, now, value, now],
    );
  }

  String _newDeviceCode(UuidV7Generator ids) =>
      ids.nextId().replaceAll('-', '').substring(0, 4).toUpperCase();

  String? _readSetting(Database db, String key) {
    final rows = db.select('SELECT value FROM settings WHERE "key" = ?', [key]);
    if (rows.isEmpty) {
      return null;
    }
    return rows.first['value'] as String;
  }

  String? _readAdminStaffId(Database db) {
    // Owner diprioritaskan secara deterministik sebelum admin, lalu urutan
    // pembuatan agar hasilnya stabil di semua perangkat.
    final rows = db.select(
      "SELECT id FROM staff_users WHERE role IN ('owner', 'admin') "
      'AND is_active = 1 AND deleted_at IS NULL '
      "ORDER BY CASE role WHEN 'owner' THEN 0 ELSE 1 END, created_at, id "
      'LIMIT 1',
    );
    if (rows.isEmpty) {
      return null;
    }
    return rows.first['id'] as String;
  }

  /// Staf tujuan login otomatis O&A: Admin lebih dulu, lalu Pemilik.
  ///
  /// Dengan begitu login harian membuka beranda Admin, bukan beranda Pemilik
  /// yang memuat ringkasan keuangan.
  String? _readLandingStaffId(Database db) {
    final rows = db.select(
      "SELECT id FROM staff_users WHERE role IN ('admin', 'owner') "
      'AND is_active = 1 AND deleted_at IS NULL '
      "ORDER BY CASE role WHEN 'admin' THEN 0 ELSE 1 END, created_at, id "
      'LIMIT 1',
    );
    if (rows.isEmpty) {
      return null;
    }
    return rows.first['id'] as String;
  }

  /// Staf aktif tunggal untuk auto-aktivasi sesi; `null` bila bukan tepat satu.
  _ActiveStaff? _readSingleActiveStaff(Database db) {
    final rows = db.select(
      'SELECT id, name, role FROM staff_users '
      'WHERE is_active = 1 AND deleted_at IS NULL '
      'ORDER BY created_at, id',
    );
    if (rows.length != 1) {
      return null;
    }
    final row = rows.first;
    final role = StaffRole.tryParse(row['role'] as String?);
    if (role == null) {
      return null;
    }
    return _ActiveStaff(
      id: row['id'] as String,
      name: row['name'] as String,
      role: role,
    );
  }

  void _validateNewPassword(String password) {
    if (password.length < 8) {
      throw const BootstrapStateException(
        'Kata sandi baru minimal 8 karakter.',
      );
    }
  }

  String _canonicalTimezone(String value) {
    final offset = StoreOffset.parse(value);
    final minutes = offset.minutes;
    final sign = minutes < 0 ? '-' : '+';
    final absolute = minutes.abs();
    final hours = (absolute ~/ 60).toString().padLeft(2, '0');
    final remainder = (absolute % 60).toString().padLeft(2, '0');
    return '$sign$hours:$remainder';
  }

  Future<void> _deleteStoreFiles(AppDataPaths paths) async {
    final candidates = <String>[
      paths.databasePath,
      paths.databaseWalPath,
      paths.databaseShmPath,
      '${paths.databasePath}-journal',
      paths.authMetaPath,
      '${paths.authMetaPath}.tmp',
    ];
    for (final path in candidates) {
      try {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {
        // Pembersihan gagal tidak boleh menimpa pesan error utama.
      }
    }
  }
}

final class _SeedResult {
  const _SeedResult({required this.warehouseId, required this.adminStaffId});

  final String warehouseId;
  final String adminStaffId;
}

/// Staf aktif tunggal yang dipilih otomatis saat sesi dibuka.
final class _ActiveStaff {
  const _ActiveStaff({
    required this.id,
    required this.name,
    required this.role,
  });

  final String id;
  final String name;
  final StaffRole role;
}

/// Penanda internal untuk vault belum tersedia/entri tidak cocok.
///
/// Bukan [BootstrapException] agar pesan ramahnya tidak tertukar dengan
/// kegagalan I/O.
final class _DeviceVaultUnavailable implements Exception {
  const _DeviceVaultUnavailable(this.message);

  final String message;
}

Uint8List _randomBytes(int length) {
  final random = Random.secure();
  final bytes = Uint8List(length);
  try {
    for (var index = 0; index < length; index++) {
      bytes[index] = random.nextInt(256);
    }
    return bytes;
  } catch (_) {
    bytes.fillRange(0, bytes.length, 0);
    rethrow;
  }
}

String _toHex(List<int> bytes) =>
    bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
