/// Tes layar awal: belum ada toko vs toko sudah ada.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/main.dart';
import 'package:material_ui/material_ui.dart';

import '_support.dart';

void main() {
  final paths = AppDataPaths(directory: Directory('posarus_stub'));

  Future<void> pumpGate(WidgetTester tester, {required bool hasAuth}) async {
    await tester.pumpWidget(
      PosarusApp(
        pathsLoader: () async => paths,
        preparePaths: (_) async {},
        hasAuthMeta: (_) async => hasAuth,
      ),
    );
    final ready = hasAuth
        ? find.byKey(const Key('auth-restore-link'))
        : find.byKey(const Key('landing-create-store'));
    await pumpUntil(tester, () => ready.evaluate().isNotEmpty, maxPumps: 10);
  }

  testWidgets('tanpa auth_meta tampil layar awal dengan dua jalur', (
    WidgetTester tester,
  ) async {
    await pumpGate(tester, hasAuth: false);

    expect(find.text('posarus'), findsOneWidget);
    expect(find.byKey(const Key('landing-create-store')), findsOneWidget);
    expect(find.text('Buat Toko Baru'), findsOneWidget);
    expect(find.text('Masuk / Pulihkan dari Cadangan'), findsOneWidget);
    expect(find.byKey(const Key('landing-restore')), findsOneWidget);
  });

  testWidgets('sudah ada auth_meta langsung layar masuk + tautan pulihkan', (
    WidgetTester tester,
  ) async {
    await pumpGate(tester, hasAuth: true);

    expect(find.text('Masuk / Buka Kunci'), findsOneWidget);
    expect(find.byKey(const Key('auth-restore-link')), findsOneWidget);
    expect(find.text('Buat Toko Baru'), findsNothing);
  });
}
