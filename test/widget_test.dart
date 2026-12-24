// Smoke test entry point aplikasi: tanpa `auth_meta.json` tampil layar awal.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_app/domain/services/app_bootstrap.dart';
import 'package:kasir_app/domain/services/fast_unlock_offer_store.dart';
import 'package:kasir_app/main.dart';
import 'package:material_ui/material_ui.dart';

import 'features/_support.dart';

/// Bootstrap palsu: pembuatan toko memakai hasil siap pakai dan tawaran #1
/// dikendalikan tes, sehingga gerbang dapat diuji tanpa PBKDF2 600k.
class _OfferGateBootstrap extends AppBootstrap {
  _OfferGateBootstrap(this.result);

  final SetupResult result;
  final List<bool> recordedChoices = <bool>[];

  @override
  Future<bool> hasAuthMeta(AppDataPaths paths) async => false;

  @override
  Future<SetupResult> createStore({
    required AppDataPaths paths,
    required SetupRequest request,
  }) async => result;

  @override
  Future<FastUnlockOffer?> takeFastUnlockOffer({
    required AppDataPaths paths,
    required bool atSetup,
  }) async =>
      atSetup ? const FastUnlockOffer(stage: FastUnlockOfferStage.setup) : null;

  @override
  Future<void> recordFastUnlockOfferChoice({
    required AppDataPaths paths,
    required FastUnlockOffer offer,
    required bool enabled,
    AppSession? session,
  }) async {
    recordedChoices.add(enabled);
  }
}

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
        () => find.text('Posarus').evaluate().isNotEmpty,
        maxPumps: 10,
      );

      expect(find.text('Posarus'), findsOneWidget);
      expect(find.text('Buat Toko Baru'), findsOneWidget);
      expect(find.text('Masuk / Pulihkan dari Cadangan'), findsOneWidget);

      await tester.tap(find.byKey(const Key('landing-create-store')));
      await tester.pumpAndSettle();

      expect(find.text('Isi data Toko Anda'), findsOneWidget);
      expect(find.text('Buat Toko'), findsOneWidget);
    },
  );

  testWidgets(
    'toko baru: halaman penuh Buka Cepat #1 tampil sebelum beranda, lalu Lewati',
    (WidgetTester tester) async {
      final directory = createTestDirectory('posarus_gate_offer');
      addTearDown(() => deleteTestDirectory(directory));
      final paths = testPaths(directory);
      final result = (await tester.runAsync(() => fastSetup(paths)))!;
      addTearDown(() {
        if (result.session.isOpen) {
          result.session.lock();
        }
      });
      final bootstrap = _OfferGateBootstrap(result);
      await tester.binding.setSurfaceSize(const Size(900, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        PosarusApp(
          pathsLoader: () async => paths,
          preparePaths: (_) async {},
          bootstrap: bootstrap,
        ),
      );
      await pumpUntil(
        tester,
        () =>
            find.byKey(const Key('landing-create-store')).evaluate().isNotEmpty,
        maxPumps: 10,
      );
      await tester.tap(find.byKey(const Key('landing-create-store')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('setup-store-name')),
        'Warung Gerbang',
      );
      await tester.enterText(
        find.byKey(const Key('setup-password')),
        'rahasia-gerbang',
      );
      await tester.enterText(
        find.byKey(const Key('setup-confirm-password')),
        'rahasia-gerbang',
      );
      await tester.tap(find.text('Buat Toko'));
      // Alur gerbang memiliki `paths`, jadi langkah PIN opsional tampil lebih
      // dulu; lewati lalu lanjut ke kunci pemulihan.
      await pumpUntil(
        tester,
        () => find.byKey(const Key('setup-skip-pin')).evaluate().isNotEmpty,
      );
      await tester.tap(find.byKey(const Key('setup-skip-pin')));
      await pumpUntil(
        tester,
        () => find.text('Catat Kunci Pemulihan').evaluate().isNotEmpty,
      );
      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      await tester.tap(find.text('Masuk ke Aplikasi'));
      await tester.pumpAndSettle();

      // Halaman penuh tawaran #1 sudah tampil; beranda belum dibuka.
      expect(find.byKey(const Key('fast-unlock-offer-page')), findsOneWidget);
      expect(find.byKey(const Key('fast-unlock-offer-dialog')), findsNothing);
      expect(find.byKey(const Key('home-menu-button')), findsNothing);

      await tester.tap(find.byKey(const Key('fast-unlock-offer-skip')));
      await tester.pumpAndSettle();

      expect(bootstrap.recordedChoices, <bool>[false]);
      expect(find.byKey(const Key('home-menu-button')), findsOneWidget);
      expect(find.byKey(const Key('fast-unlock-offer-page')), findsNothing);
      expect(find.byKey(const Key('fast-unlock-offer-dialog')), findsNothing);
    },
  );
}
