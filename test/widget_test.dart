// Smoke test entry point aplikasi: tanpa `auth_meta.json` tampil layar awal.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/main.dart';
import 'package:material_ui/material_ui.dart';

import 'features/_support.dart';

void main() {
  testWidgets(
    'menampilkan layar awal lalu form buat toko saat belum ada auth',
    (WidgetTester tester) async {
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
        () => find.text('posarus').evaluate().isNotEmpty,
        maxPumps: 10,
      );

      expect(find.text('posarus'), findsOneWidget);
      expect(find.text('Buat Toko Baru'), findsOneWidget);
      expect(find.text('Masuk / Pulihkan dari Cadangan'), findsOneWidget);

      await tester.tap(find.byKey(const Key('landing-create-store')));
      await tester.pumpAndSettle();

      expect(find.text('Isi data Toko Anda'), findsOneWidget);
      expect(find.text('Buat Toko'), findsOneWidget);
    },
  );
}
