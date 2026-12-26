/// Layar aplikasi `C&W` (Kasir/Gudang): pilih peran, buka berkas temp,
/// pasangkan perangkat, lalu masuk dengan PIN staf lokal (ADR `0006` §2/§10).
///
/// Layar ini hanya memakai `lib/domain/services/`; berkas temp dan kunci
/// perangkat tidak pernah dibuka langsung dari `lib/core/db/`.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/crypto/sync_envelope.dart' show kSyncMaxEnvelopeBytes;
import '../../domain/services/cw_device_service.dart';
import '../../domain/services/cw_environment.dart';
import '../../domain/services/cw_local_staff_service.dart';
import '../../domain/services/cw_pos_facade.dart';
import '../../domain/services/cw_temp_db_service.dart';
import '../../domain/services/device_credential_guard.dart';
import '../backup/backup_file_picker.dart';
import '../common/pin_dot_field.dart';
import '../pairing/pairing_file_io.dart';
import 'cw_catalog_screen.dart';
import 'cw_pos_screen.dart';
import 'cw_sensitive_dialogs.dart';
import 'cw_warehouse_screen.dart';

/// Pesan penolakan berkas paket katalog yang terlalu besar.
const String kCatalogPacketTooLargeMessage =
    'Ukuran berkas paket katalog melebihi batas 64 MiB. Pilih berkas lain.';

/// Aplikasi `C&W`.
class CwApp extends StatelessWidget {
  const CwApp({
    super.key,
    this.environmentLoader,
    this.opener,
    this.pairingIo,
    this.packetPicker,
    this.deviceServiceFactory,
    this.tempExists,
    this.credentialGuard,
  });

  final Future<CwEnvironment> Function()? environmentLoader;
  final CwTempOpener? opener;
  final PairingFileIo? pairingIo;

  /// Pemilih berkas paket katalog `.enc`; tes boleh memakai tiruan.
  final BackupFilePicker? packetPicker;
  final CwDeviceService Function(CwEnvironment environment, CwTempDb temp)?
  deviceServiceFactory;

  /// Pemeriksa berkas temp untuk membedakan buka vs buat kata sandi baru.
  final bool Function(CwEnvironment environment, String role)? tempExists;

  /// Konfirmasi kunci layar/biometrik Android; tes boleh memakai tiruan.
  final DeviceCredentialGuard? credentialGuard;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Posarus Kasir & Gudang',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF00695C)),
        visualDensity: VisualDensity.adaptivePlatformDensity,
      ),
      home: CwGate(
        environmentLoader: environmentLoader ?? loadDefaultCwEnvironment,
        opener: opener ?? openCwTemp,
        pairingIo: pairingIo,
        packetPicker: packetPicker,
        deviceServiceFactory: deviceServiceFactory,
        tempExists: tempExists,
        credentialGuard: credentialGuard,
      ),
    );
  }
}

enum _CwStage { loading, role, unlock, pairing, login, home, error }

/// Penentu layar `C&W`: peran -> berkas temp -> pairing -> PIN staf lokal.
class CwGate extends StatefulWidget {
  const CwGate({
    super.key,
    required this.environmentLoader,
    required this.opener,
    this.pairingIo,
    this.packetPicker,
    this.deviceServiceFactory,
    this.tempExists,
    this.credentialGuard,
  });

  final Future<CwEnvironment> Function() environmentLoader;
  final CwTempOpener opener;
  final PairingFileIo? pairingIo;

  /// Pemilih berkas paket katalog `.enc`; tes boleh memakai tiruan.
  final BackupFilePicker? packetPicker;
  final CwDeviceService Function(CwEnvironment environment, CwTempDb temp)?
  deviceServiceFactory;

  /// Pemeriksa berkas temp; baku membaca berkas di folder data.
  final bool Function(CwEnvironment environment, String role)? tempExists;

  /// Konfirmasi kunci layar/biometrik Android; tes boleh memakai tiruan.
  final DeviceCredentialGuard? credentialGuard;

  @override
  State<CwGate> createState() => _CwGateState();
}

class _CwGateState extends State<CwGate> {
  _CwStage _stage = _CwStage.loading;
  CwEnvironment? _environment;
  CwTempDb? _temp;
  CwDeviceService? _service;
  late final DeviceCredentialGuard _guard;
  String? _role;
  String? _error;
  String? _notice;
  bool _needsPassword = false;
  bool _isNewFile = false;
  bool _busy = false;
  int _pinErrorTick = 0;
  CwLocalStaff? _staff;
  CwPairingSummary? _paired;
  _CwStage? _pairingReturnStage;

  @override
  void initState() {
    super.initState();
    _guard = widget.credentialGuard ?? SecureStorageDeviceCredentialGuard();
    _loadEnvironment();
  }

