/// Pengendali layar Pengaturan: profil toko, struk, keamanan, dan diagnostik.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/utils/clock.dart';
import '../../domain/services/app_bootstrap.dart';
import '../../domain/services/diagnostic_log_service.dart';
import '../../domain/services/receipt_template.dart';
import '../../domain/services/store_settings_service.dart';
import '../../domain/services/staff_pin_service.dart';

class SettingsController extends ChangeNotifier {
  SettingsController({
    required this.session,
    required this.paths,
    StoreSettingsService? service,
    DiagnosticLogService? diagnostics,
    Clock? clock,
    this.appVersion = kAppVersion,
  }) : clock = clock ?? Clock(),
       diagnostics =
           diagnostics ?? DiagnosticLogService(directory: paths.directory),
       service =
           service ??
           StoreSettingsService(
             diagnostics:
                 diagnostics ??
                 DiagnosticLogService(directory: paths.directory),
             clock: clock,
           );

  final AppSession session;
  final AppDataPaths paths;
  final StoreSettingsService service;
  final DiagnosticLogService diagnostics;
  final Clock clock;
  final String appVersion;

  StoreProfile? _profile;
  StaffPinStatus? _pinStatus;
  int _cwSessionMinutes = kCwSessionTimeoutDefaultMinutes;
  bool _busy = false;
  bool _disposed = false;
  String? _error;
  String? _notice;
  String? _exportPath;
  int? _schemaVersion;

  StoreProfile? get profile => _profile;
  StaffPinStatus? get pinStatus => _pinStatus;

  /// Batas sesi perangkat `C&W` (menit) yang dibawa undangan.
  int get cwSessionMinutes => _cwSessionMinutes;
  bool get busy => _busy;
  String? get error => _error;
  String? get notice => _notice;
  String? get exportPath => _exportPath;

  /// Versi skema dibaca sekali saat [load], jadi `build()` tidak menyentuh
  /// `database.userVersion` setiap frame.
  int get schemaVersion => _schemaVersion ?? _profile?.schemaVersion ?? 0;
  String get dataDirectoryPath => paths.directory.path;
  String get backupDirectoryPath => paths.backupDirectoryPath;

  Future<void> load() async {
    try {
      _schemaVersion = session.database.userVersion;
      _profile = await service.readProfile(session: session, paths: paths);
      _schemaVersion = _profile?.schemaVersion ?? _schemaVersion;
      _pinStatus = await service.readAdminPinStatus(session: session);
      _cwSessionMinutes = service.readCwSessionTimeout(session: session);
      _error = null;
    } on SettingsException catch (error) {
      _error = error.message;
    } on Object {
      _error = 'Pengaturan toko tidak dapat dibaca. Coba lagi.';
    }
    _notify();
  }

  /// True bila PIN admin sedang terkunci pada waktu sekarang.
  bool get isPinLocked => _pinStatus?.isLockedAt(clock.nowUtc()) ?? false;

  Future<bool> saveStoreProfile({
    required String storeName,
    required String storeTimezone,
  }) async {
    return _run(() async {
      _profile = await service.updateStoreProfile(
        session: session,
        paths: paths,
        storeName: storeName,
        storeTimezone: storeTimezone,
      );
      _notice = 'Profil toko sudah disimpan.';
    });
  }

  Future<bool> saveReceiptProfile({
    required String storePhone,
    required String receiptFooter,
    String? storeAddress,
    String? storeEmail,
    String? storeLink,
  }) async {
    return _run(() async {
      _profile = await service.updateReceiptProfile(
        session: session,
        paths: paths,
        storePhone: storePhone,
        receiptFooter: receiptFooter,
        storeAddress: storeAddress,
        storeEmail: storeEmail,
        storeLink: storeLink,
      );
      _notice = 'Identitas struk sudah disimpan.';
    });
  }

