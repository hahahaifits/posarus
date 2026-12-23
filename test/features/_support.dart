/// Helper bersama untuk tes `test/features/`.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/core/crypto/device_key_vault.dart';
import 'package:kasir_app/core/crypto/kdf.dart';
import 'package:kasir_app/core/crypto/pin_service.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/features/backup/backup_export_saver.dart';
import 'package:kasir_app/features/backup/backup_file_picker.dart';
import 'package:kasir_app/features/pos/continuous_scan_screen.dart';
import 'package:material_ui/material_ui.dart';

/// Folder data sementara untuk tes.
Directory createTestDirectory(String prefix) =>
    Directory.systemTemp.createTempSync('${prefix}_');

/// Path data sementara.
AppDataPaths testPaths(Directory directory) =>
    AppDataPaths(directory: directory);

/// Vault palsu yang dapat diatur gagal tanpa menyentuh channel platform.
class FakeDeviceVault implements DeviceKeyVault {
  FakeDeviceVault({this.supported = true});

  bool supported;
  bool optedIn = false;
  String? binding;
  Uint8List? dek;
  bool failRead = false;
  bool failStore = false;
  bool cancelRead = false;
  bool cancelStore = false;
  int storeCount = 0;
  int clearCount = 0;
  int hasEntryCount = 0;

  /// Kode alasan aman saat [supported] false (default `platform`).
  String? unavailableCode;

  /// Galat buatan untuk [hasEntry] (mis. kunci Keystore tidak berlaku).
  Object? hasEntryError;

  /// Buffer DEK terakhir yang dikembalikan [read], untuk memeriksa zeroize.
  Uint8List? lastReturnedDek;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<DeviceVaultProbe> probe() async => supported
      ? const DeviceVaultProbe.available()
      : DeviceVaultProbe.unavailable(
          unavailableCode ?? DeviceVaultUnavailableCode.platform,
        );

  @override
  Future<bool> isOptedIn() async => supported && optedIn;

  @override
  Future<void> setOptedIn(bool value) async {
    optedIn = value;
  }

  @override
  Future<bool> hasEntry() async {
    hasEntryCount++;
    final error = hasEntryError;
    if (error != null) {
      throw error;
    }
    return supported && binding != null;
  }

  @override
  Future<String?> storedBinding() async => supported ? binding : null;

  @override
  Future<void> store({required String binding, required List<int> dek}) async {
    if (cancelStore) {
      throw const DeviceVaultCancelledException('Prompt dibatalkan uji.');
    }
    if (failStore) {
      throw const DeviceVaultException('gagal simpan uji');
    }
    storeCount++;
    this.binding = binding;
    this.dek = Uint8List.fromList(dek);
  }

  @override
  Future<DeviceVaultRecord?> read() async {
    if (cancelRead) {
      throw const DeviceVaultCancelledException('Prompt dibatalkan uji.');
    }
    if (failRead) {
      throw const DeviceVaultException('gagal baca uji');
    }
    final current = binding;
    final currentDek = dek;
    if (current == null || currentDek == null) {
      return null;
    }
    final record = DeviceVaultRecord(binding: current, dek: currentDek);
    lastReturnedDek = record.dek;
    return record;
  }

  @override
  Future<void> clear() async {
    clearCount++;
    binding = null;
    dek?.fillRange(0, dek!.length, 0);
    dek = null;
  }
}

/// PIN palsu tanpa PBKDF2 untuk tes widget: hash menyimpan digit PIN apa
/// adanya, jadi verifikasi berjalan sinkron dan cepat.
class TestPinService extends PinService {
  const TestPinService();

  static Uint8List _encoded(String pin) {
    final out = Uint8List(kPinHashLengthBytes);
    for (var i = 0; i < pin.length && i < out.length; i++) {
      out[i] = pin.codeUnitAt(i);
    }
    return out;
  }

  @override
  Future<PinRecord> createPin(
    String pin, {
    int iterations = kPbkdf2DefaultIterations,
  }) async {
    requireValidPinFormat(pin);
    return PinRecord(
      salt: List<int>.filled(kPinSaltLengthBytes, 7),
      hash: _encoded(pin),
    );
  }

  @override
  Future<bool> verifyPin({
    required String pin,
    required PinRecord record,
    DateTime? now,
    int iterations = kPbkdf2DefaultIterations,
  }) async {
    if (!isValidPinFormat(pin)) {
      return false;
    }
    final candidate = _encoded(pin);
    for (var i = 0; i < candidate.length; i++) {
      if (candidate[i] != record.hash[i]) {
        return false;
      }
    }
    return true;
  }
}

/// Setup cepat dengan iterasi KDF kecil agar tes UI/domain tetap gesit.
Future<SetupResult> fastSetup(
  AppDataPaths paths, {
  String storeName = 'Warung Tes',
  String password = 'password-uji-123',
  String timezone = kDefaultStoreTimezone,
}) => const AppBootstrap().createStore(
  paths: paths,
  request: SetupRequest(
    storeName: storeName,
    storeTimezone: timezone,
    adminPassword: password,
    kdfIterations: 20,
  ),
);

