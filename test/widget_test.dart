// Smoke test entry point aplikasi: tanpa `auth_meta.json` harus tampil setup.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/main.dart';

import 'features/_support.dart';

void main() {
  testWidgets('menampilkan layar buat toko saat belum ada auth_meta', (
    WidgetTester tester,
  ) async {
    // Tanpa disk/`path_provider`: shell cukup diberi folder dan jawaban
    // "auth_meta belum ada" dari stub. Tidak ada I/O asli di fake async.
    final paths = AppDataPaths(directory: Directory('posarus_stub'));

    await tester.pumpWidget(
      PosarusApp(
        pathsLoader: () async => paths,
        preparePaths: (_) async {},
        hasAuthMeta: (_) async => false,
      ),
    );

    await pumpUntil(
      tester,
      () => find.text('Buat Toko Baru').evaluate().isNotEmpty,
      maxPumps: 10,
    );

    expect(find.text('Buat Toko Baru'), findsOneWidget);
    expect(find.text('Buat Toko'), findsOneWidget);
  });
}