  Future<bool> saveReceiptStyle(ReceiptTemplate template) async {
    return _run(() async {
      _profile = await service.updateReceiptTemplate(
        session: session,
        paths: paths,
        template: template,
      );
      _notice = 'Kustomisasi struk sudah disimpan.';
    });
  }

  /// Menyimpan batas sesi perangkat `C&W` (menit).
  Future<bool> saveCwSessionTimeout(int minutes) async {
    return _run(() async {
      await service.updateCwSessionTimeout(
        session: session,
        paths: paths,
        minutes: minutes,
      );
      _cwSessionMinutes = service.readCwSessionTimeout(session: session);
      _notice = 'Batas sesi kasir/Gudang sudah disimpan.';
    });
  }

  /// Dipakai dialog ganti kata sandi; durasi KDF dicatat oleh layanan.
  Future<void> changeAdminPassword(
    String oldPassword,
    String newPassword,
  ) async {
    try {
      await service.changeAdminPassword(
        session: session,
        paths: paths,
        schemaVersion: schemaVersion,
        oldPassword: oldPassword,
        newPassword: newPassword,
      );
      _notice = 'Kata sandi admin sudah diganti.';
      _error = null;
      _notify();
    } on SettingsException catch (error) {
      _error = error.message;
      _notify();
      rethrow;
    }
  }

  Future<bool> saveAdminPin(String pin) async {
    return _run(() async {
      await service.setAdminPin(session: session, paths: paths, pin: pin);
      _pinStatus = await service.readAdminPinStatus(session: session);
      _notice = 'PIN admin sudah disimpan.';
    });
  }

  /// Mengganti PIN admin; kata sandi diverifikasi domain sebelum derivasi PIN.
  Future<void> changeAdminPin({
    required String pin,
    required String adminPassword,
    void Function(AdminPinSaveStage stage)? onStage,
  }) async {
    try {
      await service.setAdminPin(
        session: session,
        paths: paths,
        pin: pin,
        adminPassword: adminPassword,
        onStage: onStage,
      );
      _pinStatus = await service.readAdminPinStatus(session: session);
      _notice = 'PIN admin sudah diganti.';
      _error = null;
      _notify();
    } on SettingsException catch (error) {
      _error = error.message;
      _notify();
      rethrow;
    }
  }

  Future<bool> unlockAdminPin() async {
    return _run(() async {
      await service.unlockAdminPin(session: session, paths: paths);
      _pinStatus = await service.readAdminPinStatus(session: session);
      _notice = 'Kunci PIN admin sudah dibuka.';
    });
  }

  Future<bool> exportDiagnostics() async {
    return _run(() async {
      final profile =
          _profile ?? await service.readProfile(session: session, paths: paths);
      _profile = profile;
      final result = await diagnostics.export(
        backupDirectory: paths.backupDirectory,
        schemaVersion: profile.schemaVersion,
        deviceId: profile.deviceId,
        appVersion: appVersion,
      );
      _exportPath = result.path;
      _notice = 'Ekspor diagnostik tersimpan (${result.entryCount} entri log).';
    });
  }

  Future<void> refreshPinStatus() async {
    try {
      _pinStatus = await service.readAdminPinStatus(session: session);
      _error = null;
    } on SettingsException catch (error) {
      _error = error.message;
    }
    _notify();
  }

  Future<bool> _run(Future<void> Function() action) async {
    if (_busy) {
      return false;
    }
    _busy = true;
    _error = null;
    _notice = null;
    _notify();
    try {
      await action();
      return true;
    } on SettingsValidationException catch (error) {
      _error = error.message;
      return false;
    } on SettingsException catch (error) {
      _error = error.message;
      return false;
    } on Object {
      _error = 'Pengaturan gagal disimpan. Coba lagi.';
      return false;
    } finally {
      _busy = false;
      _notify();
    }
  }

  void clearMessages() {
    _error = null;
    _notice = null;
    _notify();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