/// Setup cepat memakai isi [request] tetapi iterasi KDF kecil.
Future<SetupResult> fastSetupFrom(AppDataPaths paths, SetupRequest request) =>
    const AppBootstrap().createStore(
      paths: paths,
      request: SetupRequest(
        storeName: request.storeName,
        storeTimezone: request.storeTimezone,
        adminPassword: request.adminPassword,
        adminPin: request.adminPin,
        kdfIterations: 20,
      ),
    );

/// Menghapus folder data sementara.
void deleteTestDirectory(Directory directory) {
  for (var attempt = 0; attempt < 5; attempt++) {
    if (!directory.existsSync()) {
      return;
    }
    try {
      directory.deleteSync(recursive: true);
      return;
    } on FileSystemException {
      if (attempt == 4) {
        // Windows kadang menahan berkas WAL sesaat setelah DB ditutup. Sisa
        // folder di temp tidak boleh menggagalkan tes.
        return;
      }
      sleep(const Duration(milliseconds: 20));
    }
  }
}

/// Memompa frame sampai [condition] benar (maksimal sekitar 5 detik).
Future<void> pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  Duration step = const Duration(milliseconds: 20),
  int maxPumps = 250,
}) async {
  for (var pump = 0; pump < maxPumps; pump++) {
    if (condition()) {
      return;
    }
    await tester.pump(step);
  }
}

/// Memperbesar viewport tes agar seluruh kartu laporan/formulir ikut dibangun.
void useTallViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Pemilih berkas cadangan palsu: tidak pernah menyentuh channel platform.
class FakeBackupFilePicker implements BackupFilePicker {
  FakeBackupFilePicker({this.staged, this.error});

  /// Berkas sementara yang dikembalikan; `null` berarti dialog dibatalkan.
  StagedBackupFile? staged;

  /// Bila diisi, [pickBackupFile] melempar kesalahan ini.
  BackupFilePickerException? error;

  /// Jumlah pemanggilan dialog.
  int pickCount = 0;

  @override
  Future<StagedBackupFile?> pickBackupFile() async {
    pickCount++;
    final failure = error;
    if (failure != null) {
      throw failure;
    }
    return staged;
  }
}

/// Penyimpan `.enc` palsu: tidak pernah menyentuh channel platform.
class FakeBackupExportSaver implements BackupExportSaver {
  FakeBackupExportSaver({this.result, this.error, this.gate});

  /// Hasil yang dikembalikan; `null` berarti dialog dibatalkan pengguna.
  BackupExportResult? result;

  /// Bila diisi, [saveEncryptedBackup] melempar kesalahan ini.
  BackupExportException? error;

  /// Bila diisi, pemanggilan menunggu gerbang ini (untuk uji state sibuk).
  Completer<BackupExportResult?>? gate;

  /// Jumlah pemanggilan dialog simpan.
  int saveCount = 0;

  /// Path sumber terakhir yang diterima.
  String? lastSourcePath;

  @override
  Future<BackupExportResult?> saveEncryptedBackup({
    required String sourcePath,
  }) async {
    saveCount++;
    lastSourcePath = sourcePath;
    final pending = gate;
    if (pending != null) {
      return pending.future;
    }
    final failure = error;
    if (failure != null) {
      throw failure;
    }
    return result;
  }
}

/// Membuat berkas sementara palsu (isi data uji) untuk alur restore.
StagedBackupFile stageFakeBackupFile(
  Directory directory, {
  String name = 'cadangan.enc',
  List<int> bytes = const <int>[1, 2, 3],
}) {
  final file = File('${directory.path}${Platform.pathSeparator}staged_$name');
  file.writeAsBytesSync(bytes);
  // Pembersih sinkron supaya widget test (zona fake-async) tidak menggantung
  // menunggu I/O asli.
  return StagedBackupFile(
    path: file.path,
    fileName: name,
    sizeBytes: bytes.length,
    onDelete: () async {
      if (file.existsSync()) {
        file.deleteSync();
      }
    },
  );
}

/// Kamera palsu untuk tes layar scan barcode.
class FakeContinuousScanCamera implements ContinuousScanCamera {
  final ValueNotifier<ScanTorchState> _torch = ValueNotifier<ScanTorchState>(
    ScanTorchState.off,
  );

  /// Handler barcode yang dipasang layar scan.
  ValueChanged<String>? handler;

  /// Jumlah pemanggilan untuk memeriksa siklus hidup kamera.
  int stopCount = 0;
  int disposeCount = 0;
  int toggleCount = 0;

  @override
  set onDetect(ValueChanged<String>? value) => handler = value;

  @override
  Widget buildPreview(BuildContext context) =>
      const ColoredBox(key: Key('fake-camera-preview'), color: Colors.black);

  @override
  ValueListenable<ScanTorchState> get torch => _torch;

  @override
  Future<void> toggleTorch() async {
    toggleCount++;
    _torch.value = _torch.value == ScanTorchState.on
        ? ScanTorchState.off
        : ScanTorchState.on;
  }

  @override
  Future<void> stop() async {
    stopCount++;
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
  }

  /// Meniru satu barcode terbaca oleh kamera.
  void emit(String code) => handler?.call(code);
}