  Future<void> _loadEnvironment() async {
    setState(() {
      _stage = _CwStage.loading;
      _error = null;
    });
    try {
      final environment = await widget.environmentLoader();
      final supported = await environment.keyStore.isSupported();
      if (!mounted) {
        return;
      }
      setState(() {
        _environment = environment;
        _needsPassword = !supported;
        _stage = _CwStage.role;
      });
      // Perangkat ini langsung membuka peran terakhir sampai layar masuk staf;
      // tombol kembali di layar buka berkas tetap bisa memilih peran lain
      // (mis. Kasir -> Gudang). Keystore membuka berkas tanpa diminta.
      final lastRole = readLastCwRole(environment.dataDirectory);
      if (lastRole != null && mounted) {
        _chooseRole(lastRole, autoOpen: !_needsPassword);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _stage = _CwStage.error;
        _error = error is CwTempDbException
            ? error.message
            : 'Data perangkat tidak dapat dibuka. Periksa penyimpanan.';
      });
    }
  }

  /// Memilih peran lalu memeriksa apakah berkas peran itu sudah ada.
  ///
  /// Berkas baru meminta "buat kata sandi perangkat" (dua isian) agar kata
  /// sandi perangkat `C&W` tidak tertukar dengan kata sandi database `O&A`.
  void _chooseRole(String role, {bool autoOpen = false}) {
    final environment = _environment;
    var exists = true;
    if (environment != null) {
      unawaited(writeLastCwRole(environment.dataDirectory, role));
      try {
        exists = (widget.tempExists ?? cwTempExists)(environment, role);
      } on Object {
        // Gagal memeriksa berkas: tampilkan jalur buka biasa; galat sebenarnya
        // tetap muncul saat berkas dibuka.
        exists = true;
      }
    }
    setState(() {
      _role = role;
      _error = null;
      _busy = false;
      _isNewFile = !exists;
      _stage = _CwStage.unlock;
    });
    if (autoOpen && exists) {
      unawaited(_openTemp());
    }
  }

  /// Membuka berkas temp peran terpilih.
  ///
  /// [verifyDevice] `true` hanya untuk penekanan tombol oleh pengguna: pindah
  /// peran (Kasir <-> Gudang) wajib membuktikan kehadiran lewat kunci layar/
  /// biometrik perangkat. Buka otomatis peran terakhir saat aplikasi dibuka
  /// tidak boleh memunculkan prompt apa pun.
  Future<void> _openTemp({String? password, bool verifyDevice = false}) async {
    final environment = _environment;
    final role = _role;
    if (environment == null || role == null || _busy) {
      return;
    }
    if (verifyDevice && !await _confirmDeviceCredential()) {
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final temp = await widget.opener(environment, role, password: password);
      if (!mounted) {
        temp.close();
        return;
      }
      final service =
          widget.deviceServiceFactory?.call(environment, temp) ??
          CwDeviceService(
            temp: temp,
            signingStore: environment.signingStore,
            appVersion: environment.appVersion,
          );
      final pairingLost = await service.dropStalePairing();
      final device = service.device();
      setState(() {
        _temp = temp;
        _service = service;
        _staff = null;
        _paired = null;
        _busy = false;
        _stage = device == null ? _CwStage.pairing : _CwStage.login;
        if (pairingLost) {
          _notice =
              'Kunci tanda tangan perangkat tidak ditemukan. Impor undangan '
              'baru dari O&A untuk memasangkan ulang; staf dan data lokal '
              'tidak dihapus.';
        }
      });
    } on CwTempDbException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _needsPassword = true;
        _error = null;
      });
      await _showErrorPopup(
        error.message,
        messageKey: const Key('cw-unlock-error'),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _needsPassword = true;
        _error = null;
      });
      await _showErrorPopup(
        'Kata sandi perangkat salah atau berkas rusak.',
        messageKey: const Key('cw-unlock-error'),
      );
    }
  }

  /// Konfirmasi kunci layar/biometrik sebelum membuka berkas saat pindah peran.
  ///
  /// Windows tidak punya Keystore: kata sandi perangkat di layar buka berkas
  /// sudah menjadi bukti, jadi tidak ada prompt tambahan.
  Future<bool> _confirmDeviceCredential() async {
    try {
      if (!await _guard.isSupported()) {
        return true;
      }
      await _guard.confirm();
      return true;
    } on DeviceCredentialException catch (error) {
      if (mounted) {
        await _showErrorPopup(
          error.message,
          messageKey: const Key('cw-unlock-credential-error'),
        );
      }
      return false;
    } on Object {
      if (mounted) {
        await _showErrorPopup(
          'Verifikasi perangkat gagal. Coba lagi.',
          messageKey: const Key('cw-unlock-credential-error'),
        );
      }
      return false;
    }
  }

  PairingFileIo get _pairingIo => widget.pairingIo ?? PlatformPairingFileIo();

  BackupFilePicker get _catalogPicker =>
      widget.packetPicker ??
      PlatformBackupFilePicker(
        maxBytes: kSyncMaxEnvelopeBytes,
        tooLargeMessage: kCatalogPacketTooLargeMessage,
      );

  /// Menampilkan galat sebagai popup agar tidak terlewat di dasar layar.
  Future<void> _showErrorPopup(
    String message, {
    Key messageKey = const Key('cw-error-message'),
  }) async {
    if (!mounted) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('cw-error-dialog'),
        title: const Text('Belum Berhasil'),
        content: Text(message, key: messageKey),
        actions: [
          FilledButton(
            key: const Key('cw-error-dialog-close'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  Future<void> _pairDevice() async {
    final service = _service;
    if (service == null || _busy) {
      return;
    }
    PickedPairingFile? picked;
    try {
      picked = await _pairingIo.pickPairingFile();
    } on PairingFileIoException catch (error) {
      await _showErrorPopup(
        error.message,
        messageKey: const Key('cw-pair-error'),
      );
      return;
    }
    if (picked == null || !mounted) {
      return;
    }
    final pairingPin = await _askPairingPin(
      title: 'Pairing PIN',
      actionLabel: 'Konfirmasi',
    );
    if (pairingPin == null || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final wasPaired = service.device() != null;
    try {
      final paired = await service.pair(
        picked.bytes,
        pairingPin: pairingPin,
      );
      if (!mounted) {
        return;
      }
      if (wasPaired) {
        // Undangan ulang tidak mengubah kunci perangkat; cukup segarkan
        // roster/batas sesi lalu kembali ke layar asal.
        setState(() {
          _busy = false;
          _error = null;
          _notice =
              'Undangan diimpor. Roster staf dan batas sesi perangkat '
              'diperbarui.';
          _paired = null;
          _pairingReturnStage = null;
          _stage = _CwStage.login;
        });
        return;
      }
      setState(() {
        _paired = paired;
        _busy = false;
        _error = null;
      });
    } on CwDeviceServiceException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = null;
      });
      await _showErrorPopup(
        error.message,
        messageKey: const Key('cw-pair-error'),
      );
    }
  }

  /// Popup Pairing PIN setelah berkas undangan dipilih.
  ///
  /// PIN ditampilkan terbuka agar pengguna bisa memeriksa angka yang diketik.
  Future<String?> _askPairingPin({
    required String title,
    required String actionLabel,
  }) {
    final input = TextEditingController();
    String? error;
    return showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          void submit() {
            final pin = input.text.trim();
            if (!RegExp(r'^[0-9]{4,6}$').hasMatch(pin)) {
              setDialogState(() => error = 'PIN pairing harus 4-6 angka.');
              return;
            }
            Navigator.of(context).pop(pin);
          }

          return AlertDialog(
            title: Text(title),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('cw-pair-pin'),
                  controller: input,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  decoration: const InputDecoration(
                    labelText: 'PIN pairing dari Admin (4-6 angka)',
                  ),
                  onSubmitted: (_) => submit(),
                ),
                Text(
                  'PIN ditampilkan terbuka. PIN pairing hanya untuk '
                  'impor/ekspor berkas, bukan PIN pribadi staf.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    error!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                key: const Key('cw-pair-cancel'),
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Batal'),
              ),
              FilledButton(
                key: const Key('cw-pair-confirm'),
                onPressed: submit,
                child: Text(actionLabel),
              ),
            ],
          );
        },
      ),
    ).whenComplete(input.dispose);
  }

  /// Membuka layar undangan dari login/beranda tanpa menutup berkas temp.
  ///
  /// Dipakai juga saat perangkat sudah dipasangkan untuk menerima undangan
  /// baru (roster staf/batas sesi) pada identitas perangkat yang sama.
  void _openPairing({required _CwStage returnStage}) {
    setState(() {
      _pairingReturnStage = returnStage;
      _stage = _CwStage.pairing;
      _paired = null;
      _error = null;
      _notice = null;
    });
  }

  /// Kembali dari layar undangan ke layar asal; berkas temp tetap terbuka.
  void _closePairing() {
    final target =
        _pairingReturnStage ??
        (_service?.device() == null ? _CwStage.role : _CwStage.login);
    setState(() {
      _pairingReturnStage = null;
      _paired = null;
      _error = null;
      _notice = null;
      _stage = target;
    });
  }

  /// Menyimpan ulang berkas balasan pairing dari identitas tersimpan.
  Future<void> _exportExistingResponse() async {
    final service = _service;
    if (service == null || _busy) {
      return;
    }
    final pairingPin = await _askPairingPin(
      title: 'Ekspor ulang berkas balasan',
      actionLabel: 'Ekspor',
    );
    if (pairingPin == null || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final bytes = await service.exportResponse(pairingPin: pairingPin);
      final device = service.device();
      if (!mounted || device == null) {
        return;
      }
      final path = await _pairingIo.savePairingFile(
        suggestedName: CwDeviceService.responseFileName(device.deviceCode),
        bytes: Uint8List.fromList(bytes),
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _notice = path == null
            ? null
            : 'Berkas balasan ${device.deviceCode} tersimpan: $path';
      });
    } on CwDeviceServiceException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = null;
      });
      await _showErrorPopup(
        error.message,
        messageKey: const Key('cw-pair-error'),
      );
    } on PairingFileIoException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = null;
      });
      await _showErrorPopup(
        error.message,
        messageKey: const Key('cw-pair-error'),
      );
    }
  }

  Future<void> _savePairingResponse() async {
    final paired = _paired;
    if (paired == null) {
      return;
    }
    String? path;
    try {
      path = await _pairingIo.savePairingFile(
        suggestedName: CwDeviceService.responseFileName(
          paired.device.deviceCode,
        ),
        bytes: Uint8List.fromList(paired.responseBytes),
      );
    } on PairingFileIoException catch (error) {
      await _showErrorPopup(
        error.message,
        messageKey: const Key('cw-pair-error'),
      );
      return;
    }
    if (path == null || !mounted) {
      return;
    }
    setState(() {
      _error = null;
      _notice = 'Berkas balasan ${paired.device.deviceCode} tersimpan: $path';
      _paired = null;
      _pairingReturnStage = null;
      _stage = _CwStage.login;
    });
  }

  /// Menyegel antrean berkas temp menjadi amplop `PSREV01` lalu menyimpannya.
  ///
  /// Hari kerja yang disegel adalah yang tertua masih menunggu dikirim, supaya
  /// tidak ada hari kerja yang terlewat. Berkas diantar manual ke `O&A`
  /// (Menu Audit -> Impor paket data).
  Future<void> _exportPacket() async {
    final service = _service;
    if (service == null || _busy) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    final CwPendingPacket packet;
    try {
      packet = await service.sealPendingPacket();
    } on CwDeviceServiceException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = null;
      });
      await _showErrorPopup(
        error.message,
        messageKey: const Key('cw-packet-error'),
      );
      return;
    }
    String? path;
    try {
      path = await _pairingIo.savePairingFile(
        suggestedName: packet.fileName,
        bytes: packet.bytes,
        extension: kSyncPacketFileExtension,
      );
    } on PairingFileIoException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = null;
      });
      await _showErrorPopup(
        error.message,
        messageKey: const Key('cw-packet-error'),
      );
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _busy = false;
      _notice = path == null ? null : _packetNotice(packet, path);
    });
  }

  /// Pesan ringkas setelah paket data tersimpan.
  String _packetNotice(CwPendingPacket packet, String path) {
    final later = packet.laterPendingCount;
    final tail = later > 0
        ? ' Masih ada $later transaksi pada hari kerja setelahnya; kirim lagi '
              'untuk hari itu.'
        : '';
    return 'Paket data ${packet.deviceCode} ${packet.businessDate} '
        '(${packet.eventCount} transaksi) tersimpan: $path$tail';
  }

  /// Mengimpor paket katalog balik `O&A -> C&W` dari berkas `.enc`.
  ///
  /// Berkas sementara pemilih berkas wajib dihapus pada semua jalur keluar.
  Future<void> _importCatalog() async {
    final service = _service;
    if (service == null || _busy) {
      return;
    }
    StagedBackupFile? staged;
    try {
      staged = await _catalogPicker.pickBackupFile();
    } on BackupFilePickerException catch (error) {
      if (mounted) {
        await _showErrorPopup(
          error.message,
          messageKey: const Key('cw-catalog-error'),
        );
      }
      return;
    }
    if (staged == null) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final bytes = await File(staged.path).readAsBytes();
      final applied = await service.importCatalogPacket(
        Uint8List.fromList(bytes),
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = null;
        _notice =
            'Katalog ${applied.businessDate} diterapkan '
            '(v${applied.catalogVersion}): ${applied.productCount} produk, '
            '${applied.purgedEvents} antrean dipangkas.';
      });
    } on CwDeviceServiceException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = null;
      });
      await _showErrorPopup(
        error.message,
        messageKey: const Key('cw-catalog-error'),
      );
    } on FileSystemException {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = null;
      });
      await _showErrorPopup(
        'Berkas paket katalog tidak dapat dibaca.',
        messageKey: const Key('cw-catalog-error'),
      );
    } finally {
      await staged.delete();
    }
  }

  Future<void> _login(String staffId, String pin) async {
    final service = _service;
    if (service == null || _busy) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    String? failure;
    try {
      final check = await service.verifyPin(staffId: staffId, pin: pin);
      final staff = service
          .staff()
          .where((row) => row.id == staffId)
          .firstOrNull;
      if (!mounted) {
        return;
      }
      if (check.outcome == CwPinOutcome.verified) {
        setState(() {
          _busy = false;
          _staff = staff;
          _stage = _CwStage.home;
          _error = null;
        });
        return;
      }
      failure = switch (check.outcome) {
        CwPinOutcome.verified => null,
        CwPinOutcome.locked =>
          'PIN terkunci. Coba lagi setelah '
              '${check.lockedUntil ?? 'beberapa menit'}.',
        CwPinOutcome.roleViolation =>
          'Petugas ini bukan untuk peran berkas aktif.',
        CwPinOutcome.notConfigured => 'PIN petugas belum diatur di sini.',
        CwPinOutcome.rejected =>
          'PIN salah. Percobaan ke-${check.failedAttempts}.',
      };
    } on CwDeviceServiceException catch (error) {
      failure = error.message;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _busy = false;
      _error = null;
      _pinErrorTick++;
    });
    if (failure != null) {
      await _showErrorPopup(failure, messageKey: const Key('cw-login-error'));
    }
  }

  Future<void> _createPersonalPin({
    required String staffId,
    required String pin,
  }) async {
    final service = _service;
    if (service == null || _busy) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await service.setPersonalPin(staffId: staffId, pin: pin);
      if (!mounted) {
        return;
      }
      final name =
          service.staff().where((row) => row.id == staffId).firstOrNull?.name ??
          'Petugas';
      setState(() {
        _busy = false;
        _error = null;
        _notice = 'PIN pribadi $name dibuat. Masuk dengan PIN itu.';
      });
    } on CwDeviceServiceException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = null;
      });
      await _showErrorPopup(
        error.message,
        messageKey: const Key('cw-login-error'),
      );
    }
  }

  /// Menghapus satu petugas lokal setelah konfirmasi kredensial perangkat.
  ///
  /// Kelola Staf `O&A` tidak berubah; undangan berikutnya bisa membawa petugas
  /// itu kembali dengan PIN baru.
  Future<void> _deleteLocalStaff(CwLocalStaff staff) async {
    final service = _service;
    final environment = _environment;
    final role = _role;
    if (service == null || environment == null || role == null || _busy) {
      return;
    }
    if (_staff?.id == staff.id) {
      await _showErrorPopup(
        'Keluar dari sesi ${staff.name} dulu sebelum dihapus.',
        messageKey: const Key('cw-pair-error'),
      );
      return;
    }
    final useCredential = await _guard.isSupported();
    if (!mounted) {
      return;
    }
    final confirmed = await showCwDeleteStaffDialog(
      context,
      staffName: staff.name,
      useDeviceCredential: useCredential,
      guard: _guard,
      verifyPassword: (password) => verifyCwDevicePassword(
        dataDirectory: environment.dataDirectory,
        role: role,
        password: password,
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final name = await service.deleteStaff(staffId: staff.id);
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _notice = 'Petugas $name dihapus dari perangkat ini.';
      });
    } on CwDeviceServiceException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = null;
      });
      await _showErrorPopup(
        error.message,
        messageKey: const Key('cw-pair-error'),
      );
    }
  }

  /// Memutuskan pairing: hapus identitas perangkat + berkas temp `C&W`.
  ///
  /// Wajib konfirmasi kredensial perangkat; transaksi yang belum dikirim ikut
  /// hilang (sesuai peringatan di dialog).
  Future<void> _forgetPairing() async {
    final service = _service;
    final environment = _environment;
    final role = _role;
    if (service == null || environment == null || role == null || _busy) {
      return;
    }
    final device = service.device();
    final useCredential = await _guard.isSupported();
    if (!mounted) {
      return;
    }
    final confirmed = await showCwForgetPairingDialog(
      context,
      deviceCode: device?.deviceCode ?? '-',
      roleLabel: _roleLabel(role),
      remainingRoleLabels: _otherPairedRoleLabels(environment, role),
      useDeviceCredential: useCredential,
      guard: _guard,
      verifyPassword: (password) => verifyCwDevicePassword(
        dataDirectory: environment.dataDirectory,
        role: role,
        password: password,
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      service.temp.close();
      _temp = null;
      _service = null;
      final summary = await forgetCwPairing(environment, role: role);
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _staff = null;
        _paired = null;
        _pairingReturnStage = null;
        _isNewFile = false;
        _stage = _CwStage.pairing;
        _notice = summary.seedCleared
            ? 'Perangkat diputuskan. Berkas data C&W di perangkat ini dihapus; '
                  'impor undangan baru dari O&A untuk memasangkan lagi.'
            : 'Peran ${_roleLabel(summary.role)} diputuskan dan berkasnya '
                  'dihapus. Kunci perangkat tetap disimpan karena peran '
                  '${summary.remainingRoles.map(_roleLabel).join(' dan ')} '
                  'masih terpasang di sini.';
      });
    } on CwTempDbException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = null;
      });
      await _showErrorPopup(
        error.message,
        messageKey: const Key('cw-pair-error'),
      );
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = null;
      });
      await _showErrorPopup(
        'Perangkat tidak dapat diputuskan. Coba lagi.',
        messageKey: const Key('cw-pair-error'),
      );
    }
  }

  void _switchStaff() {
    setState(() {
      _staff = null;
      _error = null;
      _notice = null;
      _stage = _CwStage.login;
    });
  }

  /// Membuka layar POS Kasir atau Gudang di atas beranda.
  Future<void> _openPos() async {
    final temp = _temp;
    final staff = _staff;
    if (temp == null || staff == null || _busy) {
      return;
    }
    final role = _role ?? 'cashier';
    final facade = CwPosFacade(temp: temp);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => role == 'warehouse'
            ? CwWarehouseScreen(
                facade: facade,
                staffId: staff.id,
                staffName: staff.name,
              )
            : CwPosScreen(
                facade: facade,
                staffId: staff.id,
                staffName: staff.name,
              ),
      ),
    );
    if (!mounted) {
      return;
    }
    setState(() {});
  }

  /// Membuka layar Katalog (tersedia untuk peran Kasir maupun Gudang).
  Future<void> _openCatalog() async {
    final temp = _temp;
    if (temp == null || _busy) {
      return;
    }
    final role = _role ?? 'cashier';
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            CwCatalogScreen(facade: CwPosFacade(temp: temp), role: role),
      ),
    );
    if (!mounted) {
      return;
    }
    setState(() {});
  }

  void _lock() {
    _temp?.close();
    setState(() {
      _temp = null;
      _service = null;
      _staff = null;
      _paired = null;
      _role = null;
      _isNewFile = false;
      _error = null;
      _notice = null;
      _pairingReturnStage = null;
      _stage = _CwStage.role;
    });
  }

  @override
  Widget build(BuildContext context) {
    switch (_stage) {
      case _CwStage.loading:
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      case _CwStage.role:
        return _RoleScreen(
          needsPassword: _needsPassword,
          onChoose: _chooseRole,
        );
      case _CwStage.unlock:
        return _UnlockScreen(
          role: _role ?? 'cashier',
          needsPassword: _needsPassword,
          isNewFile: _isNewFile,
          busy: _busy,
          onUnlock: ({String? password}) =>
              _openTemp(password: password, verifyDevice: true),
          onBack: () => setState(() => _stage = _CwStage.role),
        );
      case _CwStage.pairing:
        return _PairingScreen(
          role: _role ?? 'cashier',
          busy: _busy,
          notice: _notice,
          existing: _service?.device(),
          paired: _paired,
          staff: _service?.staff() ?? const [],
          onPair: _pairDevice,
          onSave: _savePairingResponse,
          onExportResponse: _exportExistingResponse,
          onDeleteStaff: _deleteLocalStaff,
          onForgetPairing: _forgetPairing,
          onBack: _closePairing,
        );
      case _CwStage.login:
        return _LoginScreen(
          role: _role ?? 'cashier',
          staff: _service?.staff() ?? const [],
          busy: _busy,
          pinErrorTick: _pinErrorTick,
          notice: _notice,
          onLogin: _login,
          onCreatePin: _createPersonalPin,
          onSync: () => _openPairing(returnStage: _CwStage.login),
          onBack: _lock,
        );
      case _CwStage.home:
        final device = _service?.device();
        return _HomeScreen(
          role: _role ?? 'cashier',
          staffName: _staff?.name ?? '',
          deviceCode: device?.deviceCode ?? '',
          catalogVersion: _service?.catalogVersion() ?? '0',
          sessionMinutes: _service?.sessionPolicy().timeoutMinutes ?? 15,
          pendingCount: _service?.pendingCount() ?? 0,
          catalogReady: _service?.canImportCatalog ?? false,
          notice: _notice,
          onOpen: _openPos,
          onOpenCatalog: _openCatalog,
          onExportPacket: _exportPacket,
          onImportCatalog: _importCatalog,
          onSync: () => _openPairing(returnStage: _CwStage.home),
          onSwitchStaff: _switchStaff,
          onLock: _lock,
        );
      case _CwStage.error:
        return _ErrorScreen(
          message: _error ?? 'Terjadi masalah.',
          onRetry: _loadEnvironment,
        );
    }
  }
}

