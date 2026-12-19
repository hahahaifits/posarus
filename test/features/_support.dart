/// Helper bersama untuk tes `test/features/`.
library;

import 'dart:io';
import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';

/// Folder data sementara untuk tes.
Directory createTestDirectory(String prefix) =>
    Directory.systemTemp.createTempSync('${prefix}_');

/// Path data sementara.
AppDataPaths testPaths(Directory directory) =>
    AppDataPaths(directory: directory);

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