String _roleLabel(String role) => role == 'warehouse' ? 'Gudang' : 'Kasir';

/// Label peran lain yang berkas temp-nya masih ada di perangkat ini.
///
/// Seed tanda tangan bersifat satu per perangkat, jadi peran lain yang masih
/// punya berkas harus ikut diperhitungkan sebelum dialog pemutusan pairing.
List<String> _otherPairedRoleLabels(CwEnvironment environment, String role) => [
  for (final other in otherRolesWithTempFiles(environment, role))
    _roleLabel(other),
];

class _RoleScreen extends StatelessWidget {
  const _RoleScreen({required this.needsPassword, required this.onChoose});

  final bool needsPassword;
  final void Function(String role) onChoose;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Posarus Kasir & Gudang')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  'Pilih peran. Tiap peran punya berkas data sendiri.',
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  key: const Key('cw-role-cashier'),
                  onPressed: () => onChoose('cashier'),
                  icon: const Icon(Icons.point_of_sale),
                  label: const Text('Masuk sebagai Kasir'),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  key: const Key('cw-role-warehouse'),
                  onPressed: () => onChoose('warehouse'),
                  icon: const Icon(Icons.inventory_2),
                  label: const Text('Masuk sebagai Gudang'),
                ),
                const SizedBox(height: 16),
                Text(
                  needsPassword
                      ? 'Berkas dibuka dengan kata sandi perangkat C&W, bukan '
                            'kata sandi O&A.'
                      : 'Berkas dibuka dengan Keystore perangkat, tanpa kata '
                            'sandi O&A.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _UnlockScreen extends StatefulWidget {
  const _UnlockScreen({
    required this.role,
    required this.needsPassword,
    required this.isNewFile,
    required this.busy,
    required this.onUnlock,
    required this.onBack,
  });

  final String role;
  final bool needsPassword;
  final bool isNewFile;
  final bool busy;
  final Future<void> Function({String? password}) onUnlock;
  final VoidCallback onBack;

  @override
  State<_UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<_UnlockScreen> {
  late final TextEditingController _password;
  late final TextEditingController _confirm;
  String? _formError;

  @override
  void initState() {
    super.initState();
    _password = TextEditingController();
    _confirm = TextEditingController();
  }

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    final password = _password.text;
    if (widget.isNewFile) {
      if (password.length < 8) {
        setState(() => _formError = 'Kata sandi perangkat minimal 8 karakter.');
        return;
      }
      if (password != _confirm.text) {
        setState(() => _formError = 'Ulangi kata sandi perangkat dengan sama.');
        return;
      }
    } else if (password.isEmpty) {
      setState(() => _formError = 'Isi kata sandi perangkat dulu.');
      return;
    }
    setState(() => _formError = null);
    widget.onUnlock(password: password);
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.isNewFile;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          isNew
              ? 'Buat berkas ${_roleLabel(widget.role)}'
              : 'Buka berkas ${_roleLabel(widget.role)}',
        ),
        leading: IconButton(
          onPressed: widget.onBack,
          icon: const Icon(Icons.arrow_back),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  widget.needsPassword
                      ? 'Berkas ${_roleLabel(widget.role)} dikunci kata sandi '
                            'perangkat C&W, beda dari kata sandi O&A.'
                      : 'Berkas ${_roleLabel(widget.role)} dibuka dengan '
                            'Keystore perangkat ini.',
                ),
                const SizedBox(height: 16),
                if (!widget.needsPassword)
                  FilledButton.icon(
                    key: const Key('cw-unlock-keystore'),
                    onPressed: widget.busy ? null : () => widget.onUnlock(),
                    icon: const Icon(Icons.key_outlined),
                    label: const Text('Buka Berkas'),
                  )
                else ...[
                  if (isNew) ...[
                    TextField(
                      key: const Key('cw-password-new'),
                      controller: _password,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText:
                            'Kata sandi perangkat baru (min. 8 karakter)',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('cw-password-confirm'),
                      controller: _confirm,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Ulangi kata sandi perangkat',
                      ),
                    ),
                  ] else
                    TextField(
                      key: const Key('cw-password'),
                      controller: _password,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Kata sandi perangkat C&W',
                      ),
                    ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    key: const Key('cw-unlock'),
                    onPressed: widget.busy ? null : _submit,
                    icon: Icon(
                      isNew ? Icons.enhanced_encryption : Icons.lock_open,
                    ),
                    label: Text(isNew ? 'Buat & Buka Berkas' : 'Buka berkas'),
                  ),
                ],
                if (_formError != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _formError!,
                    key: const Key('cw-unlock-form-error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PairingScreen extends StatefulWidget {
  const _PairingScreen({
    required this.role,
    required this.busy,
    required this.notice,
    required this.existing,
    required this.paired,
    required this.staff,
    required this.onPair,
    required this.onSave,
    required this.onExportResponse,
    required this.onDeleteStaff,
    required this.onForgetPairing,
    required this.onBack,
  });

  final String role;
  final bool busy;
  final String? notice;
  final CwDeviceSummary? existing;
  final CwPairingSummary? paired;

  /// Staf lokal berkas ini (bisa dihapus per perangkat setelah konfirmasi).
  final List<CwLocalStaff> staff;
  final Future<void> Function() onPair;
  final Future<void> Function() onSave;
  final Future<void> Function() onExportResponse;
  final Future<void> Function(CwLocalStaff staff) onDeleteStaff;
  final Future<void> Function() onForgetPairing;
  final VoidCallback onBack;

  @override
  State<_PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends State<_PairingScreen> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final result = widget.paired?.device;
    final existing = widget.existing;
    final device = result ?? existing;
    final alreadyPaired = existing != null;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          alreadyPaired ? 'Sinkronisasi Perangkat' : 'Pasangkan Perangkat',
        ),
        leading: IconButton(
          key: const Key('cw-pair-back'),
          onPressed: widget.onBack,
          icon: const Icon(Icons.arrow_back),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  alreadyPaired
                      ? 'Pilih berkas undangan terbaru dari Pemilik/Admin untuk '
                            'memperbarui staf dan batas sesi. PIN pairing '
                            'ditanyakan setelah berkas dipilih.'
                      : 'Berkas ${_roleLabel(widget.role)} belum dipasangkan. '
                            'Pilih berkas undangan dari Pemilik/Admin; PIN '
                            'pairing ditanyakan setelah berkas dipilih.',
                ),
                const SizedBox(height: 12),
                if (device == null) ...[
                  const Text(
                    'PIN pairing hanya untuk impor/ekspor berkas. PIN pribadi '
                    'dibuat tiap petugas.',
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    key: const Key('cw-pair-pick'),
                    onPressed: widget.busy ? null : widget.onPair,
                    icon: const Icon(Icons.file_open),
                    label: const Text('Pilih berkas undangan'),
                  ),
                ] else ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Perangkat ${device.deviceCode} '
                            '(${_roleLabel(device.allowedRole)})',
                            key: const Key('cw-pair-device'),
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Text('Gudang: ${device.warehouseId}'),
                          const SizedBox(height: 8),
                          if (result != null)
                            const Text(
                              'Simpan berkas balasan, lalu impor berkas itu di '
                              'Menu Audit/Sinkronisasi Data aplikasi '
                              'Pemilik/Admin.',
                            )
                          else
                            const Text(
                              'Kunci perangkat sudah terpasang. Perubahan '
                              'staf dan batas sesi masuk lewat undangan '
                              'terbaru dari Pemilik/Admin.',
                            ),
                          const SizedBox(height: 8),
                          FilledButton.icon(
                            key: const Key('cw-pair-save'),
                            onPressed: result == null || widget.busy
                                ? null
                                : widget.onSave,
                            icon: const Icon(Icons.save_alt),
                            label: const Text('Simpan berkas balasan'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Terima paket undangan',
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Pilih berkas undangan dulu; PIN pairing '
                            'ditanyakan setelah berkas dipilih.',
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            key: const Key('cw-pair-import'),
                            onPressed: widget.busy ? null : widget.onPair,
                            icon: const Icon(Icons.file_open),
                            label: const Text('Impor undangan terbaru'),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Ekspor ulang berkas balasan hanya bila Admin '
                            'meminta. PIN pairing ditanyakan setelah tombol '
                            'ditekan.',
                          ),
                          const SizedBox(height: 4),
                          OutlinedButton.icon(
                            key: const Key('cw-pair-reexport'),
                            onPressed: widget.busy
                                ? null
                                : widget.onExportResponse,
                            icon: const Icon(Icons.ios_share),
                            label: const Text('Ekspor ulang berkas balasan'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (alreadyPaired) ...[
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Petugas di perangkat ini',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Hanya berlaku di perangkat ini; undangan '
                              'berikutnya bisa membawa petugas kembali.',
                            ),
                            if (widget.staff.isEmpty)
                              const Padding(
                                padding: EdgeInsets.only(top: 8),
                                child: Text('Belum ada petugas lokal.'),
                              )
                            else
                              for (final row in widget.staff)
                                ListTile(
                                  key: Key('cw-pair-staff-${row.id}'),
                                  contentPadding: EdgeInsets.zero,
                                  leading: const Icon(Icons.person_outline),
                                  title: Text(row.name),
                                  subtitle: Text(
                                    row.needsPin
                                        ? '${_roleLabel(row.role)} • PIN belum '
                                              'dibuat'
                                        : '${_roleLabel(row.role)} • PIN siap',
                                  ),
                                  trailing: TextButton(
                                    key: Key('cw-pair-staff-delete-${row.id}'),
                                    onPressed: widget.busy
                                        ? null
                                        : () => widget.onDeleteStaff(row),
                                    child: const Text('Hapus'),
                                  ),
                                ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Putuskan pairing',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Identitas, kunci tanda tangan, dan berkas C&W '
                              'di perangkat ini dihapus. Transaksi yang belum '
                              'terkirim ikut hilang.',
                            ),
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              key: const Key('cw-unpair'),
                              onPressed: widget.busy
                                  ? null
                                  : widget.onForgetPairing,
                              icon: const Icon(Icons.link_off),
                              label: const Text('Putuskan pairing'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
                if (widget.notice != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    widget.notice!,
                    key: const Key('cw-pair-notice'),
                    style: TextStyle(color: theme.colorScheme.primary),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LoginScreen extends StatefulWidget {
  const _LoginScreen({
    required this.role,
    required this.staff,
    required this.busy,
    required this.pinErrorTick,
    required this.notice,
    required this.onLogin,
    required this.onCreatePin,
    required this.onSync,
    required this.onBack,
  });

  final String role;
  final List<CwLocalStaff> staff;
  final bool busy;

  /// Naik setiap PIN ditolak, supaya titik PIN bergetar lalu kosong.
  final int pinErrorTick;
  final String? notice;
  final Future<void> Function(String staffId, String pin) onLogin;
  final Future<void> Function({required String staffId, required String pin})
  onCreatePin;
  final VoidCallback onSync;
  final VoidCallback onBack;

  @override
  State<_LoginScreen> createState() => _LoginScreenState();
}

enum _LoginStep { staff, pin, confirm }

class _LoginScreenState extends State<_LoginScreen> {
  final _pin = TextEditingController();
  final _confirm = TextEditingController();
  _LoginStep _step = _LoginStep.staff;
  String? _selectedStaffId;
  String? _formError;
  bool _autoSubmitted = false;
  PinDotFieldStatus _pinStatus = PinDotFieldStatus.idle;
  PinDotFieldStatus _confirmStatus = PinDotFieldStatus.idle;

  @override
  void didUpdateWidget(covariant _LoginScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pinErrorTick != oldWidget.pinErrorTick &&
        _step == _LoginStep.pin) {
      setState(() => _pinStatus = PinDotFieldStatus.error);
    }
  }

  @override
  void dispose() {
    _pin.dispose();
    _confirm.dispose();
    super.dispose();
  }

  CwLocalStaff? get _selected {
    for (final row in widget.staff) {
      if (row.id == _selectedStaffId) {
        return row;
      }
    }
    return null;
  }

  String? get _visibleError => _formError;

  void _select(CwLocalStaff staff) {
    setState(() {
      _selectedStaffId = staff.id;
      _step = _LoginStep.pin;
      _pin.clear();
      _confirm.clear();
      _formError = null;
      _pinStatus = PinDotFieldStatus.idle;
      _confirmStatus = PinDotFieldStatus.idle;
      _autoSubmitted = false;
    });
  }

  void _backToStaff() {
    setState(() {
      _step = _LoginStep.staff;
      _selectedStaffId = null;
      _pin.clear();
      _confirm.clear();
      _formError = null;
      _pinStatus = PinDotFieldStatus.idle;
      _confirmStatus = PinDotFieldStatus.idle;
      _autoSubmitted = false;
    });
  }

  /// Auto-submit hanya pada 6 digit; PIN 4-5 digit memakai tombol Masuk.
  void _onPinChanged(String value) {
    if (_pinStatus != PinDotFieldStatus.idle) {
      setState(() => _pinStatus = PinDotFieldStatus.idle);
    }
    if (value.length < 6) {
      _autoSubmitted = false;
      return;
    }
    if (_autoSubmitted || widget.busy) {
      return;
    }
    _autoSubmitted = true;
    _submit();
  }

  void _onConfirmChanged(String value) {
    final matches =
        value.trim().length == 6 && value.trim() == _pin.text.trim();
    final wanted = matches
        ? PinDotFieldStatus.success
        : PinDotFieldStatus.idle;
    if (_confirmStatus != wanted) {
      setState(() => _confirmStatus = wanted);
    }
    if (value.length < 6) {
      _autoSubmitted = false;
      return;
    }
    if (_autoSubmitted || widget.busy) {
      return;
    }
    _autoSubmitted = true;
    _submit();
  }

  void _submit() {
    final selected = _selected;
    if (selected == null) {
      setState(() => _step = _LoginStep.staff);
      return;
    }
    final pin = _pin.text.trim();
    if (selected.needsPin) {
      if (_step == _LoginStep.pin) {
        if (pin.length < 6) {
          setState(() => _formError = 'PIN pribadi baru harus 6 angka.');
          return;
        }
        setState(() {
          _formError = null;
          _step = _LoginStep.confirm;
          _confirm.clear();
          _autoSubmitted = false;
        });
        return;
      }
      final confirm = _confirm.text.trim();
      if (confirm != pin) {
        setState(() {
          _formError = 'Ulangi PIN pribadi dengan tepat.';
          _step = _LoginStep.pin;
          _pinStatus = PinDotFieldStatus.error;
          _confirmStatus = PinDotFieldStatus.idle;
          _confirm.clear();
          _autoSubmitted = false;
        });
        return;
      }
      setState(() {
        _formError = null;
        _confirmStatus = PinDotFieldStatus.success;
      });
      widget.onCreatePin(staffId: selected.id, pin: pin);
      return;
    }
    if (pin.length < 4) {
      setState(() => _formError = 'PIN minimal 4 angka.');
      return;
    }
    setState(() => _formError = null);
    widget.onLogin(selected.id, pin);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final staff = widget.staff;
    final selected = _selected;
    final inPinStep = selected != null && _step != _LoginStep.staff;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          selected == null || _step == _LoginStep.staff
              ? 'Masuk ${_roleLabel(widget.role)}'
              : 'PIN ${selected.name}',
        ),
        leading: IconButton(
          key: const Key('cw-login-back'),
          onPressed: widget.busy
              ? null
              : inPinStep
              ? _backToStaff
              : widget.onBack,
          icon: const Icon(Icons.arrow_back),
        ),
        actions: [
          IconButton(
            key: const Key('cw-login-sync'),
            tooltip: 'Sinkronisasi perangkat',
            onPressed: widget.busy ? null : widget.onSync,
            icon: const Icon(Icons.sync),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (staff.isEmpty)
                  const Text(
                    'Belum ada petugas. Impor undangan dari O&A lewat '
                    'Sinkronisasi.',
                  )
                else if (selected == null || _step == _LoginStep.staff)
                  _buildStaffList(context, staff)
                else
                  _buildPinStep(context, selected),
                if (!inPinStep) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const Key('cw-login-import-invitation'),
                    onPressed: widget.busy ? null : widget.onSync,
                    icon: const Icon(Icons.file_download_outlined),
                    label: const Text('Sinkronisasi / Undangan'),
                  ),
                  if (widget.notice != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      widget.notice!,
                      key: const Key('cw-login-notice'),
                      style: TextStyle(color: theme.colorScheme.primary),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStaffList(BuildContext context, List<CwLocalStaff> staff) {
    final theme = Theme.of(context);
    return Column(
      key: const Key('cw-login-staff-step'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Siapa yang bertugas?',
          style: theme.textTheme.titleMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        for (final row in staff)
          Card(
            child: ListTile(
              key: Key('cw-staff-${row.id}'),
              leading: CircleAvatar(
                child: Text(row.name.isEmpty ? '?' : row.name.substring(0, 1)),
              ),
              title: Text(row.name),
              subtitle: Text(
                row.needsPin
                    ? '${_roleLabel(row.role)} • PIN belum dibuat'
                    : _roleLabel(row.role),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: widget.busy ? null : () => _select(row),
            ),
          ),
      ],
    );
  }

  Widget _buildPinStep(BuildContext context, CwLocalStaff staff) {
    final theme = Theme.of(context);
    final creating = staff.needsPin;
    final confirming = creating && _step == _LoginStep.confirm;
    final error = _visibleError;
    return Column(
      key: const Key('cw-login-pin-step'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          confirming ? 'Ulangi PIN baru' : 'Masukkan PIN',
          style: theme.textTheme.titleMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 4),
        Text(
          confirming
              ? 'Ketik ulang 6 angka yang sama.'
              : creating
              ? 'Buat PIN pribadi 6 angka.'
              : 'PIN 4-6 angka.',
          style: theme.textTheme.bodySmall,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        if (confirming)
          PinDotField(
            controller: _confirm,
            fieldKey: const Key('cw-pin-confirm'),
            status: _confirmStatus,
            enabled: !widget.busy,
            autofocus: true,
            onChanged: _onConfirmChanged,
            onSubmitted: (_) => _submit(),
          )
        else
          PinDotField(
            controller: _pin,
            fieldKey: const Key('cw-pin'),
            status: _pinStatus,
            enabled: !widget.busy,
            autofocus: true,
            onChanged: _onPinChanged,
            onSubmitted: (_) => _submit(),
          ),
        if (error != null) ...[
          const SizedBox(height: 8),
          Text(
            error,
            key: const Key('cw-login-form-error'),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
            textAlign: TextAlign.center,
          ),
        ],
        if (widget.busy) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(),
        ],
        const SizedBox(height: 16),
        Builder(
          builder: (context) {
            final confirmComplete =
                confirming &&
                _confirm.text.trim().length == 6 &&
                _confirm.text.trim() == _pin.text.trim();
            return FilledButton.icon(
              key: Key(confirming ? 'cw-pin-confirm-submit' : 'cw-login'),
              onPressed: widget.busy ? null : _submit,
              icon: Icon(
                confirming
                    ? (confirmComplete ? Icons.check : Icons.lock_outline)
                    : Icons.login,
              ),
              label: Text(
                confirming
                    ? 'Simpan PIN'
                    : creating
                    ? 'Lanjut'
                    : 'Masuk',
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          key: const Key('cw-pin-back'),
          onPressed: widget.busy ? null : _backToStaff,
          icon: const Icon(Icons.person_search),
          label: const Text('Pilih petugas lain'),
        ),
      ],
    );
  }
}

class _HomeScreen extends StatelessWidget {
  const _HomeScreen({
    required this.role,
    required this.staffName,
    required this.deviceCode,
    required this.catalogVersion,
    required this.sessionMinutes,
    required this.pendingCount,
    required this.catalogReady,
    required this.notice,
    required this.onOpen,
    required this.onOpenCatalog,
    required this.onExportPacket,
    required this.onImportCatalog,
    required this.onSync,
    required this.onSwitchStaff,
    required this.onLock,
  });

  final String role;
  final String staffName;
  final String deviceCode;
  final String catalogVersion;
  final int sessionMinutes;
  final int pendingCount;

  /// True bila undangan membawa kunci publik `O&A` untuk verifikasi katalog.
  final bool catalogReady;
  final String? notice;
  final VoidCallback onOpen;
  final VoidCallback onOpenCatalog;
  final VoidCallback onExportPacket;
  final VoidCallback onImportCatalog;
  final VoidCallback onSync;
  final VoidCallback onSwitchStaff;
  final VoidCallback onLock;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Posarus ${_roleLabel(role)}'),
        actions: [
          IconButton(
            key: const Key('cw-switch-staff'),
            tooltip: 'Ganti staf',
            onPressed: onSwitchStaff,
            icon: const Icon(Icons.switch_account),
          ),
          IconButton(
            key: const Key('cw-lock'),
            tooltip: 'Kunci perangkat',
            onPressed: onLock,
            icon: const Icon(Icons.lock),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  key: const Key('cw-home'),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          staffName,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 4),
                        Text('Peran: ${_roleLabel(role)}'),
                        Text('Kode perangkat: $deviceCode'),
                        Text('Katalog versi: $catalogVersion'),
                        Text('Batas sesi: $sessionMinutes menit'),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    key: const Key('cw-home-open-pos'),
                    leading: Icon(
                      role == 'warehouse'
                          ? Icons.inventory_2_outlined
                          : Icons.point_of_sale,
                    ),
                    title: Text(
                      role == 'warehouse' ? 'Buka Gudang' : 'Buka Kasir',
                    ),
                    subtitle: Text(
                      role == 'warehouse'
                          ? 'Batch stok masuk, usul barang baru, riwayat batch.'
                          : 'Cari barang, bayar, void hari ini.',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onOpen,
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    key: const Key('cw-home-catalog'),
                    leading: const Icon(Icons.menu_book_outlined),
                    title: const Text('Katalog'),
                    subtitle: Text(
                      role == 'warehouse'
                          ? 'Semua barang per kategori, termasuk usulan.'
                          : 'Barang resmi per kategori beserta harga jual.',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onOpenCatalog,
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    key: const Key('cw-home-export-packet'),
                    leading: const Icon(Icons.upload_file),
                    title: const Text('Kirim Data ke O&A'),
                    subtitle: Text(
                      pendingCount > 0
                          ? '$pendingCount transaksi menunggu dikirim. '
                                'Simpan paket data, lalu impor di Menu Audit '
                                'O&A.'
                          : 'Belum ada transaksi menunggu dikirim.',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onExportPacket,
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    key: const Key('cw-home-import-catalog'),
                    leading: const Icon(Icons.download_for_offline_outlined),
                    title: const Text('Terima Katalog dari O&A'),
                    subtitle: Text(
                      catalogReady
                          ? 'Impor berkas katalog .enc dari Menu Audit O&A. '
                                'Katalog diperbarui dan antrean yang sudah '
                                'diterima dipangkas.'
                          : 'Undangan perangkat ini belum memuat kunci O&A. '
                                'Pasangkan ulang lewat Sinkronisasi Data.',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onImportCatalog,
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    key: const Key('cw-home-sync'),
                    leading: const Icon(Icons.sync),
                    title: const Text('Sinkronisasi Data'),
                    subtitle: const Text(
                      'Impor undangan, kelola staf, ekspor balasan.',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onSync,
                  ),
                ),
                if (notice != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    notice!,
                    key: const Key('cw-home-notice'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 12),
                const Text(
                  'Katalog berasal dari O&A. Transaksi tersimpan lokal sampai '
                  'Tutup Buku.',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ErrorScreen extends StatelessWidget {
  const _ErrorScreen({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(onPressed: onRetry, child: const Text('Coba lagi')),
            ],
          ),
        ),
      ),
    );
  }
}
